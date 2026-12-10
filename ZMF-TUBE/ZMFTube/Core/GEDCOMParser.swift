import Foundation

/// Minimal, dependency-free GEDCOM 5.5 / 5.5.1 / 7 reader for individuals and families.
enum GEDCOMParser {
    struct Line {
        let level: Int
        let xref: String?
        let tag: String
        let value: String
    }

    static func parseLine(_ raw: Substring) -> Line? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        var parts = s.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard let level = Int(parts.first ?? "") else { return nil }
        parts = parts.count > 1 ? parts[1].split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init) : []
        guard !parts.isEmpty else { return nil }
        var xref: String? = nil
        var tag = parts[0]
        var rest = parts.count > 1 ? parts[1] : ""
        if tag.hasPrefix("@") && tag.hasSuffix("@") && tag.count > 2 {
            xref = tag
            let more = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            tag = more.first ?? ""
            rest = more.count > 1 ? more[1] : ""
        }
        return Line(level: level, xref: xref, tag: tag.uppercased(), value: rest)
    }

    static func decode(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        return String(decoding: data, as: UTF8.self)
    }

    static func parse(_ text: String) -> [GenealogyPerson] {
        var cleaned = text
        if cleaned.hasPrefix("\u{FEFF}") { cleaned.removeFirst() }
        let lines = cleaned.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).compactMap(parseLine)

        var people: [String: GenealogyPerson] = [:]
        var order: [String] = []
        struct Fam { var husb: String?; var wife: String?; var children: [String] = [] }
        var fams: [String: Fam] = [:]

        var recordType = ""
        var recordID = ""
        var level1Tag = ""
        var lastTextTarget = ""   // "note"

        for line in lines {
            if line.level == 0 {
                recordType = line.tag
                recordID = line.xref ?? ""
                level1Tag = ""
                if recordType == "INDI" && !recordID.isEmpty {
                    people[recordID] = GenealogyPerson(id: recordID)
                    order.append(recordID)
                } else if recordType == "FAM" && !recordID.isEmpty {
                    fams[recordID] = Fam()
                }
                continue
            }
            if recordType == "INDI", var p = people[recordID] {
                if line.level == 1 {
                    level1Tag = line.tag
                    switch line.tag {
                    case "NAME":
                        if p.givenName.isEmpty && p.surname.isEmpty {
                            let (g, s) = splitName(line.value)
                            p.givenName = g; p.surname = s
                        }
                    case "SEX": p.sex = line.value
                    case "NOTE":
                        p.notes += (p.notes.isEmpty ? "" : "\n") + line.value
                        lastTextTarget = "note"
                    default: break
                    }
                } else if line.level == 2 {
                    switch (level1Tag, line.tag) {
                    case ("BIRT", "DATE"): p.birthDate = line.value
                    case ("BIRT", "PLAC"): p.birthPlace = line.value
                    case ("DEAT", "DATE"): p.deathDate = line.value
                    case ("DEAT", "PLAC"): p.deathPlace = line.value
                    case ("NAME", "GIVN"): if p.givenName.isEmpty { p.givenName = line.value }
                    case ("NAME", "SURN"): if p.surname.isEmpty { p.surname = line.value }
                    case ("NOTE", "CONT"): if lastTextTarget == "note" { p.notes += "\n" + line.value }
                    case ("NOTE", "CONC"): if lastTextTarget == "note" { p.notes += line.value }
                    default: break
                    }
                    if level1Tag == "DEAT" && p.deathDate.isEmpty { p.deathDate = "Deceased" }
                }
                if line.level == 1 && line.tag == "DEAT" && p.deathDate.isEmpty {
                    p.deathDate = line.value.uppercased() == "Y" || line.value.isEmpty ? "Deceased" : line.value
                }
                people[recordID] = p
            } else if recordType == "FAM", var f = fams[recordID], line.level == 1 {
                switch line.tag {
                case "HUSB": f.husb = line.value
                case "WIFE": f.wife = line.value
                case "CHIL": f.children.append(line.value)
                default: break
                }
                fams[recordID] = f
            }
        }

        for (_, f) in fams {
            let partners = [f.husb, f.wife].compactMap { $0 }
            for a in partners {
                for b in partners where b != a {
                    if people[a]?.spouseIDs.contains(b) == false { people[a]?.spouseIDs.append(b) }
                }
                for c in f.children where people[a]?.childIDs.contains(c) == false { people[a]?.childIDs.append(c) }
            }
            for c in f.children {
                for a in partners where people[c]?.parentIDs.contains(a) == false { people[c]?.parentIDs.append(a) }
            }
        }
        return order.compactMap { people[$0] }
    }

    static func splitName(_ raw: String) -> (String, String) {
        // "John Robert /Smith/ Jr."
        let parts = raw.components(separatedBy: "/")
        if parts.count >= 3 {
            let given = (parts[0] + " " + parts[2]).trimmingCharacters(in: .whitespaces)
            return (given, parts[1].trimmingCharacters(in: .whitespaces))
        }
        return (raw.trimmingCharacters(in: .whitespaces), "")
    }

    static func siblings(of p: GenealogyPerson, in all: [GenealogyPerson]) -> [GenealogyPerson] {
        guard !p.parentIDs.isEmpty else { return [] }
        let parents = Set(p.parentIDs)
        return all.filter { $0.id != p.id && !parents.isDisjoint(with: $0.parentIDs) }
    }
}
