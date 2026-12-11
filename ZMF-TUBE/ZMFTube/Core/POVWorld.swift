import Foundation
import SceneKit
import UIKit
import AVFoundation
import Metal

// The Virtual POV Engine. It draws what an AI player sees from the real game state the ZMF Engine reports:
// real block positions, real player positions and look directions. Blocks are flat-coloured cubes — the app
// ships no Minecraft textures. Nothing here invents gameplay; it only draws what the server says happened.

struct POVOther: Codable {
    var name: String
    var x: Double, y: Double, z: Double
    var yaw: Double
    var hp: Double
    var max: Double
    var held: String
}

struct POVPose: Codable {
    var name: String
    var x: Double, y: Double, z: Double
    var yaw: Double, pitch: Double
    var hp: Double
    var max: Double
    var held: String
    var dead: Bool
    var others: [POVOther]
    var food: Int?
    var hotbar: [String]?
}

final class POVWorld {
    static let viewRadius = 48
    static let eyeHeight = 1.62

    let scene = SCNScene()
    private let lock = NSLock()
    private var regions: [String: SCNNode] = [:]
    private var cameras: [String: SCNNode] = [:]
    private var avatars: [String: SCNNode] = [:]
    private var avatarSeen: [String: CFTimeInterval] = [:]
    private var avatarBit: [String: Int] = [:]
    private let materials: [SCNMaterial]      // indexed by BlockTex.rawValue

    init() {
        // Sky: deep blue overhead fading to a pale horizon, with distance haze in the horizon colour.
        let horizon = UIColor(red: 0.72, green: 0.83, blue: 0.98, alpha: 1)
        let size = CGSize(width: 4, height: 256)
        let sky = UIGraphicsImageRenderer(size: size).image { ctx in
            let colors = [UIColor(red: 0.42, green: 0.62, blue: 0.98, alpha: 1).cgColor,
                          UIColor(red: 0.50, green: 0.68, blue: 0.99, alpha: 1).cgColor, horizon.cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.35, 0.62]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [.drawsAfterEndLocation])
            }
        }
        scene.background.contents = sky
        scene.fogColor = horizon
        scene.fogStartDistance = CGFloat(POVWorld.viewRadius) * 0.55
        scene.fogEndDistance = CGFloat(POVWorld.viewRadius) * 0.98
        scene.fogDensityExponent = 1.5

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 620
        scene.rootNode.addChildNode(ambient)
        // Angled so tops are brightest and the four sides get three different shades, like block lighting.
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 520
        sun.eulerAngles = SCNVector3(-1.05, 0.5, 0)
        scene.rootNode.addChildNode(sun)

        materials = BlockTex.allCases.map { t in
            let m = SCNMaterial()
            m.lightingModel = .lambert
            m.diffuse.magnificationFilter = .nearest
            m.diffuse.minificationFilter = .linear
            m.diffuse.mipFilter = .linear
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.isDoubleSided = true
            if t.isCutout {
                m.shaderModifiers = [.fragment: "if (_output.color.a < 0.5) { discard_fragment(); }"]
            }
            if t == .water {
                m.blendMode = .alpha
                m.writesToDepthBuffer = false
                m.transparency = 0.85
            }
            return m
        }
        reloadTextures()
    }

    /// Loads the user's resource-pack textures where present, the built-in ones otherwise.
    func reloadTextures() {
        POVHUD.clearCache()
        SCNTransaction.begin()
        for t in BlockTex.allCases { materials[t.rawValue].diffuse.contents = POVTextures.image(t) }
        SCNTransaction.commit()
    }

    // MARK: Cameras

    /// The first-person camera of one player. Created on first use.
    func camera(for name: String) -> SCNNode {
        lock.lock(); defer { lock.unlock() }
        if let c = cameras[name] { return c }
        let node = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 70
        cam.zNear = 0.05
        cam.zFar = 220
        cam.categoryBitMask = ~bit(for: name)   // a player does not see their own body
        node.camera = cam
        node.position = SCNVector3(0, 80, 0)
        scene.rootNode.addChildNode(node)
        cameras[name] = node
        return node
    }

    // Call with the lock held.
    private func bit(for name: String) -> Int {
        if let b = avatarBit[name] { return b }
        let b = 1 << (1 + (avatarBit.count % 30))
        avatarBit[name] = b
        return b
    }

    // MARK: Poses

    /// Moves the player's camera and every avatar this pose reports.
    func apply(_ pose: POVPose) {
        let cam = camera(for: pose.name)
        let now = CACurrentMediaTime()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.12
        cam.position = SCNVector3(Float(pose.x), Float(pose.y + POVWorld.eyeHeight), Float(pose.z))
        cam.eulerAngles = SCNVector3(Float(-pose.pitch * .pi / 180), Float(.pi - pose.yaw * .pi / 180), 0)
        if !pose.dead {
            place(avatar: pose.name, x: pose.x, y: pose.y, z: pose.z, yaw: pose.yaw, held: pose.held, now: now)
        }
        for o in pose.others {
            place(avatar: o.name, x: o.x, y: o.y, z: o.z, yaw: o.yaw, held: o.held, now: now)
        }
        SCNTransaction.commit()
        prune(now: now)
    }

    private func place(avatar name: String, x: Double, y: Double, z: Double, yaw: Double, held: String, now: CFTimeInterval) {
        lock.lock()
        var node = avatars[name]
        if node == nil {
            let n = POVWorld.makeAvatar(name: name, mask: bit(for: name))
            scene.rootNode.addChildNode(n)
            avatars[name] = n
            node = n
        }
        avatarSeen[name] = now
        lock.unlock()
        guard let node else { return }
        node.position = SCNVector3(Float(x), Float(y), Float(z))
        node.eulerAngles = SCNVector3(0, Float(.pi - yaw * .pi / 180), 0)
        node.childNode(withName: "sword", recursively: false)?.isHidden = !held.contains("sword")
    }

    private func prune(now: CFTimeInterval) {
        lock.lock()
        let gone = avatarSeen.filter { now - $0.value > 2.5 }.map { $0.key }
        var nodes: [SCNNode] = []
        for n in gone {
            if let node = avatars.removeValue(forKey: n) { nodes.append(node) }
            avatarSeen[n] = nil
        }
        lock.unlock()
        for n in nodes { n.removeFromParentNode() }
    }

    private static func makeAvatar(name: String, mask: Int) -> SCNNode {
        var h: UInt64 = 1469598103934665603
        for b in name.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let hue = CGFloat(h % 360) / 360
        let shirt = UIColor(hue: hue, saturation: 0.7, brightness: 0.85, alpha: 1)
        let trousers = UIColor(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.5, brightness: 0.45, alpha: 1)
        let skin = UIColor(red: 0.86, green: 0.68, blue: 0.54, alpha: 1)

        func box(_ w: CGFloat, _ hgt: CGFloat, _ l: CGFloat, _ color: UIColor, y: Float) -> SCNNode {
            let g = SCNBox(width: w, height: hgt, length: l, chamferRadius: 0)
            let m = SCNMaterial(); m.lightingModel = .lambert; m.diffuse.contents = color
            g.materials = [m]
            let n = SCNNode(geometry: g)
            n.position = SCNVector3(0, y, 0)
            n.categoryBitMask = mask
            return n
        }
        let root = SCNNode()
        root.categoryBitMask = mask
        root.addChildNode(box(0.5, 0.75, 0.25, trousers, y: 0.375))
        root.addChildNode(box(0.6, 0.75, 0.3, shirt, y: 1.125))
        root.addChildNode(box(0.5, 0.5, 0.5, skin, y: 1.75))

        let sword = box(0.06, 0.9, 0.06, UIColor(white: 0.78, alpha: 1), y: 1.2)
        sword.name = "sword"
        sword.position = SCNVector3(0.42, 1.2, -0.3)
        sword.eulerAngles = SCNVector3(-0.9, 0, 0)
        sword.isHidden = true
        root.addChildNode(sword)

        // Name tag that always faces the camera.
        let size = CGSize(width: 512, height: 96)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(white: 0, alpha: 0.45).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 18).fill()
            let style = NSMutableParagraphStyle(); style.alignment = .center
            (name as NSString).draw(in: CGRect(x: 0, y: 14, width: size.width, height: 70), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 56), .foregroundColor: UIColor.white, .paragraphStyle: style])
        }
        let plane = SCNPlane(width: 1.5, height: 0.28)
        let pm = SCNMaterial(); pm.lightingModel = .constant; pm.diffuse.contents = img; pm.isDoubleSided = true
        plane.materials = [pm]
        let tag = SCNNode(geometry: plane)
        tag.position = SCNVector3(0, 2.35, 0)
        tag.constraints = [SCNBillboardConstraint()]
        tag.categoryBitMask = mask
        root.addChildNode(tag)
        return root
    }

    // MARK: Blocks

    private static func transparent(_ c: UInt8) -> Bool { c == 5 || c == 14 || c == 15 || c == 16 }

    /// Texture for one face of a block class. dy is +1 for the top face, -1 for the bottom, 0 for sides.
    private static func texture(_ c: UInt8, dy: Int32) -> BlockTex {
        switch c {
        case 1: return dy > 0 ? .grassTop : (dy < 0 ? .dirt : .grassSide)
        case 2: return .dirt
        case 3: return .stone
        case 4: return dy != 0 ? .logTop : .logSide
        case 5: return .leaves
        case 6: return .planks
        case 7: return .cobble
        case 8: return .coalOre
        case 9: return .ironOre
        case 10: return .diamondOre
        case 11: return .bedrock
        case 13: return .sand
        case 14: return .water
        case 17: return .gravel
        case 18: return dy > 0 ? .craftTop : .planks
        default: return .other
        }
    }

    /// Rebuilds the terrain mesh around one watched player from the engine's "x,y,z,class;" list.
    func setBlocks(_ text: String, for name: String) {
        guard !text.isEmpty else { return }
        var xs: [Int32] = [], ys: [Int32] = [], zs: [Int32] = [], cls: [UInt8] = []
        xs.reserveCapacity(20000); ys.reserveCapacity(20000); zs.reserveCapacity(20000); cls.reserveCapacity(20000)
        var cur = 0, neg = false, field = 0
        var v: [Int] = [0, 0, 0, 0]
        for b in text.utf8 {
            switch b {
            case 45: neg = true
            case 48...57: cur = cur * 10 + Int(b - 48)
            case 44:
                if field < 4 { v[field] = neg ? -cur : cur }
                field += 1; cur = 0; neg = false
            case 59:
                if field == 3 {
                    v[3] = cur
                    xs.append(Int32(v[0])); ys.append(Int32(v[1])); zs.append(Int32(v[2]))
                    cls.append(UInt8(Swift.max(1, Swift.min(18, v[3]))))
                }
                field = 0; cur = 0; neg = false
            default: break
            }
        }
        guard !xs.isEmpty else { return }

        func key(_ x: Int32, _ y: Int32, _ z: Int32) -> Int64 {
            (Int64(x) & 0xFFFFF) << 40 | (Int64(y) & 0xFFFFF) << 20 | (Int64(z) & 0xFFFFF)
        }
        var kind = [Int64: UInt8](minimumCapacity: xs.count)
        for i in 0..<xs.count { kind[key(xs[i], ys[i], zs[i])] = cls[i] }

        // (neighbour offset = normal, four corners)
        let faces: [(Int32, Int32, Int32, [(Float, Float, Float)])] = [
            (0, 1, 0, [(0, 1, 0), (0, 1, 1), (1, 1, 1), (1, 1, 0)]),
            (0, -1, 0, [(0, 0, 0), (1, 0, 0), (1, 0, 1), (0, 0, 1)]),
            (1, 0, 0, [(1, 0, 0), (1, 1, 0), (1, 1, 1), (1, 0, 1)]),
            (-1, 0, 0, [(0, 0, 0), (0, 0, 1), (0, 1, 1), (0, 1, 0)]),
            (0, 0, 1, [(0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)]),
            (0, 0, -1, [(0, 0, 0), (0, 1, 0), (1, 1, 0), (1, 0, 0)])
        ]
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = []
        var indices = [[UInt32]](repeating: [], count: BlockTex.allCases.count)
        verts.reserveCapacity(xs.count * 10); norms.reserveCapacity(xs.count * 10); uvs.reserveCapacity(xs.count * 10)

        func quad(_ corners: [(Float, Float, Float)], _ uv: [(CGFloat, CGFloat)], normal: (Float, Float, Float), tex: BlockTex,
                  at x: Int32, _ y: Int32, _ z: Int32) {
            let base = UInt32(verts.count)
            for k in 0..<4 {
                verts.append(SCNVector3(Float(x) + corners[k].0, Float(y) + corners[k].1, Float(z) + corners[k].2))
                norms.append(SCNVector3(normal.0, normal.1, normal.2))
                uvs.append(CGPoint(x: uv[k].0, y: uv[k].1))
            }
            indices[tex.rawValue].append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
        }

        for i in 0..<xs.count {
            let x = xs[i], y = ys[i], z = zs[i], c = cls[i]
            if c == 15 || c == 16 {
                // Plants: two crossed quads, lit from above.
                let tex: BlockTex = c == 15 ? .shortGrass : .dandelion
                let uv: [(CGFloat, CGFloat)] = [(0, 1), (1, 1), (1, 0), (0, 0)]
                quad([(0.1, 0, 0.1), (0.9, 0, 0.9), (0.9, 1, 0.9), (0.1, 1, 0.1)], uv, normal: (0, 1, 0), tex: tex, at: x, y, z)
                quad([(0.9, 0, 0.1), (0.1, 0, 0.9), (0.1, 1, 0.9), (0.9, 1, 0.1)], uv, normal: (0, 1, 0), tex: tex, at: x, y, z)
                continue
            }
            if c == 14 {
                // Water: only the surface, slightly below the block top.
                if kind[key(x, y + 1, z)] != 14 {
                    quad([(0, 0.88, 0), (0, 0.88, 1), (1, 0.88, 1), (1, 0.88, 0)], [(0, 0), (0, 1), (1, 1), (1, 0)],
                         normal: (0, 1, 0), tex: .water, at: x, y, z)
                }
                continue
            }
            for f in faces {
                if let n = kind[key(x + f.0, y + f.1, z + f.2)] {
                    // Hidden by a solid neighbour; leaves also hide the faces between two leaf blocks.
                    if !POVWorld.transparent(n) || (c == 5 && n == 5) { continue }
                }
                var uv: [(CGFloat, CGFloat)] = []
                for corner in f.3 {
                    if f.1 != 0 { uv.append((CGFloat(corner.0), CGFloat(corner.2))) }
                    else if f.0 != 0 { uv.append((CGFloat(corner.2), CGFloat(1 - corner.1))) }
                    else { uv.append((CGFloat(corner.0), CGFloat(1 - corner.1))) }
                }
                quad(f.3, uv, normal: (Float(f.0), Float(f.1), Float(f.2)), tex: POVWorld.texture(c, dy: f.1), at: x, y, z)
            }
        }
        guard !verts.isEmpty else { return }
        var elements: [SCNGeometryElement] = [], mats: [SCNMaterial] = []
        // Water last so it blends over the terrain already drawn.
        let order = BlockTex.allCases.filter { $0 != .water } + [.water]
        for t in order where !indices[t.rawValue].isEmpty {
            elements.append(SCNGeometryElement(indices: indices[t.rawValue], primitiveType: .triangles))
            mats.append(materials[t.rawValue])
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                        SCNGeometrySource(textureCoordinates: uvs)], elements: elements)
        geo.materials = mats

        lock.lock()
        var node = regions[name]
        let isNew = node == nil
        if node == nil { node = SCNNode(); regions[name] = node }
        lock.unlock()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0
        node?.geometry = geo
        if isNew, let node { scene.rootNode.addChildNode(node) }
        SCNTransaction.commit()
    }

    /// Drops the terrain of players nobody is watching or recording any more.
    func keepRegions(for names: Set<String>) {
        lock.lock()
        let drop = regions.keys.filter { !names.contains($0) }
        var nodes: [SCNNode] = []
        for n in drop { if let node = regions.removeValue(forKey: n) { nodes.append(node) } }
        lock.unlock()
        for n in nodes { n.removeFromParentNode() }
    }

    func reset() {
        keepRegions(for: [])
        prune(now: CACurrentMediaTime() + 1000)
    }
}

// MARK: - Recording POV video

/// One POV recording being written to an .mp4 file: frames are drawn offscreen from that player's camera.
final class POVTake {
    static let size = CGSize(width: 848, height: 480)
    let name: String
    let url: URL
    let started = Date()
    private let renderer: SCNRenderer
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let t0 = CACurrentMediaTime()
    private var lastSeconds = -1.0
    private(set) var frames = 0
    private(set) var failed: String?

    init?(name: String, world: POVWorld, url: URL) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        self.name = name
        self.url = url
        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = world.scene
        renderer.pointOfView = world.camera(for: name)
        writer = w
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(POVTake.size.width),
            AVVideoHeightKey: Int(POVTake.size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000]
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(POVTake.size.width),
            kCVPixelBufferHeightKey as String: Int(POVTake.size.height)
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
    }

    var seconds: Double { Swift.max(0, lastSeconds) }

    /// Draws one frame from the player's camera, burns in the HUD line and appends it at the real elapsed time.
    func capture(hud: POVHUDState) {
        guard failed == nil, input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
        let now = CACurrentMediaTime()
        let elapsed = now - t0
        guard elapsed > lastSeconds + 0.02 else { return }
        let image = renderer.snapshot(atTime: now, with: POVTake.size, antialiasingMode: .none)
        guard let cg = image.cgImage else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let buffer = pb else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            POVHUD.draw(ctx, size: CGSize(width: w, height: h), state: hud)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        if adaptor.append(buffer, withPresentationTime: CMTime(seconds: elapsed, preferredTimescale: 600)) {
            frames += 1
            lastSeconds = elapsed
        } else {
            failed = writer.error?.localizedDescription ?? "The video writer stopped."
        }
    }

    /// Closes the file. Returns false (and deletes it) when no frame was written.
    func finish(_ done: @escaping (Bool) -> Void) {
        guard frames > 0, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            done(false)
            return
        }
        input.markAsFinished()
        let w = writer
        w.finishWriting { done(w.status == .completed) }
    }
}

struct POVTakeResult {
    var name: String
    var url: URL
    var frames: Int
    var seconds: Double
    var ok: Bool
    var error: String?
}

/// Captures every active POV recording on one background queue and measures the frame rate actually reached.
final class POVFilmer {
    static let targetFPS = 12.0
    private let world: POVWorld
    private let queue = DispatchQueue(label: "zmf.pov.film", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var takes: [String: POVTake] = [:]     // only touched on `queue`
    private let lock = NSLock()
    private var huds: [String: POVHUDState] = [:]
    private var tick = 0

    init(world: POVWorld) { self.world = world }

    func setHUD(_ state: POVHUDState, for name: String) { lock.lock(); huds[name] = state; lock.unlock() }

    func start(name: String, url: URL, _ done: @escaping (Bool) -> Void) {
        queue.async {
            if self.takes[name] != nil { done(true); return }
            guard let take = POVTake(name: name, world: self.world, url: url) else { done(false); return }
            self.takes[name] = take
            if self.timer == nil {
                let t = DispatchSource.makeTimerSource(queue: self.queue)
                t.schedule(deadline: .now() + 0.1, repeating: 1.0 / POVFilmer.targetFPS, leeway: .milliseconds(5))
                t.setEventHandler { [weak self] in self?.captureAll() }
                t.resume()
                self.timer = t
            }
            done(true)
        }
    }

    private func captureAll() {
        tick += 1
        // Thermal protection: halve the frame rate when hot, stop drawing when critical.
        switch ProcessInfo.processInfo.thermalState {
        case .critical: return
        case .serious: if tick % 2 == 0 { return }
        default: break
        }
        lock.lock(); let h = huds; lock.unlock()
        for (name, take) in takes { take.capture(hud: h[name] ?? POVHUDState(name: name)) }
    }

    func stop(name: String, _ done: @escaping (POVTakeResult?) -> Void) {
        queue.async {
            guard let take = self.takes.removeValue(forKey: name) else { done(nil); return }
            if self.takes.isEmpty { self.timer?.cancel(); self.timer = nil }
            let frames = take.frames, seconds = take.seconds, err = take.failed
            take.finish { ok in
                done(POVTakeResult(name: name, url: take.url, frames: frames, seconds: seconds, ok: ok, error: err))
            }
        }
    }

    /// Live numbers for the control room: frames written and measured frames per second.
    func stats(_ done: @escaping ([String: (frames: Int, fps: Double)]) -> Void) {
        queue.async {
            var out: [String: (frames: Int, fps: Double)] = [:]
            for (n, t) in self.takes { out[n] = (t.frames, t.seconds > 0.5 ? Double(t.frames) / t.seconds : 0) }
            done(out)
        }
    }
}
