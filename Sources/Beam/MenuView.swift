import AppKit
import SwiftUI

final class MenuUI: ObservableObject {
    @Published var recording = false
    @Published var showSettings = false
    var monitor: Any?
}

struct MenuView: View {
    @ObservedObject var state: AppState
    @StateObject private var ui = MenuUI()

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

            Divider().padding(.top, 12).opacity(0.5)

            VStack(spacing: 10) {
                row("Main when extended") {
                    Picker("", selection: Binding(get: { state.extendMain }, set: { state.setExtendMain($0) })) {
                        Text(state.externalName).tag(MainDisplay.external)
                        Text(state.builtinName).tag(MainDisplay.builtin)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                }
                row("Shortcut") { shortcutButton }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if ui.showSettings { settings.transition(.opacity.combined(with: .move(edge: .top))) }

            Divider().opacity(0.5)
            footer
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
        }
        .frame(width: 344)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: ui.showSettings)
        .animation(.easeInOut(duration: 0.2), value: state.toast)
        .onDisappear(perform: stopRecording)
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Beam.gradient)
                Image(systemName: "rays").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Beam").font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(statusLine).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Circle()
                .fill(state.snapshot.hasExternal ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
        }
    }

    private var statusLine: String {
        guard state.snapshot.hasExternal else { return "Only the MacBook is connected" }
        guard let m = state.currentMode else { return "No active display" }
        switch m {
        case .extend: return "Extended · \(state.snapshot.mainIsBuiltin ? state.builtinName : state.externalName) is main"
        case .mirror: return "Duplicating to \(state.externalName)"
        case .macOnly: return "\(state.externalName) is off"
        case .externalOnly: return "\(state.builtinName) screen is off"
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(label).font(.system(size: 12))
            Spacer()
            content()
        }
    }

    private var shortcutButton: some View {
        Button {
            ui.recording ? stopRecording() : startRecording()
        } label: {
            Group {
                if ui.recording {
                    Text("Type shortcut…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Beam.accent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                } else {
                    KeyCaps(parts: state.shortcut.parts(pcNames: state.pcKeyNames))
                }
            }
            .overlay(alignment: .trailing) {
                if !state.hotKeyOK && !ui.recording {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).offset(x: 18)
                        .help("That shortcut is taken by another app")
                }
            }
        }
        .buttonStyle(.plain)
        .help("Click, then press a new shortcut")
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) })) {
                Text("Open at login").font(.system(size: 12))
            }
            Toggle(isOn: $state.pcKeyNames) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show PC key names").font(.system(size: 12))
                    Text("Ctrl ⇄ ⌘ swapped, Win = ⌃").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $state.macOnlyUsesMirror) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("“\(state.builtinName) only” mirrors instead").font(.system(size: 12))
                    Text("Use if disconnecting the monitor misbehaves").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Monitor name").font(.system(size: 12))
                Spacer()
                TextField("Auto", text: $state.externalNickname)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 130)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            footerButton(ui.showSettings ? "chevron.up" : "gearshape", ui.showSettings ? "Less" : "Settings") {
                ui.showSettings.toggle()
            }
            Spacer()
            footerButton("power", "Quit") { NSApp.terminate(nil) }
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

    // MARK: Shortcut recording

    private func startRecording() {
        ui.recording = true
        HotKeyCenter.shared.unregister()
        ui.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stopRecording(); return nil } // esc
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.isEmpty || Shortcut.isFunctionKey(e.keyCode) else { NSSound.beep(); return nil }
            state.shortcut = Shortcut(keyCode: UInt32(e.keyCode),
                                      carbonModifiers: Shortcut.carbon(from: mods),
                                      key: Shortcut.keyName(for: e))
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if let m = ui.monitor { NSEvent.removeMonitor(m) }
        ui.monitor = nil
        if ui.recording { state.hotKeyOK = HotKeyCenter.shared.register(state.shortcut) }
        ui.recording = false
    }
}
