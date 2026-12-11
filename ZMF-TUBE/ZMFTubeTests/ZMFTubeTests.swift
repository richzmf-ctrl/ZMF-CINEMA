import XCTest
import SceneKit
import Metal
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

    // MARK: v0.1.1

    func testEPUBImport() throws {
        let b64 = "UEsDBBQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACAC5rIpdHgvXyZkAAADdAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxVjsEOwiAQRH+l4Wpa9EoAExPPmvgFK90qEXYJUKN/L3qoeptk5s2M3j5i6O6Yi2cyYjOsxdZqx1TBE+Z/p2tZKkbMmRRD8UURRCyqOsUJaWQ3R6SqPjG1lAirM3OdfMDyld00h9AnqFcjDvvd8STfQMMHTpPoIo4e+vpMaASkFLyD2o5IxnMqDXM3uOCqLQlptfzpl8uufQFQSwMEFAAAAAgAuayKXXSru8T0AAAAwQEAABEAAABPRUJQUy9jb250ZW50Lm9wZo2RwW7DIAyGXwUh7TQNJ9lhUkWo1GfoaTcEToMKARFvyd5+jCatpl12tf/vsy3L4xo8+8Q8uzj1vBUNPyqZtLnqC7LSm+aej0TpALAsi3A2DSLmC3RN8wYxDfwBvxZYyYCkrSZ9gw/W3Pn0kX1lrQH0GHCiGVrRQqGsOZAjj+o8IjvjTOwU41XCvf6TMBk1xazeRY1grv29KmEfXZbQkxtKRElHGNiYceg54Upgxk6sIwXPmbM9Nx1nAa3TL/SVsOc6Je+MpnIQ1NhzOYPD5qlEy3/7nrqm3ZX/UsFjuzm5CW/yoiz+Ki4j4G+xq+xGwPYi9Q1QSwMEFAAAAAgAuayKXSBfUp2LAAAAswAAABUAAABPRUJQUy90ZXh0L2NoIDEueGh0bWwljsEKwjAQRH9lodCjaUQ8mCUXTwriN6xmIWLahHTRBvHfTc1phzczzKKXMVj0TM6iPCSwXVA1gbOUetLnHkPMh8zui6oxVK1xi67UtrZHT0k4w3Xi6mmLyV4oE/Q0JgPnOMGbwpMd+DjyBlVaEyepdO47vR9MIGHou2U76J2BF+cCK2pR1XbU/9kfUEsDBBQAAAAIALmsil1nwmnHQwAAAEkAAAAUAAAAT0VCUFMvdGV4dC9jaDIueGh0bWyzySjJzbGzScpPqbSzyTC0c85ILChJLVIIKc+30QfybQrsQjJSFVLy84tskor07fILUvNSU/Rs9AvsbPQhuvTBRgAAUEsBAhQDFAAAAAAAAAAhAG9hqywUAAAAFAAAAAgAAAAAAAAAAAAAAIABAAAAAG1pbWV0eXBlUEsBAhQDFAAAAAgAuayKXR4L18mZAAAA3QAAABYAAAAAAAAAAAAAAIABOgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxQSwECFAMUAAAACAC5rIpddKu7xPQAAADBAQAAEQAAAAAAAAAAAAAAgAEHAQAAT0VCUFMvY29udGVudC5vcGZQSwECFAMUAAAACAC5rIpdIF9SnYsAAACzAAAAFQAAAAAAAAAAAAAAgAEqAgAAT0VCUFMvdGV4dC9jaCAxLnhodG1sUEsBAhQDFAAAAAgAuayKXWfCacdDAAAASQAAABQAAAAAAAAAAAAAAIAB6AIAAE9FQlBTL3RleHQvY2gyLnhodG1sUEsFBgAAAAAFAAUAPgEAAF0DAAAAAA=="
        let data = try XCTUnwrap(Data(base64Encoded: b64))
        let book = try BookImporter.epub(data: data, fallbackTitle: "fallback")
        XCTAssertEqual(book.title, "The Test Book")
        XCTAssertEqual(book.author, "Z. Tester")
        XCTAssertTrue(book.text.contains("Mara & Jon walked home."))
        XCTAssertTrue(book.text.contains("late — very late"))
        XCTAssertFalse(book.text.contains("color:red"))
        let one = try XCTUnwrap(book.text.range(of: "Chapter One"))
        let two = try XCTUnwrap(book.text.range(of: "Chapter Two"))
        XCTAssertTrue(one.lowerBound < two.lowerBound, "spine order must be respected")
    }

    func testBookChunksAndPlanning() {
        let para = String(repeating: "word ", count: 150)
        let text = Array(repeating: para, count: 40).joined(separator: "\n\n")
        let chunks = BookAdapter.chunks(text, limit: 2000)
        XCTAssertTrue(chunks.count > 10)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 2000 })
        XCTAssertEqual(chunks.joined(separator: " ").split(separator: " ").count, 150 * 40)
        XCTAssertEqual(BookAdapter.chunks(String(repeating: "x", count: 5000), limit: 2000).count, 3)

        XCTAssertEqual(BookAdapter.sections(forMinutes: 22), 15)
        // Every episode gets source material, even when the book is shorter than the season.
        for i in 0..<10 { XCTAssertFalse(BookAdapter.slice(3, groups: 10, index: i).isEmpty) }
        XCTAssertEqual(BookAdapter.slice(10, groups: 2, index: 0), 0..<5)
        XCTAssertEqual(BookAdapter.slice(10, groups: 2, index: 1), 5..<10)

        let parsed = BookAdapter.parseTitleLogline("**TITLE:** \"The Long Road\"\nLOGLINE: Two friends leave home.", fallbackTitle: "Episode 1")
        XCTAssertEqual(parsed.title, "The Long Road")
        XCTAssertEqual(parsed.logline, "Two friends leave home.")
        let cast = BookAdapter.parseCharacters("1. Mara | A stubborn pilot\n- Jon — her brother\nThis line is far too long to be the name of any character at all in the story")
        XCTAssertEqual(cast.map { $0.name }, ["Mara", "Jon"])
    }

    func testCastMemoryMatching() {
        func sample(_ v: [Float], _ c: [Float]) -> AppearanceSample { AppearanceSample(print: v, color: c) }
        let slotA = UUID(), slotB = UUID(), pid = UUID()
        let memory = [CastMemoryEntry(productionID: pid, slotID: slotA, samples: [sample([1, 0, 0], [1, 0])]),
                      CastMemoryEntry(productionID: pid, slotID: slotB, samples: [sample([0, 1, 0], [0, 1])])]
        let regions = [RegionFeatures(rect: CGRect(x: 0, y: 0, width: 0.5, height: 1), print: [0.9, 0.1, 0], color: [0.9, 0.1]),
                       RegionFeatures(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), print: [0, 1, 0.1], color: [0.1, 0.9]),
                       RegionFeatures(rect: CGRect(x: 0.2, y: 0, width: 0.2, height: 0.2), print: [0, 0, 1], color: [0.5, 0.5])]
        let found = CastRecognizer.suggest(regions: regions, memory: memory, threshold: 0.8)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.first { $0.slotID == slotA }?.rect.minX, 0)
        XCTAssertEqual(found.first { $0.slotID == slotB }?.rect.minX, 0.5)
        XCTAssertTrue(CastRecognizer.suggest(regions: [regions[2]], memory: memory, threshold: 0.8).isEmpty)
    }

    func testOldDataStillLoads() throws {
        // v0.1.0 manifests and episodes have none of the v0.1.1 fields.
        let shotJSON = #"{"id":"00000000-0000-0000-0000-000000000001","sceneIndex":0,"shotIndex":0,"start":0,"end":2,"faceCount":0,"bodyCount":0,"labels":[],"brightness":0.5,"motion":0,"cameraNote":"","dialogue":"","confidence":0.5,"needsReview":false,"reconstruction":""}"#
        let shot = try JSONDecoder().decode(ManifestShot.self, from: Data(shotJSON.utf8))
        XCTAssertNil(shot.roleTags)
    }

    func testCatalogIsHonestAndUnique() {
        let all = Seed.modelCatalog()
        XCTAssertEqual(Set(all.map { $0.name }).count, all.count, "catalog names must be unique (they are the merge key)")
        XCTAssertTrue(all.contains { $0.name == "LTX-Video (2B)" })
        XCTAssertTrue(all.contains { $0.name == "stable-diffusion.cpp (video)" })
        // Nothing that is not built into iOS may be presented as working.
        XCTAssertTrue(all.filter { !$0.builtIn }.allSatisfy { $0.status == .missingModel || $0.status == .hardwareIncompatible })
    }

    // MARK: v0.2.0 — Lifesteal SMP brains

    func testBrainReplyParsing() {
        let known = ["GrimTide", "PixelMarlow"]
        let d = SMPBrain.parse("GOAL: hunt:grimtide\nALLIES: PixelMarlow, Nobody\nSAY: \"You are mine.\"\nWHY: He has the most hearts.", known: known)
        XCTAssertEqual(d?.goal, "hunt:GrimTide")
        XCTAssertEqual(d?.allies ?? [], ["PixelMarlow"])
        XCTAssertEqual(d?.say, "You are mine.")
        // A goal naming a player who does not exist is rejected instead of being passed to the game.
        XCTAssertNil(SMPBrain.parse("GOAL: hunt:Herobrine\nWHY: test", known: known))
        XCTAssertEqual(SMPBrain.parse("goal: none\nsay: nothing", known: known)?.goal, "")
    }

    func testInstinctBrain() {
        var c = SMPCreator(name: "Tester", personality: "", aggression: 0.9, loyalty: 0.1, bravery: 0.9, talkative: 0)
        let unarmed = SMPObservation(name: "Tester", hearts: 10, health: 20, weapon: "", inventory: [:], goal: "", allies: [], nearby: [])
        XCTAssertEqual(SMPBrain.instinct(c, unarmed).goal, "gather")
        let armed = SMPObservation(name: "Tester", hearts: 10, health: 20, weapon: "wooden_sword", inventory: [:], goal: "", allies: [],
                                   nearby: [.init(name: "A", distance: 5, hearts: 10, health: 20, weapon: nil), .init(name: "B", distance: 9, hearts: 4, health: 6, weapon: nil)])
        XCTAssertEqual(SMPBrain.instinct(c, armed).goal, "hunt:B")
        c.bravery = 0.2
        let weak = SMPObservation(name: "Tester", hearts: 2, health: 20, weapon: "wooden_sword", inventory: [:], goal: "", allies: [], nearby: [])
        XCTAssertEqual(SMPBrain.instinct(c, weak).goal, "hide")
        XCTAssertNil(SMPBrain.instinct(c, weak).say)
    }

    func testEngineEventDecoding() throws {
        let json = #"[{"time":1,"kind":"kill","player":"A","other":"B","hearts":11},{"time":2,"kind":"chat","player":"B","text":"gg"}]"#
        let events = try JSONDecoder().decode([SMPEvent].self, from: Data(json.utf8))
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].line, "A killed B and now has 11 hearts")
        let pose = #"{"name":"A","x":1.5,"y":70,"z":-3.5,"yaw":90,"pitch":10,"hp":20,"max":22,"held":"wooden_sword","dead":false,"time":120,"others":[{"name":"B","x":2,"y":70,"z":0,"yaw":0,"hp":18,"max":20,"held":""}]}"#
        let p = try JSONDecoder().decode(POVPose.self, from: Data(pose.utf8))
        XCTAssertEqual(p.others.first?.name, "B")
    }

    /// Runs the real engine inside the iOS test host: world, two AI players, POV feed, mesh and a short video.
    func testEngineRunsInsideTheApp() throws {
        try XCTSkipUnless(EngineBridge.isLinked, "engine framework not linked")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let b = EngineBridge()
        XCTAssertNil(b.start(dataDir: dir.path, listen: ""))
        defer { b.stop() }
        XCTAssertNil(b.addAI("Alpha", aggression: 0.9))
        XCTAssertNil(b.addAI("Beta", aggression: 0.1))
        Thread.sleep(forTimeInterval: 2)
        let pose = try JSONDecoder().decode(POVPose.self, from: Data(b.pose("Alpha").utf8))
        XCTAssertEqual(pose.others.map { $0.name }, ["Beta"])
        let blocks = b.blocks("Alpha", radius: 12)
        XCTAssertGreaterThan(blocks.split(separator: ";").count, 100)
        XCTAssertNotNil(try? JSONDecoder().decode(SMPObservation.self, from: Data(b.observe("Alpha").utf8)))
        XCTAssertEqual((try JSONDecoder().decode([SMPRow].self, from: Data(b.snapshot().utf8))).filter { $0.online }.count, 2)
        XCTAssertTrue(b.setGoal("Alpha", "hunt:Beta"))

        let world = POVWorld()
        world.apply(pose)
        world.setBlocks(b.blocks("Alpha", radius: POVWorld.viewRadius), for: "Alpha")
        // Save real rendered frames (several directions) so the look can be inspected from the CI artifacts.
        if let device = MTLCreateSystemDefaultDevice() {
            let r = SCNRenderer(device: device, options: nil)
            r.scene = world.scene
            let cam = world.camera(for: "Alpha")
            r.pointOfView = cam
            let out = URL(fileURLWithPath: "/tmp/zmf-pov")
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            for (i, yaw) in [0.0, 90.0, 180.0, 270.0].enumerated() {
                var p = pose
                p.yaw = yaw; p.pitch = 8
                world.apply(p)
                SCNTransaction.flush()
                Thread.sleep(forTimeInterval: 0.3)
                let size = CGSize(width: 1280, height: 720)
                let shot = r.snapshot(atTime: CACurrentMediaTime(), with: size, antialiasingMode: .none)
                let framed = UIGraphicsImageRenderer(size: size).image { ctx in
                    shot.draw(in: CGRect(origin: .zero, size: size))
                    POVHUD.draw(ctx.cgContext, size: size, state: POVHUDState(name: "Alpha", hp: 17, maxHP: 20, food: 18,
                                hotbar: ["oak_log*4", "wooden_sword*1", "stick*2", "oak_planks*6", "dirt*12"], held: "wooden_sword"))
                }
                try? framed.pngData()?.write(to: out.appendingPathComponent("frame\(i).png"))
                if i % 2 == 0 {
                    let small = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 360), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
                        .jpegData(withCompressionQuality: 0.55) { _ in framed.draw(in: CGRect(x: 0, y: 0, width: 640, height: 360)) }
                    print("ZMF-FRAME\(i):" + small.base64EncodedString())
                }
            }
            print("ZMF-POV: frames saved to /tmp/zmf-pov")
        }
        let url = dir.appendingPathComponent("take.mp4")
        guard let take = POVTake(name: "Alpha", world: world, url: url) else {
            print("ZMF-POV: no Metal device or writer in this simulator; video step not run")
            return
        }
        for _ in 0..<10 {
            if let p = try? JSONDecoder().decode(POVPose.self, from: Data(b.pose("Alpha").utf8)) { world.apply(p) }
            take.capture(hud: POVHUDState(name: "Alpha", hp: 17, maxHP: 22, food: 20, hotbar: ["oak_log*3", "wooden_sword*1", "stick*2"], held: "wooden_sword"))
            Thread.sleep(forTimeInterval: 0.1)
        }
        let frames = take.frames
        let done = expectation(description: "video closed")
        var ok = false
        take.finish { ok = $0; done.fulfill() }
        wait(for: [done], timeout: 20)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        print("ZMF-POV: frames=\(frames) ok=\(ok) bytes=\(size ?? 0) error=\(take.failed ?? "none")")
        XCTAssertGreaterThan(frames, 0)
        XCTAssertTrue(ok)
    }

    // MARK: v0.2.0 — textures, HUD, several SMPs, Isolated House

    func testTexturedMeshAndHUD() {
        for t in BlockTex.allCases { XCTAssertEqual(POVTextures.procedural(t).cgImage?.width, 16) }
        let world = POVWorld()
        // grass, water, a plant and a log: must build without crashing and attach a mesh.
        world.setBlocks("0,70,0,1;1,70,0,1;0,71,0,15;2,69,0,13;2,70,0,14;1,71,0,4;1,72,0,5;-1,70,0,18;", for: "T")
        XCTAssertFalse(world.scene.rootNode.childNodes.filter { $0.geometry != nil }.isEmpty)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 848, height: 480)).image { ctx in
            POVHUD.draw(ctx.cgContext, size: CGSize(width: 848, height: 480),
                        state: POVHUDState(name: "T", hp: 13, maxHP: 24, food: 17, hotbar: ["oak_log*5", "wooden_sword*1", "stick*2", "mystery*9"], held: "wooden_sword"))
        }
        XCTAssertEqual(img.size.width, 848)
    }

    @MainActor
    func testIsolatedHouseSeasonPlaysToAWinner() async {
        let house = HouseStore.shared
        house.useLanguageModel = false
        house.renderVoices = false
        house.newSeason(title: "Test season", guests: HouseSeason.defaultGuests)
        let id = house.seasons[0].id
        defer { house.delete(id) }
        var steps = 0
        while house.seasons.first(where: { $0.id == id })?.phase != .finished, steps < 200 {
            await house.advance(id)
            steps += 1
        }
        let s = house.seasons.first { $0.id == id }!
        XCTAssertEqual(s.phase, .finished)
        XCTAssertNotNil(s.winner)
        XCTAssertEqual(s.active.count, 2)                       // the two finalists are never evicted
        XCTAssertEqual(s.guests.filter { $0.evictedWeek != nil }.count, 10)
        XCTAssertTrue(s.active.contains { $0.name == s.winner })
        let script = HouseStore.screenplay(s, week: 1)
        XCTAssertTrue(script.contains("lapel microphone"))
        XCTAssertTrue(script.contains("Head of House"))
    }

    @MainActor
    func testSeveralSMPs() {
        let smp = SMPStore.shared
        let before = smp.smps.count
        let original = smp.currentID
        smp.createSMP(name: "Unit Test SMP", copyCreators: true)
        XCTAssertEqual(smp.smps.count, before + 1)
        let new = smp.smps.last!
        XCTAssertTrue(smp.select(new.id))
        XCTAssertEqual(smp.state.creators.count, 10)
        XCTAssertTrue(smp.state.creators.allSatisfy { $0.memory.isEmpty })
        smp.deleteSMP(new.id, deleteUnpublishedRecordings: true)
        XCTAssertEqual(smp.smps.count, before)
        XCTAssertEqual(smp.currentID, original)
    }
}
