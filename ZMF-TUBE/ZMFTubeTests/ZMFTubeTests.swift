import XCTest
@testable import ZMFTube

@MainActor
final class ZMFTubeTests: XCTestCase {
    let sampleGED = """
    0 HEAD
    1 CHAR UTF-8
    0 @I1@ INDI
    1 NAME John Robert /Smith/
    1 SEX M
    1 BIRT
    2 DATE 12 MAR 1931
    2 PLAC Rochester, New York
    1 DEAT
    2 DATE 1999
    0 @I2@ INDI
    1 NAME Mary /Jones/
    1 SEX F
    0 @I3@ INDI
    1 NAME Alice /Smith/
    1 BIRT
    2 DATE 2001
    0 @I4@ INDI
    1 NAME Ben /Smith/
    0 @F1@ FAM
    1 HUSB @I1@
    1 WIFE @I2@
    1 CHIL @I3@
    1 CHIL @I4@
    0 TRLR
    """

    func testGEDCOMParsesPeopleAndFamilies() {
        let people = GEDCOMParser.parse(sampleGED)
        XCTAssertEqual(people.count, 4)
        let john = people.first { $0.id == "@I1@" }!
        XCTAssertEqual(john.givenName, "John Robert")
        XCTAssertEqual(john.surname, "Smith")
        XCTAssertEqual(john.birthYear, 1931)
        XCTAssertFalse(john.possiblyLiving)
        XCTAssertEqual(Set(john.childIDs), ["@I3@", "@I4@"])
        XCTAssertEqual(john.spouseIDs, ["@I2@"])
        let alice = people.first { $0.id == "@I3@" }!
        XCTAssertTrue(alice.possiblyLiving)
        XCTAssertEqual(Set(alice.parentIDs), ["@I1@", "@I2@"])
        XCTAssertEqual(GEDCOMParser.siblings(of: alice, in: people).map { $0.id }, ["@I4@"])
    }

    func testCRLFAndBOM() {
        let text = "\u{FEFF}0 @I1@ INDI\r\n1 NAME Zed /Ward/\r\n0 TRLR\r\n"
        let people = GEDCOMParser.parse(text)
        XCTAssertEqual(people.first?.fullName, "Zed Ward")
    }

    func testScriptToShots() {
        let script = """
        INT. KITCHEN - NIGHT

        Maya pours coffee and stares at the window.

        MAYA
        Did you hear that?

        LEO
        (whispering)
        It's just the wind.

        EXT. STREET - CONTINUOUS

        Something moves between the houses.
        """
        let maya = FictionalCharacter(name: "Maya")
        let shots = Jarvis.shots(fromScript: script, characters: [maya])
        XCTAssertEqual(shots.count, 2)
        XCTAssertEqual(shots[0].dialogue.count, 2)
        XCTAssertEqual(shots[0].dialogue[0].characterID, maya.id)
        XCTAssertEqual(shots[0].dialogue[1].speaker, "Leo")
        XCTAssertTrue(shots[1].heading.hasPrefix("EXT."))
    }

    func testVisibilityRelease() {
        var v = VideoItem(title: "x")
        v.visibility = .scheduled
        v.releaseDate = Date().addingTimeInterval(-10)
        XCTAssertTrue(v.isReleased)
        v.releaseDate = Date().addingTimeInterval(1000)
        XCTAssertFalse(v.isReleased)
    }

    func testCatalogNeverClaimsVideoGeneration() {
        let video = Seed.modelCatalog().filter { $0.category == .video }
        XCTAssertFalse(video.isEmpty)
        XCTAssertTrue(video.allSatisfy { $0.status != .implementedNotDeviceTested && $0.status != .testedOnDevice })
    }
}
