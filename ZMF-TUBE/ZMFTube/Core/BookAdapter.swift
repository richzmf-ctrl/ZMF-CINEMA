import Foundation

/// Book → screenplay adaptation. JARVIS reads the book in small parts (the on-device model has a small
/// context window), keeps a summary of each part, then plans and writes the season or feature from those summaries.
enum BookAdapter {
    static let chunkChars = 6000

    /// Splits text into parts of at most `limit` characters, preferring paragraph/line boundaries.
    static func chunks(_ text: String, limit: Int = chunkChars) -> [String] {
        var out: [String] = []
        var current = ""
        func flush() {
            let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            current = ""
        }
        for line in text.components(separatedBy: "\n") {
            var piece = Substring(line)
            while piece.count > limit {
                flush()
                let cut = piece.index(piece.startIndex, offsetBy: limit)
                out.append(String(piece[..<cut]))
                piece = piece[cut...]
            }
            if current.count + piece.count + 1 > limit { flush() }
            current.append(contentsOf: piece)
            current += "\n"
        }
        flush()
        return out
    }

    /// Script sections for a runtime: one section is roughly 90 seconds of screen time.
    static func sections(forMinutes m: Double) -> Int { max(1, Int((m * 60 / 90).rounded(.up))) }

    /// Evenly maps `count` source items onto `groups` groups. Every group gets at least one item when any exist.
    static func slice(_ count: Int, groups: Int, index: Int) -> Range<Int> {
        guard count > 0, groups > 0 else { return 0..<0 }
        let lo = min(count - 1, index * count / groups)
        let hi = max(lo + 1, min(count, (index + 1) * count / groups))
        return lo..<hi
    }

    /// Joins summaries into at most `budget` characters, trimming each one evenly instead of dropping the ending.
    static func condense(_ items: [String], budget: Int) -> String {
        let usable = items.filter { !$0.isEmpty }
        guard !usable.isEmpty else { return "" }
        let per = max(80, budget / usable.count)
        return usable.map { String($0.prefix(per)) }.joined(separator: "\n")
    }

    static func parseTitleLogline(_ reply: String, fallbackTitle: String) -> (title: String, logline: String) {
        var title = "", logline = ""
        for raw in reply.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*#")))
            let upper = line.uppercased()
            if upper.hasPrefix("TITLE:") && title.isEmpty {
                title = String(line.dropFirst(6))
            } else if upper.hasPrefix("LOGLINE:") && logline.isEmpty {
                logline = String(line.dropFirst(8))
            }
        }
        let strip = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"“”*"))
        title = title.trimmingCharacters(in: strip)
        logline = logline.trimmingCharacters(in: strip)
        if title.isEmpty || title.count > 80 { title = fallbackTitle }
        if logline.isEmpty { logline = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(240)) }
        return (title, logline)
    }

    /// Parses lines like "NAME | description" (also tolerates "-", "—" or ":" as the separator).
    static func parseCharacters(_ reply: String, max: Int = 8) -> [(name: String, description: String)] {
        var out: [(name: String, description: String)] = []
        let bullets = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-•*0123456789.)#"))
        for raw in reply.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: bullets)
            if line.isEmpty { continue }
            var name = line, desc = ""
            for sep in ["|", " — ", " – ", " - ", ":"] {
                if let r = line.range(of: sep) {
                    name = String(line[..<r.lowerBound])
                    desc = String(line[r.upperBound...])
                    break
                }
            }
            let strip = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "*\"“”"))
            name = name.trimmingCharacters(in: strip)
            desc = desc.trimmingCharacters(in: strip)
            if name.isEmpty || name.count > 40 || name.split(separator: " ").count > 5 { continue }
            if out.contains(where: { $0.name.lowercased() == name.lowercased() }) { continue }
            out.append((name, desc))
            if out.count >= max { break }
        }
        return out
    }

    static func screenplayText(production: Production, episodes: [Episode]) -> String {
        var s = production.title.uppercased() + "\n\n"
        for e in episodes.sorted(by: { ($0.season, $0.number) < ($1.season, $1.number) }) {
            s += "==== S\(e.season)E\(e.number) — \(e.title) ====\n"
            if !e.logline.isEmpty { s += e.logline + "\n" }
            s += "\n" + e.script + "\n\n"
        }
        return s
    }
}

enum AdaptationError: LocalizedError {
    case nothingSummarized
    var errorDescription: String? {
        "JARVIS could not summarize any part of this book, so no screenplay was planned. Nothing was made up in its place."
    }
}

// MARK: - CHRONOS executor

extension JobRunner {
    func runAdaptation(planID: UUID?, progress: @escaping @MainActor (Double, String) -> Void,
                       cancelled: @escaping () -> Bool) async throws -> String {
        guard var plan = store.library.plans.first(where: { $0.id == planID }),
              let book = store.library.books.first(where: { $0.id == plan.bookID }) else { throw JobError.missing("book adaptation plan") }
        guard Jarvis.isAvailable else { throw JarvisError.unavailable(Jarvis.availabilityDescription) }
        let textURL = AppPaths.books.appendingPathComponent(book.textFileName)
        guard let text = try? String(contentsOf: textURL, encoding: .utf8), !text.isEmpty else { throw JobError.missing("book text") }
        let chunks = BookAdapter.chunks(text)
        let planKey = plan.id

        // Phase 1 — read the whole book, part by part (checkpoint after every part).
        while plan.chunkSummaries.count < chunks.count {
            if cancelled() { throw AnalysisError.cancelled }
            let i = plan.chunkSummaries.count
            let prompt = "This is part \(i + 1) of \(chunks.count) of the book \"\(book.title)\". Summarize what happens in under 110 words: events in order, which characters are involved, where it takes place, and anything that changes. Use plain sentences. Do not add anything that is not in the text.\n\nTEXT:\n\(chunks[i])"
            do {
                let s = try await Jarvis.ask(prompt, department: .continuity)
                plan.chunkSummaries.append(s.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch {
                if cancelled() || !Jarvis.isAvailable { throw error }
                plan.chunkSummaries.append("")      // the model declined or failed on this part; keep going
                plan.skippedChunks += 1
            }
            if let pi = store.library.plans.firstIndex(where: { $0.id == planKey }) { store.library.plans[pi] = plan }
            progress(0.3 * Double(i + 1) / Double(chunks.count), "Reading the book — part \(i + 1) of \(chunks.count)")
        }
        let summaries = plan.chunkSummaries.filter { !$0.isEmpty }
        guard !summaries.isEmpty else { throw AdaptationError.nothingSummarized }

        let units = plan.isFeature ? 1 : max(1, plan.episodes)
        let sectionsPerUnit = BookAdapter.sections(forMinutes: plan.minutesPerEpisode)

        // Phase 2 — plan the season or feature and create the production.
        if plan.productionID == nil || store.production(plan.productionID) == nil {
            var episodes: [Episode] = []
            for u in 0..<units {
                if cancelled() { throw AnalysisError.cancelled }
                progress(0.3 + 0.08 * Double(u) / Double(units), plan.isFeature ? "Planning the feature film" : "Planning episode \(u + 1) of \(units)")
                let mine = Array(summaries[BookAdapter.slice(summaries.count, groups: units, index: u)])
                let fallback = plan.isFeature ? book.title : "Episode \(u + 1)"
                let ask = "These are the events from the book \"\(book.title)\" that \(plan.isFeature ? "this feature film" : "episode \(u + 1) of \(units)") must cover:\n\(BookAdapter.condense(mine, budget: 5000))\n\nReply in exactly this format and nothing else:\nTITLE: <a short title>\nLOGLINE: <one sentence>"
                var title = fallback, logline = ""
                if let reply = try? await Jarvis.ask(ask, department: .executiveProducer) {
                    let parsed = BookAdapter.parseTitleLogline(reply, fallbackTitle: fallback)
                    title = parsed.title
                    logline = parsed.logline
                } else if cancelled() { throw AnalysisError.cancelled }
                var e = Episode(season: 1, number: u + 1, title: title)
                e.logline = logline
                e.targetRuntimeMinutes = plan.minutesPerEpisode
                e.outline = (0..<sectionsPerUnit).map { k in
                    let r = BookAdapter.slice(mine.count, groups: sectionsPerUnit, index: k)
                    return BookAdapter.condense(Array(mine[r]), budget: 700)
                }
                episodes.append(e)
            }
            progress(0.38, "Writing the series bible")
            let loglines = episodes.map { "\($0.title): \($0.logline)" }
            var p = Production(title: plan.isFeature ? "\(book.title) — Feature Film" : "\(book.title) — The Series")
            p.kind = .original
            p.mode = .faithful
            p.style = plan.isFeature ? .feature : .yaDrama
            p.rightsConfirmed = book.rightsConfirmed
            p.channelID = store.ownerChannel?.id
            p.aspect = store.db.settings.defaultAspect
            p.episodes = episodes
            p.memory = ["Adapted from the book \"\(book.title)\"\(book.author.isEmpty ? "" : " by \(book.author)"), imported by the owner who confirmed the right to adapt it."]
            let overview = BookAdapter.condense(loglines, budget: 4500)
            if let bible = try? await Jarvis.ask("Write a series bible in under 150 words for a screen adaptation of the book \"\(book.title)\": premise, tone, setting and the main characters. Based only on this outline:\n\(overview)", department: .executiveProducer) {
                p.bible = bible
            } else if cancelled() { throw AnalysisError.cancelled }
            if let list = try? await Jarvis.ask("List the main characters (at most 8) of this story, one per line, in exactly this format:\nNAME | one-line description\nUse only characters that appear here:\n\(BookAdapter.condense(summaries, budget: 5000))", department: .casting) {
                for c in BookAdapter.parseCharacters(list) {
                    var ch = FictionalCharacter(name: c.name)
                    ch.source = .originalUniverse
                    ch.backstory = c.description
                    store.characters.append(ch)
                    p.castSlots.append(CastSlot(roleName: c.name, characterID: ch.id))
                }
            } else if cancelled() { throw AnalysisError.cancelled }
            store.db.productions.insert(p, at: 0)
            plan.productionID = p.id
            if let pi = store.library.plans.firstIndex(where: { $0.id == planKey }) { store.library.plans[pi] = plan }
        }
        guard let pid = plan.productionID else { throw JobError.missing("production") }
        var note = "Read \(chunks.count) parts of \"\(book.title)\""
        if plan.skippedChunks > 0 { note += " (\(plan.skippedChunks) parts could not be summarized and were left out)" }
        if !plan.writeScripts {
            return note + ". Planned \(units) \(plan.isFeature ? "feature" : "episodes") with an outline for every script section. Scripts were not written — open the production to write them."
        }

        // Phase 3 — write every script section (checkpoint after each one).
        let episodeIDs = (store.production(pid)?.episodes ?? []).sorted { ($0.season, $0.number) < ($1.season, $1.number) }.map { $0.id }
        let totalSections = max(1, episodeIDs.count * sectionsPerUnit)
        var written = 0
        for (ei, eid) in episodeIDs.enumerated() {
            while true {
                if cancelled() { throw AnalysisError.cancelled }
                guard let p = store.production(pid), let e = store.episode(pid, eid) else { break }
                let k = e.scriptSections.count
                if k >= sectionsPerUnit { break }
                progress(0.4 + 0.6 * Double(ei * sectionsPerUnit + k) / Double(totalSections),
                         "Writing \(plan.isFeature ? "the film" : "episode \(ei + 1) of \(episodeIDs.count)") — section \(k + 1) of \(sectionsPerUnit)")
                let beat = e.outline.flatMap { $0.indices.contains(k) ? $0[k] : nil }
                var result: (section: String, summary: String)? = nil
                var lastError: Error? = nil
                for _ in 0..<2 where result == nil {
                    do {
                        result = try await Jarvis.writeScriptSection(production: p, episode: e, sectionIndex: k, totalSections: sectionsPerUnit,
                                                                     cast: store.castDescription(p), beat: beat)
                    } catch {
                        lastError = error
                        if cancelled() { throw AnalysisError.cancelled }
                    }
                }
                guard let r = result else { throw lastError ?? JarvisError.unavailable("no reply") }
                guard var latest = store.episode(pid, eid) else { break }
                latest.scriptSections.append(r.section)
                latest.continuitySummary = r.summary
                store.updateEpisode(pid, latest)
                written += 1
            }
            if var done = store.episode(pid, eid), done.shots.isEmpty, !done.scriptSections.isEmpty {
                done.shots = Jarvis.shots(fromScript: done.script, characters: store.characters)
                store.updateEpisode(pid, done)
            }
        }
        return note + ". Wrote \(written) script sections across \(episodeIDs.count) \(plan.isFeature ? "feature" : "episodes") and built the shot lists. Footage still has to be filmed or imported before an episode can be exported and posted."
    }
}
