import AppKit
import SwiftUI

struct MenuView: View {
    @ObservedObject var state: AppState
    @ObservedObject var updater = Updater.shared
    var openSettings: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 12)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(DisplayMode.allCases) { m in
                    ModeCard(state: state, mode: m, selected: state.isCurrent(m), compact: true) {
                        state.apply(m)
                    }
                }
            }
            .padding(.horizontal, 12)

            if let t = state.toast {
                Label(t, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .transition(.opacity)
            }

            HStack {
                Text("Shortcut").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                KeyCaps(parts: state.shortcut.parts(pcNames: state.pcKeyNames))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if case .available(let r) = updater.status {
                Button { WindowManager.shared.showUpdate(r) } label: {
                    HStack {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Beam.accent)
                        Text("Beam \(r.version) is available").font(.system(size: 12, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Beam.accent.opacity(0.1)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }

            Divider().opacity(0.5)
            HStack(spacing: 2) {
                footerButton("gearshape", "Settings…", openSettings)
                Spacer()
                footerButton("power", "Quit") { NSApp.terminate(nil) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .frame(width: 344)
        .animation(.easeInOut(duration: 0.2), value: state.toast)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("Beam").font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(statusLine).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Circle()
                .fill(state.snapshot.hasExternal ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
        }
    }

    private var statusLine: String {
        guard state.snapshot.hasExternal else { return "No external display connected" }
        guard let m = state.currentMode else { return "No active display" }
        let mainName: String = {
            if state.snapshot.mainIsBuiltin { return state.builtinName }
            return state.externals.first { $0.id == state.snapshot.mainID }?.name ?? "External"
        }()
        switch m {
        case .extend: return "Extended · \(mainName) is main"
        case .mirror: return "Duplicating to \(state.externalLabel.lowercased())"
        case .macOnly: return "\(state.externalLabel) off"
        case .externalOnly: return "\(state.builtinName) screen off"
        }
    }

    private func footerButton(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
