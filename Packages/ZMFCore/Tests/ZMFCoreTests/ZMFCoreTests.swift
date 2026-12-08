// SPDX-License-Identifier: AGPL-3.0-only
import XCTest
@testable import ZMFCore

final class FountainTests: XCTestCase {
    let sample = """
    Title: The Last Light
    Author: Test

    INT. LIGHTHOUSE - NIGHT

    Rain hammers the glass. MAYA (30s) climbs the iron stairs, a FISHERMAN watching from below.

    MAYA
    (whispering)
    It's still burning.

    ELI (V.O.)
    It always will.

    EXT. HARBOR - DAY #7#

    ELI waits on the dock holding a letter.

    MAYA
    You came back.

    ELI
    I never left.

    CUT TO:
    """

    func testParsesScenesAndDialogue() {
        let doc = FountainParser.parse(sample)
        XCTAssertEqual(doc.titlePage["Title"], "The Last Light")
        XCTAssertEqual(doc.scenes.count, 2)
        XCTAssertEqual(doc.scenes[0].heading.location, "LIGHTHOUSE")
        XCTAssertEqual(doc.scenes[0].heading.timeOfDay, "NIGHT")
        XCTAssertTrue(doc.scenes[0].heading.interior)
        XCTAssertEqual(doc.scenes[1].number, 7)
        XCTAssertTrue(doc.scenes[1].heading.exterior)
        let d = doc.scenes[0].dialogue
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d[0].character, "MAYA")
        XCTAssertEqual(d[0].parenthetical, "(whispering)")
        XCTAssertEqual(d[1].character, "ELI")
        XCTAssertTrue(doc.elements.contains { $0.kind == .transition && $0.text == "CUT TO:" })
    }

    func testFormatRoundTrip() {
        let doc = FountainParser.parse(sample)
        let again = FountainParser.parse(FountainParser.format(doc))
        XCTAssertEqual(again.scenes.count, 2)
        XCTAssertEqual(again.scenes[0].dialogue.map(\.text), doc.scenes[0].dialogue.map(\.text))
    }

    func testCharacterExtraction() {
        let roles = CharacterExtractor.extract(from: FountainParser.parse(sample))
        let names = roles.map(\.name)
        XCTAssertTrue(names.contains("MAYA"))
        XCTAssertTrue(names.contains("ELI"))
        XCTAssertTrue(names.contains("FISHERMAN"), "non-speaking character introduced in caps: \(names)")
        XCTAssertEqual(roles.first { $0.name == "FISHERMAN" }?.speaking, false)
        XCTAssertEqual(roles.first { $0.name == "FISHERMAN" }?.category, .background)
        XCTAssertEqual(roles.first { $0.name == "MAYA" }?.category, .main)
    }

    func testExtractionPreservesIDs() {
        let doc = FountainParser.parse(sample)
        let first = CharacterExtractor.extract(from: doc)
        let second = CharacterExtractor.extract(from: doc, existing: first)
        XCTAssertEqual(first.first { $0.name == "MAYA" }?.id, second.first { $0.name == "MAYA" }?.id)
    }

    func testMagoAliasRule() {
        XCTAssertTrue(CharacterExtractor.aliasesMatch("EMILIA", "EMILIA WORK CLOTHES"))
        XCTAssertFalse(CharacterExtractor.aliasesMatch("TECH", "TECH 2"))
        XCTAssertTrue(CharacterExtractor.aliasesMatch("HER / EMILIA", "EMILIA (V.O.)"))
        XCTAssertFalse(CharacterExtractor.aliasesMatch("ALEX SMITH", "ALEX JONES"))
    }

    func testFDX() {
        let fdx = #"<FinalDraft><Content><Paragraph Type="Scene Heading"><Text>INT. ROOM - DAY</Text></Paragraph><Paragraph Type="Action"><Text>A door opens.</Text></Paragraph><Paragraph Type="Character"><Text>ANA</Text></Paragraph><Paragraph Type="Dialogue"><Text>Hello.</Text></Paragraph></Content></FinalDraft>"#
        let doc = FountainParser.parse(FountainParser.fountain(fromFDX: fdx))
        XCTAssertEqual(doc.scenes.count, 1)
        XCTAssertEqual(doc.scenes[0].dialogue.first?.character, "ANA")
    }
}

final class PlanningTests: XCTestCase {
    func production() -> (Production, [ActorProfile]) {
        var p = Production(title: "Test", format: .shortFilm, mode: .prompt)
        p.screenplay.fountain = """
        INT. KITCHEN - NIGHT

        NORA pours coffee. Her hand shakes.

        NORA
        You lied to me.

        SAM
        (softly)
        I protected you.

        NORA
        From what?

        SAM
        From me.

        Nora sets the cup down, her knife on the table.
        """
        p.characters = CharacterExtractor.extract(from: p.screenplay.document)
        var a = ActorProfile(name: "Zach"); a.consent.appearanceConsent = true; a.consent.grantedAt = Date()
        let nora = p.characters.first { $0.name == "NORA" }!
        p.casting = [CastingAssignment(characterID: nora.id, actorID: a.id)]
        return (p, [a])
    }

    func testShotPlanCoversAllDialogue() {
        let (p, actors) = production()
        let shots = ShotPlanner.plan(production: p, actors: actors)
        XCTAssertGreaterThanOrEqual(shots.count, 4)
        XCTAssertEqual(shots.flatMap(\.dialogue).count, 4)
        XCTAssertEqual(shots.first?.size, .establishing)
        XCTAssertTrue(Set(shots.map(\.code)).count == shots.count)
        XCTAssertTrue(ContinuityEngine.warnings(shots).contains { $0.note.contains("SAM is uncast") })
    }

    func testLockedShotPreserved() {
        var (p, actors) = production()
        p.shots = ShotPlanner.plan(production: p, actors: actors)
        p.shots[1].locked = true
        p.shots[1].performance = "APPROVED TAKE"
        let replanned = ShotPlanner.plan(production: p, actors: actors)
        XCTAssertEqual(replanned[1].performance, "APPROVED TAKE")
        XCTAssertEqual(replanned[1].id, p.shots[1].id)
    }

    func testShotVersionLock() {
        var s = Shot(code: "S01-01", sceneNumber: 1, index: 0, duration: 3, cast: [], dialogue: [], performance: "", size: .wide, move: .locked,
                     location: "X", interior: true, timeOfDay: "DAY", lighting: "", costumes: "", props: [], action: "", generationPrompt: "")
        let v1 = ShotVersion(method: .imageBased, backend: .imageToMotion, note: "1")
        s.addVersion(v1)
        s.locked = true
        s.addVersion(ShotVersion(method: .imageBased, backend: .imageToMotion, note: "2"))
        XCTAssertEqual(s.pinnedVersion?.id, v1.id)
        XCTAssertEqual(s.versions.count, 2)
    }

    func testSchedule() {
        let (p, _) = production()
        let days = BreakdownExtractor.schedule(p.screenplay.document)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].location, "KITCHEN")
        XCTAssertTrue(BreakdownExtractor.props(p.screenplay.document).contains("Knife"))
    }
}

final class ZipTests: XCTestCase {
    /// A stored + a deflated entry, built by Python's zipfile (bytes embedded).
    func testInflateFixedAndDynamic() throws {
        // "hello hello hello hello zmf" deflated (fixed Huffman) via zlib raw.
        let b64 = "UEsDBBQAAAAIAAAAIVBRUcf8DQAAABsAAAAFAAAAYS50eHTLSM3JyVfIwCCrctMAUEsDBBQAAAAAAAAAIVDCQSQ1AwAAAAMAAAAFAAAAYi50eHRhYmNQSwMEFAAAAAgAAAAhUB8Eib40AgAA4QoAAAUAAABjLnR4dG2WYY7jMAiFr5KrZXejbdVOu3Ijreb2IwOG79n50bTFGB7wgDyO49/RtuN53573v7dz+/P+/4qft739erfp63O+29f2/n3sr63tk+p5O+LIn91slz2P8zzShLtwUQstN/M593v72JXxcX9f+/cO6y5s6SeMdQXT7CcKO8XhookVAisvdseVHN7DkxUi94l8hSQ8xL/4MluL2e7bDNij54FwNYdx0ipcZtrtJUBDYEYSFDAPhCwd8izBAklciwvIOarP2nbk43OBkg56VP16G/lJqeTM/HdzCsWcIgAjVMETjpgCXU+eEA/8pRLSoVqSoiRiwllBj7q2OS95J/57OUyaBCUr/XlVh6SXq8BmQMGhFsUOmCp3iEST/soIDXOcJUi7IdmqYQI8JFJmv5g0Mlf1DaAYNyFRdOg+UKuKQDW0HK7NYwildQGtA45FFJgGdE6PCpuxx4WaBTSTPOs/+uFIUiAfDKp+nAYpJqL7HwYYwzAspaRCsQUMRPdAq58gB1BSZk6cIN/XiYDWn8e9TGYrxgXb50kULrX7KdQvVC7XmSy8Ry1ZDFjMiphQCE+RiSMdqSWTLgEm9voEQRayduhgVHGe8Eq57a+pNWVsaQZq6ykzaRrlLV6xI3TuFm1H8y2vEPNO0gF1MYrYkKCB8F/KzU0r+5S5v2RZu2rC9R2MPVdVwbvM1GJxovTJ6bE4lDVV9BngRp2ZnaqNtFgRo4hDFupWWDfcCuvqneGyO9Y3sX7/B1BLAQIUAxQAAAAIAAAAIVBRUcf8DQAAABsAAAAFAAAAAAAAAAAAAACAAQAAAABhLnR4dFBLAQIUAxQAAAAAAAAAIVDCQSQ1AwAAAAMAAAAFAAAAAAAAAAAAAACAATAAAABiLnR4dFBLAQIUAxQAAAAIAAAAIVAfBIm+NAIAAOEKAAAFAAAAAAAAAAAAAACAAVYAAABjLnR4dFBLBQYAAAAAAwADAJkAAACtAgAAAAA="
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t.zip")
        try Data(base64Encoded: b64)!.write(to: url)
        let z = try ZipArchive(url: url)
        XCTAssertEqual(z.entries.count, 3)
        XCTAssertEqual(String(decoding: try z.data(for: z.entry("a.txt")!), as: UTF8.self), "hello hello hello hello zmf")
        XCTAssertEqual(String(decoding: try z.data(for: z.entry("b.txt")!), as: UTF8.self), "abc")
        let c = String(decoding: try z.data(for: z.entry("c.txt")!), as: UTF8.self)   // dynamic Huffman block, CRC-verified
        XCTAssertEqual(c.split(separator: " ").count, 500)
    }

    func testCRC() {
        var c = CRC32(); c.update(Data("123456789".utf8))
        XCTAssertEqual(c.value, 0xCBF43926)
    }
}

final class AudioTests: XCTestCase {
    func testAnalysisAndSilence() {
        let sr = 16000
        var x = [Float](repeating: 0, count: sr)               // 1 s silence
        x += (0..<(sr * 4)).map { Float(sin(Double($0) * 0.05) * 0.4) }  // 4 s tone "speech"
        x += [Float](repeating: 0, count: sr)
        let r = AudioDSP.analyze(x, sampleRate: sr)
        XCTAssertEqual(r.durationSeconds, 6, accuracy: 0.01)
        XCTAssertGreaterThan(r.speechSeconds, 3.5)
        XCTAssertEqual(r.clippedRatio, 0)
        let trimmed = AudioDSP.removeSilence(x, sampleRate: sr)
        XCTAssertLessThan(Double(trimmed.count) / Double(sr), 4.5)
        let clipped = x.map { max(-1, min(1, $0 * 4)) }
        XCTAssertGreaterThan(AudioDSP.analyze(clipped, sampleRate: sr).clippedRatio, 0.001)
    }

    func testWAVRoundTrip() {
        let x: [Float] = (0..<1000).map { Float(sin(Double($0) / 10)) * 0.5 }
        let d = WAV.encode(x, sampleRate: 22050)
        let back = WAV.decode(d)!
        XCTAssertEqual(back.sampleRate, 22050)
        XCTAssertEqual(back.samples.count, 1000)
        XCTAssertEqual(back.samples[100], x[100], accuracy: 0.001)
    }

    func testProceduralScoreAndFoley() {
        for m in ScoreMood.allCases {
            let s = ProceduralAudio.score(mood: m, seconds: 2, sampleRate: 8000)
            XCTAssertEqual(s.count, 16000)
            XCTAssertGreaterThan(s.map(abs).max()!, 0.1)
        }
        XCTAssertEqual(ProceduralAudio.foley(.doorKnock, seconds: 1, sampleRate: 8000).count, 8000)
        XCTAssertEqual(ProceduralAudio.ambience(.rain, seconds: 1, sampleRate: 8000).count, 8000)
    }

    func testLipSync() {
        let sr = 16000
        let x: [Float] = (0..<sr).map { i in Float(sin(Double(i) * 0.1)) * (i > sr / 4 ? 0.5 : 0) }
        let frames = LipSync.track(text: "Hello moon", samples: x, sampleRate: sr)
        XCTAssertEqual(frames.count, 24)
        XCTAssertEqual(frames.first?.viseme, .rest)
        XCTAssertTrue(frames.contains { $0.viseme == .mbp || $0.viseme == .oo || $0.viseme == .oh })
    }
}

final class PipelineTests: XCTestCase {
    func testPipelineProgress() {
        var s = PipelineState()
        XCTAssertEqual(s.nextStep, .analyzeStory)
        s.set(.analyzeStory, .done)
        s.set(.productionBible, .skipped)
        XCTAssertEqual(s.nextStep, .writeScreenplay)
        XCTAssertEqual(s.progress, 2.0 / 17.0, accuracy: 1e-9)
    }

    func testGovernor() {
        let ok = DeviceConditions(thermal: .nominal, lowPowerMode: false, batteryLevel: 0.15, charging: false, availableMemoryMB: 3000, freeStorageMB: 20000)
        XCTAssertEqual(ResourceGovernor.decide(peakMemoryMB: 1500, outputMB: 10, conditions: ok, productionMode: false), .proceed)
        var hot = ok; hot.thermal = .serious
        if case .wait = ResourceGovernor.decide(peakMemoryMB: 100, outputMB: 1, conditions: hot, productionMode: false) {} else { XCTFail() }
        var tight = ok; tight.availableMemoryMB = 800
        if case .wait = ResourceGovernor.decide(peakMemoryMB: 1500, outputMB: 1, conditions: tight, productionMode: false) {} else { XCTFail() }
    }

    func testTimelineUndo() {
        var t = Timeline()
        var undo = UndoStack<Timeline>()
        undo.push(t)
        t.append(Clip(assetFile: "a.mov", start: 0, duration: 3), to: .video)
        t.append(Clip(assetFile: "b.mov", start: 0, duration: 2), to: .video)
        XCTAssertEqual(t.duration, 5)
        XCTAssertEqual(t.track(.video)?.clips[1].start, 3)
        let prev = undo.undo(current: t)!
        XCTAssertEqual(prev.duration, 0)
        XCTAssertEqual(undo.redo(current: prev)?.duration, 5)
        XCTAssertEqual(Timeline.value(at: 0.5, keys: [Keyframe(time: 0, value: 0), Keyframe(time: 1, value: 1)], default: 1), 0.5, accuracy: 1e-9)
    }

    func testUniverseConflicts() {
        var u = Universe(name: "ZMF")
        let pid = UUID()
        u.productions[pid] = .canon
        var e1 = UniverseEvent(year: 2020, title: "Fall"); e1.facts["MAYA.status"] = "deceased"; e1.productionID = pid
        var e2 = UniverseEvent(year: 2022, title: "Return"); e2.facts["MAYA.status"] = "alive"; e2.productionID = pid
        u.events = [e1, e2]
        XCTAssertEqual(u.conflicts().count, 1)
        u.productions[pid] = .alternate
        XCTAssertEqual(u.conflicts().count, 0)
    }

    func testExportSizes() {
        var e = ExportSettings(); e.resolution = .p1080; e.aspect = .vertical
        XCTAssertEqual(e.renderSize().width, 1080); XCTAssertEqual(e.renderSize().height, 1920)
        e.aspect = .widescreen; e.resolution = .uhd
        XCTAssertEqual(e.renderSize().width, 3840)
    }
}

struct MockLLM: TextGenerator {
    var modelName: String { "mock" }
    func generate(system: String, prompt: String, maxTokens: Int, temperature: Float) async throws -> String {
        if prompt.contains("Return ONLY JSON") && prompt.contains("scenes") {
            return #"<think>plan</think>```json{"title":"Night Ferry","logline":"Two strangers.","genre":"Drama","scenes":[{"act":"Act One","heading":"INT. FERRY - NIGHT","summary":"They meet","characters":["ANA","LEO"]},{"act":"Act Two","heading":"EXT. DECK - NIGHT","summary":"Truth","characters":["ANA","LEO"]}]}```"#
        }
        return "INT. FERRY - NIGHT\n\nWaves slap the hull. ANA grips the rail.\n\nANA\nWhere are we going?\n\nLEO\nHome.\n"
    }
}

final class ScreenwriterTests: XCTestCase {
    func testWritesEveryScene() async throws {
        let w = Screenwriter(llm: MockLLM())
        let o = try await w.outline(premise: "ferry", format: .shortFilm, genre: "Drama", minutes: 2)
        XCTAssertEqual(o.scenes.count, 2)
        let script = try await w.writeScreenplay(outline: o, style: "noir", copyright: "©") { _, _, _ in }
        let doc = FountainParser.parse(script)
        XCTAssertEqual(doc.scenes.count, 2)
        XCTAssertTrue(script.contains("# Act Two"))
        XCTAssertEqual(ProductionCommand.parse("Make the scene more emotional"), .moreEmotional)
    }

    func testChapterSplit() {
        let text = (1...3).map { "Chapter \($0)\n\n" + String(repeating: "Word ", count: 50) }.joined(separator: "\n\n")
        let ch = ChapterSplitter.split(text)
        XCTAssertEqual(ch.count, 3)
        XCTAssertEqual(ch[1].title, "Chapter 2")
        let bible = StoryBibleBuilder.build(title: "T", chapters: [Chapter(index: 0, title: "1", text: "Anna walked into the kitchen. Anna smiled. Later Anna left the kitchen with Brook. Brook laughed. Brook cried.")])
        XCTAssertTrue(bible.characters.contains { $0.name == "Anna" })
        XCTAssertFalse(bible.search("kitchen").isEmpty)
    }
}
