// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Cinematic black, midnight-blue panels, metallic gold accents (spec §26).

import SwiftUI
import ZMFCore

enum Theme {
    static let black = Color(red: 0.02, green: 0.027, blue: 0.06)
    static let midnight = Color(red: 0.05, green: 0.08, blue: 0.19)
    static let panel = Color(red: 0.07, green: 0.11, blue: 0.24)
    static let gold = Color(red: 0.83, green: 0.69, blue: 0.22)
    static let goldLight = Color(red: 0.95, green: 0.84, blue: 0.5)
    static let goldGradient = LinearGradient(colors: [Color(red: 0.98, green: 0.88, blue: 0.55), gold, Color(red: 0.6, green: 0.45, blue: 0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let background = LinearGradient(colors: [black, midnight.opacity(0.9), black], startPoint: .top, endPoint: .bottom)
    static func title(_ size: CGFloat = 28) -> Font { .custom("Georgia-Bold", size: size, relativeTo: .title) }
}

struct PanelModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.gold.opacity(0.35), lineWidth: 0.8))
    }
}

extension View {
    func panel() -> some View { modifier(PanelModifier()) }
    func studioBackground() -> some View { background(Theme.background.ignoresSafeArea()) }
}

struct GoldButtonStyle: ButtonStyle {
    var prominent = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.vertical, 12).padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(prominent ? AnyShapeStyle(Theme.goldGradient) : AnyShapeStyle(Theme.panel)))
            .foregroundStyle(prominent ? Theme.black : Theme.goldLight)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.6), lineWidth: prominent ? 0 : 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

struct StatusBadge: View {
    let status: ImplementationStatus
    var color: Color {
        switch status {
        case .deviceVerified: .green
        case .needsDeviceVerification: .blue
        case .experimental: .orange
        case .unsupported: .red
        case .notImplemented: .gray
        }
    }
    var body: some View {
        Text(status.rawValue).font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.25))).foregroundStyle(color)
            .accessibilityLabel("Status: \(status.rawValue)")
    }
}

struct MethodLabel: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "info.circle").font(.caption2).foregroundStyle(Theme.goldLight.opacity(0.85))
            .padding(6).background(Capsule().fill(Theme.black.opacity(0.6)))
    }
}

struct SectionHeader: View {
    let title: String; var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.title(20)).foregroundStyle(Theme.goldLight)
            if let s = subtitle { Text(s).font(.caption).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Offline indicator based on actual app behaviour: shows "Offline" unless an approved
/// model download is in progress (the only network use in the app).
struct OfflineIndicator: View {
    @EnvironmentObject var gate: NetworkGate
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: gate.isOffline ? "airplane" : "arrow.down.circle.fill")
            Text(gate.isOffline ? "Offline runtime" : "Downloading model (\(gate.activeTransfers))")
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(gate.isOffline ? Color.green.opacity(0.2) : Color.orange.opacity(0.25)))
        .foregroundStyle(gate.isOffline ? .green : .orange)
        .accessibilityLabel(gate.isOffline ? "Offline runtime. No network activity." : "Model download in progress")
    }
}
