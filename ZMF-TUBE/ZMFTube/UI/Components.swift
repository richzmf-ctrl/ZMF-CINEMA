import SwiftUI
import UIKit
import AVKit

enum ZMF {
    static let red = Color(hex: "E11D2E")
    static let black = Color(hex: "08080A")
    static let card = Color(hex: "16161A")
    static let card2 = Color(hex: "202026")
    static let muted = Color.white.opacity(0.6)
}

struct FileImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var body: some View {
        if let url, let img = UIImage(contentsOfFile: url.path) {
            Image(uiImage: img).resizable().aspectRatio(contentMode: contentMode)
        } else {
            ZStack {
                LinearGradient(colors: [ZMF.card2, ZMF.card], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "film").foregroundStyle(ZMF.muted)
            }
        }
    }
}

struct InitialsAvatar: View {
    let name: String
    let hex: String
    var size: CGFloat = 40
    var imageURL: URL? = nil
    var body: some View {
        ZStack {
            if let imageURL, let img = UIImage(contentsOfFile: imageURL.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Circle().fill(Color(hex: hex).gradient)
                Text(initials).font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel(Text(name))
    }
    var initials: String {
        let parts = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = parts.prefix(2).compactMap { $0.first }.map { String($0) }
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }
}

struct StatusBadge: View {
    let status: ImplementationStatus
    var body: some View {
        Text(status.rawValue)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.2), in: Capsule())
            .foregroundStyle(color)
    }
    var color: Color {
        switch status {
        case .testedOnDevice: return .green
        case .implementedNotDeviceTested: return .mint
        case .experimental: return .yellow
        case .incomplete: return .orange
        case .hardwareIncompatible, .restrictedByIOS: return .red
        case .missingModel: return .gray
        }
    }
}

struct Pill: View {
    let text: String
    var color: Color = ZMF.red
    var body: some View {
        Text(text).font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.85), in: Capsule())
            .foregroundStyle(.white)
    }
}

struct SectionTitle: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.bold())
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(ZMF.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
    }
}

struct VideoCard: View {
    @EnvironmentObject var store: AppStore
    let video: VideoItem
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                FileImage(url: AppPaths.thumb(video.thumbnailFileName))
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                if video.duration > 0 {
                    Text(video.duration.timecode).font(.caption2.monospacedDigit().bold())
                        .padding(4).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).padding(6)
                }
                if let p = progressFraction {
                    GeometryReader { g in
                        Rectangle().fill(ZMF.red).frame(width: g.size.width * p, height: 3)
                    }.frame(height: 3).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                if !compact, let ch = store.channel(video.channelID) {
                    InitialsAvatar(name: ch.name, hex: ch.colorHex, size: 34)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title).font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold)).lineLimit(2)
                    Text(metaLine).font(.caption).foregroundStyle(ZMF.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }
    var progressFraction: Double? {
        guard video.duration > 0, let r = store.db.history.first(where: { $0.videoID == video.id }), r.position > 1 else { return nil }
        return min(1, r.position / video.duration)
    }
    var metaLine: String {
        var parts: [String] = []
        if let ch = store.channel(video.channelID) { parts.append(ch.name) }
        parts.append(video.origin.rawValue)
        if video.localPlays > 0 { parts.append("\(video.localPlays) local plays") }
        parts.append(video.createdAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }
}

struct UnavailableNote: View {
    let title: String
    let detail: String
    var status: ImplementationStatus = .missingModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange); Text(title).font(.subheadline.bold()) }
            StatusBadge(status: status)
            Text(detail).font(.caption).foregroundStyle(ZMF.muted)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZMF.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Face ID gate for sensitive areas (family tree, actor vault, voice lab, private productions).
struct Protected<Content: View>: View {
    @EnvironmentObject var store: AppStore
    let reason: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        if !store.db.settings.faceIDLock || store.unlocked {
            content()
        } else {
            VStack(spacing: 16) {
                Image(systemName: "faceid").font(.system(size: 54)).foregroundStyle(ZMF.red)
                Text("Protected").font(.title2.bold())
                Text(reason).font(.footnote).foregroundStyle(ZMF.muted).multilineTextAlignment(.center)
                Button("Unlock") { Task { store.unlocked = await Security.authenticate(reason: reason) } }
                    .buttonStyle(.borderedProminent).tint(ZMF.red)
            }.padding()
        }
    }
}

/// Camera recorder (UIImagePickerController) for filming original footage.
struct CameraRecorder: UIViewControllerRepresentable {
    var onFinish: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.mediaTypes = ["public.movie"]
        p.videoQuality = .typeHigh
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (URL?) -> Void
        init(onFinish: @escaping (URL?) -> Void) { self.onFinish = onFinish }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let url = info[.mediaURL] as? URL
            var copy: URL? = nil
            if let url {
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + (url.pathExtension.isEmpty ? "mov" : url.pathExtension))
                if (try? FileManager.default.copyItem(at: url, to: dest)) != nil { copy = dest }
            }
            picker.dismiss(animated: true)
            onFinish(copy)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            onFinish(nil)
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct LabeledField: View {
    let label: String
    @Binding var text: String
    var axis: Axis = .horizontal
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(ZMF.muted)
            TextField(label, text: $text, axis: axis).lineLimit(axis == .vertical ? 2...8 : 1...1)
        }
    }
}

/// Wraps a JARVIS request with honest availability handling.
struct JarvisButton: View {
    let title: String
    let action: () async throws -> Void
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                busy = true; error = nil
                Task {
                    do { try await action() } catch { self.error = error.localizedDescription }
                    busy = false
                }
            } label: {
                HStack { if busy { ProgressView() } else { Image(systemName: "sparkles") }; Text(title) }
            }
            .disabled(busy || !Jarvis.isAvailable)
            if !Jarvis.isAvailable { Text("JARVIS: \(Jarvis.availabilityDescription)").font(.caption2).foregroundStyle(.orange) }
            if let error { Text(error).font(.caption2).foregroundStyle(.red) }
        }
    }
}
