import Foundation
import AVFoundation
import UIKit
import UniformTypeIdentifiers
import CoreTransferable

/// Transferable wrapper so PhotosPicker can hand us a movie file.
struct MovieFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return MovieFile(url: dest)
        }
    }
}

struct MediaInfo {
    var duration: Double
    var width: Double
    var height: Double
    var hasVideo: Bool
    var hasAudio: Bool
    var playable: Bool
}

enum MediaImporter {
    static var videoTypes: [UTType] {
        var t: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .avi]
        for ext in ["mkv", "webm", "m4v"] { if let u = UTType(filenameExtension: ext) { t.append(u) } }
        return t
    }
    static var audioTypes: [UTType] {
        var t: [UTType] = [.audio, .wav, .mp3, .mpeg4Audio]
        if let aac = UTType(filenameExtension: "aac") { t.append(aac) }
        return t
    }

    /// Copies a file (security-scoped if needed) into a destination folder with a fresh name. Original is untouched.
    static func copyIn(_ src: URL, to folder: URL, move: Bool = false) throws -> String {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let ext = src.pathExtension.isEmpty ? "dat" : src.pathExtension.lowercased()
        let name = UUID().uuidString + "." + ext
        let dest = folder.appendingPathComponent(name)
        if move { try FileManager.default.moveItem(at: src, to: dest) } else { try FileManager.default.copyItem(at: src, to: dest) }
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dest.path)
        return name
    }

    static func inspect(_ url: URL) async -> MediaInfo {
        let asset = AVURLAsset(url: url)
        var info = MediaInfo(duration: 0, width: 0, height: 0, hasVideo: false, hasAudio: false, playable: false)
        do {
            let (duration, playable) = try await asset.load(.duration, .isPlayable)
            info.duration = duration.seconds.isFinite ? duration.seconds : 0
            info.playable = playable
            let vt = try await asset.loadTracks(withMediaType: .video)
            let at = try await asset.loadTracks(withMediaType: .audio)
            info.hasAudio = !at.isEmpty
            if let track = vt.first {
                info.hasVideo = true
                let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                let r = CGRect(origin: .zero, size: size).applying(transform)
                info.width = abs(r.width); info.height = abs(r.height)
            }
        } catch {
            info.playable = false
        }
        return info
    }

    static func makeThumbnail(for url: URL, at seconds: Double? = nil, maxSize: CGSize = CGSize(width: 640, height: 640)) async -> String? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = maxSize
        let dur = (try? await asset.load(.duration).seconds) ?? 0
        let t = seconds ?? min(1.0, max(0, dur / 2))
        do {
            let result = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600))
            return saveJPEG(UIImage(cgImage: result.image), folder: AppPaths.thumbs)
        } catch {
            return nil
        }
    }

    static func saveJPEG(_ image: UIImage, folder: URL, quality: CGFloat = 0.85) -> String? {
        guard let data = image.jpegData(compressionQuality: quality) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch { return nil }
    }

    /// Full import of a video into the ZMF TUBE library. The original file is copied, never modified.
    @MainActor
    static func importVideo(from url: URL, title: String? = nil, origin: VideoOrigin, provenance: Provenance,
                            channelID: UUID? = nil, visibility: Visibility = .privateVideo, move: Bool = false) async throws -> VideoItem {
        let name = try copyIn(url, to: AppPaths.media, move: move)
        let dest = AppPaths.media.appendingPathComponent(name)
        let info = await inspect(dest)
        var thumb: String? = nil
        if info.hasVideo { thumb = await makeThumbnail(for: dest) }
        var v = VideoItem(title: title ?? url.deletingPathExtension().lastPathComponent)
        v.fileName = name
        v.thumbnailFileName = thumb
        v.duration = info.duration
        v.width = info.width
        v.height = info.height
        v.origin = origin
        v.provenance = provenance
        v.channelID = channelID ?? AppStore.shared.ownerChannel?.id
        v.visibility = visibility
        v.playbackSupported = info.playable && info.hasVideo
        v.isShort = info.height > info.width && info.duration > 0 && info.duration <= 60
        AppStore.shared.db.videos.insert(v, at: 0)
        return v
    }
}
