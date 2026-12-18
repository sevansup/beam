import AppKit
import SwiftUI

/// Tiny observable flag (CLT toolchains ship without the SwiftUI @State macro plugin).
final class Flag: ObservableObject { @Published var on = false }

// MARK: - Palette

enum Beam {
    static let accent = Color(red: 0.36, green: 0.55, blue: 1.0)
    static let accent2 = Color(red: 0.62, green: 0.42, blue: 1.0)
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - Vibrancy

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

// MARK: - Mode illustration

/// Little drawing of the ultrawide on top and the MacBook below, lit up per mode.
struct ModeGlyph: View {
    let mode: DisplayMode
    var mainIsBuiltin: Bool = false
    var highlighted: Bool = false
    var scale: CGFloat = 1
    var externalCount: Int = 1

    private var extOn: Bool { mode != .macOnly }
    private var macOn: Bool { mode != .externalOnly }
    private var extMain: Bool {
        switch mode {
        case .externalOnly: return true
        case .extend: return !mainIsBuiltin
        default: return false
        }
    }
    private var macMain: Bool { macOn && !extMain }

    var body: some View {
        VStack(spacing: 5 * scale) {
            HStack(spacing: 4 * scale) {
                let n = max(1, min(externalCount, 3))
                ForEach(0..<n, id: \.self) { i in
                    screen(on: extOn, main: extMain && i == 0, w: (92 - CGFloat(n - 1) * 4) / CGFloat(n),
                           h: n == 1 ? 24 : 26, radius: n == 1 ? 4 : 3)
                }
            }
            VStack(spacing: 0) {
                screen(on: macOn, main: macMain, w: 38, h: 24, radius: 3)
                UnevenRoundedRectangle(bottomLeadingRadius: 2 * scale, bottomTrailingRadius: 2 * scale)
                    .fill(macOn ? Color.primary.opacity(0.55) : Color.primary.opacity(0.18))
                    .frame(width: 48 * scale, height: 3 * scale)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: highlighted)
    }

    @ViewBuilder
    private func screen(on: Bool, main: Bool, w: CGFloat, h: CGFloat, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius * scale, style: .continuous)
        ZStack(alignment: .top) {
            if on {
                shape.fill(Beam.gradient.opacity(highlighted ? 1 : 0.85))
                if main {
                    // menu bar strip = "main display"
                    Rectangle().fill(.white.opacity(0.55)).frame(height: 2.5 * scale)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius * scale, topTrailingRadius: radius * scale))
                }
                if mode == .mirror {
                    Image(systemName: "sparkle")
                        .font(.system(size: 9 * scale, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxHeight: .infinity)
                }
            } else {
                shape.strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.2 * scale, dash: [3 * scale, 2.5 * scale]))
            }
        }
        .frame(width: w * scale, height: h * scale)
        .shadow(color: on ? Beam.accent.opacity(highlighted ? 0.55 : 0.25) : .clear, radius: on ? 6 * scale : 0)
    }
}

// MARK: - Mode card

struct ModeCard: View {
    @ObservedObject var state: AppState
    let mode: DisplayMode
    var selected: Bool
    var number: Int?
    var compact = false
    var action: () -> Void

    @StateObject private var hover = Flag()
    private var hovering: Bool { hover.on }

    private var current: Bool { state.isCurrent(mode) }
    private var working: Bool { state.busy == mode }

    var body: some View {
        Button(action: action) {
            VStack(spacing: compact ? 8 : 12) {
                ZStack {
                    ModeGlyph(mode: mode,
                              mainIsBuiltin: mode == .extend ? state.extendMain == .builtin : false,
                              highlighted: selected || hovering,
                              scale: compact ? 0.95 : 1.15,
                              externalCount: state.externals.count)
                        .opacity(working ? 0.35 : 1)
                    if working { ProgressView().controlSize(.small) }
                }
                .frame(height: compact ? 58 : 72)

                VStack(spacing: 2) {
                    Text(state.title(mode))
                        .font(.system(size: compact ? 12.5 : 14, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(state.subtitle(mode))
                        .font(.system(size: compact ? 10.5 : 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, compact ? 12 : 16)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .background(background)
            .overlay(alignment: .topTrailing) { badge }
            .overlay(alignment: .topLeading) {
                if let number, !compact {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(9)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .onHover { hover.on = $0 }
        .disabled(state.busy != nil || (mode == .externalOnly && !DisplayEngine.shared.canDisconnect))
    }

    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            shape.fill(Color.primary.opacity(selected ? 0.10 : hovering ? 0.07 : 0.035))
            if selected {
                shape.strokeBorder(Beam.gradient, lineWidth: 2)
            } else {
                shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }
        }
    }

    @ViewBuilder private var badge: some View {
        if current {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Beam.accent)
                .font(.system(size: compact ? 14 : 16))
                .padding(compact ? 7 : 9)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Keycaps

struct KeyCaps: View {
    let parts: [String]
    var small = false
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                Text(p)
                    .font(.system(size: small ? 10.5 : 11.5, weight: .medium, design: .rounded))
                    .padding(.horizontal, small ? 5 : 6)
                    .padding(.vertical, small ? 1.5 : 2.5)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.09)))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            }
        }
    }
}
