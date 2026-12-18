import AppKit
import SwiftUI

// MARK: - Window plumbing

/// A small, reusable titled window hosting SwiftUI (used for Settings and the update prompt).
final class HostedWindow: NSWindow {
    convenience init<V: View>(title: String, view: V) {
        self.init(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                  backing: .buffered, defer: false)
        self.title = title
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        contentView = host
        setContentSize(host.fittingSize)
        center()
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

final class WindowManager {
    static let shared = WindowManager()
    private var settings: HostedWindow?
    private var update: HostedWindow?

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { SettingsModel.shared.tab = tab }
        if settings == nil {
            settings = HostedWindow(title: "Beam Settings", view: SettingsView())
        }
        AppState.shared.refresh()
        settings?.present()
    }

    func showUpdate(_ r: Updater.Release) {
        update?.close()
        let w = HostedWindow(title: "Update", view: UpdatePromptView(release: r) { [weak self] in self?.update?.close() })
        update = w
        w.level = .floating
        w.present()
    }
}

// MARK: - Settings

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General", displays = "Displays", updates = "Updates"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .displays: return "display.2"
        case .updates: return "arrow.down.circle.fill"
        }
    }
}

final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()
    @Published var tab: SettingsTab = .general
}

struct SettingsView: View {
    @ObservedObject var state = AppState.shared
    @ObservedObject var model = SettingsModel.shared
    @ObservedObject var updater = Updater.shared

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.top, 34).padding(.bottom, 18)
            tabs.padding(.bottom, 18)
            Group {
                switch model.tab {
                case .general: general
                case .displays: displays
                case .updates: updates
                }
            }
            .padding(.horizontal, 22)
            .transition(.opacity)
            Spacer(minLength: 18)
            footer
        }
        .frame(width: 480, height: 560)
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
        .animation(.easeInOut(duration: 0.18), value: model.tab)
    }

    // MARK: Header & tabs

    private var header: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 64, height: 64)
                .shadow(color: Beam.accent.opacity(0.35), radius: 12, y: 4)
            Text("Beam").font(.system(size: 20, weight: .bold, design: .rounded))
            Text("Switch display layouts in one keystroke")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { t in
                Button { model.tab = t } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.icon).font(.system(size: 11, weight: .semibold))
                        Text(t.rawValue).font(.system(size: 12.5, weight: .medium))
                        if t == .updates, case .available = updater.status {
                            Circle().fill(Beam.accent).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .foregroundStyle(model.tab == t ? Color.white : Color.primary.opacity(0.75))
                    .background {
                        if model.tab == t {
                            Capsule().fill(Beam.gradient).shadow(color: Beam.accent.opacity(0.4), radius: 6, y: 2)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    // MARK: General

    private var general: some View {
        VStack(spacing: 14) {
            SettingsGroup {
                ToggleRow(icon: "power", tint: .green, title: "Open at login",
                          isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                RowDivider()
                ToggleRow(icon: "menubar.rectangle", tint: .blue, title: "Show in menu bar", isOn: $state.showInMenuBar)
                RowDivider()
                ToggleRow(icon: "dock.rectangle", tint: .purple, title: "Show in Dock", isOn: $state.showInDock)
            }
            if !state.showInMenuBar && !state.showInDock {
                Note(icon: "moon.fill",
                     text: "Beam will run in the background. Use your shortcut to switch, or open Beam again from Applications to get back here.")
            }
            SettingsGroup {
                SettingsRow(icon: "keyboard", tint: .orange, title: "Shortcut",
                            subtitle: state.hotKeyOK ? "Hold it and press again to cycle" : "Another app is using this shortcut") {
                    ShortcutRecorder()
                }
                RowDivider()
                ToggleRow(icon: "pc", tint: .gray, title: "Show PC key names",
                          subtitle: "For PC keyboards with Ctrl and ⌘ swapped", isOn: $state.pcKeyNames)
            }
        }
    }

    // MARK: Displays

    private var displays: some View {
        VStack(spacing: 14) {
            SettingsGroup {
                DisplayRow(name: state.builtinName, detail: "Built-in", icon: "laptopcomputer",
                           on: state.snapshot.builtinActive, main: state.snapshot.mainIsBuiltin)
                if state.externals.isEmpty {
                    RowDivider()
                    DisplayRow(name: "No external display", detail: "Plug one in to use Beam", icon: "display",
                               on: false, main: false)
                }
                ForEach(state.externals) { d in
                    RowDivider()
                    DisplayRow(name: d.name, detail: "External", icon: "display",
                               on: state.snapshot.externalActive, main: state.snapshot.mainID == d.id)
                }
            }
            SettingsGroup {
                SettingsRow(icon: "star.fill", tint: .yellow, title: "Main display when extended",
                            subtitle: "Gets the menu bar and Dock") {
                    Picker("", selection: Binding(get: { state.mainSelection }, set: { state.setMainSelection($0) })) {
                        if state.externals.isEmpty {
                            Text("External").tag("external")
                        }
                        ForEach(state.externals) { d in
                            Text(state.externals.count > 1 ? d.name : "External").tag(d.key)
                        }
                        Text(state.builtinName).tag("builtin")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                RowDivider()
                ToggleRow(icon: "rectangle.on.rectangle", tint: .teal, title: "“MacBook only” mirrors instead",
                          subtitle: "Mirror the external display instead of turning it off", isOn: $state.macOnlyUsesMirror)
            }
        }
    }

    // MARK: Updates

    private var updates: some View {
        VStack(spacing: 14) {
            SettingsGroup {
                SettingsRow(icon: "shippingbox.fill", tint: .indigo, title: "Version \(AppState.version)",
                            subtitle: updateStatusText) {
                    updateButton
                }
                RowDivider()
                ToggleRow(icon: "arrow.triangle.2.circlepath", tint: .blue, title: "Check for updates automatically",
                          isOn: $state.autoCheckUpdates)
            }
            Button {
                NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repo)/releases")!)
            } label: {
                Label("Release notes on GitHub", systemImage: "arrow.up.right.square")
                    .font(.system(size: 12))
            }
            .buttonStyle(.link)
        }
    }

    private var updateStatusText: String {
        switch updater.status {
        case .checking: return "Checking…"
        case .upToDate: return "You're up to date"
        case .available(let r): return "Version \(r.version) is available"
        case .downloading: return "Downloading…"
        case .installing: return "Installing…"
        case .failed(let m): return m
        case .idle:
            if let d = updater.lastChecked { return "Last checked " + d.formatted(.relative(presentation: .named)) }
            return "Not checked yet"
        }
    }

    @ViewBuilder private var updateButton: some View {
        if case .available(let r) = updater.status {
            Button("View Update") { WindowManager.shared.showUpdate(r) }
                .buttonStyle(.borderedProminent)
        } else {
            Button {
                updater.check(userInitiated: true)
            } label: {
                if updater.status == .checking { ProgressView().controlSize(.small).frame(width: 80) }
                else { Text("Check Now").frame(width: 80) }
            }
            .disabled(updater.status == .checking)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Text("Version \(AppState.version)").font(.system(size: 11)).foregroundStyle(.tertiary)
            Spacer()
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit Beam", systemImage: "power").font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(0.03))
        .overlay(alignment: .top) { Divider().opacity(0.5) }
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct RowDivider: View {
    var body: some View { Divider().padding(.leading, 50).opacity(0.6) }
}

struct IconChip: View {
    let icon: String
    let tint: Color
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.gradient))
    }
}

struct SettingsRow<Accessory: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            IconChip(icon: icon, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

struct ToggleRow: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(icon: icon, tint: tint, title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }
}

struct DisplayRow: View {
    let name: String
    let detail: String
    let icon: String
    let on: Bool
    let main: Bool

    var body: some View {
        SettingsRow(icon: icon, tint: on ? Beam.accent : .gray, title: name, subtitle: detail) {
            HStack(spacing: 8) {
                if main && on {
                    Text("MAIN")
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Beam.accent.opacity(0.18)))
                        .foregroundStyle(Beam.accent)
                }
                HStack(spacing: 5) {
                    Circle().fill(on ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                    Text(on ? "On" : "Off").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct Note: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Beam.accent).font(.system(size: 12))
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Beam.accent.opacity(0.08)))
    }
}

// MARK: - Shortcut recorder

final class RecorderModel: ObservableObject {
    @Published var recording = false
    var monitor: Any?
}

struct ShortcutRecorder: View {
    @ObservedObject var state = AppState.shared
    @StateObject private var rec = RecorderModel()

    var body: some View {
        Button {
            rec.recording ? stop() : start()
        } label: {
            Group {
                if rec.recording {
                    Text("Type shortcut…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Beam.accent)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Beam.accent.opacity(0.6)))
                } else {
                    KeyCaps(parts: state.shortcut.parts(pcNames: state.pcKeyNames))
                }
            }
        }
        .buttonStyle(.plain)
        .help("Click, then press a new shortcut. Esc cancels.")
        .onDisappear(perform: stop)
    }

    private func start() {
        rec.recording = true
        HotKeyCenter.shared.unregister()
        rec.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !mods.isEmpty || Shortcut.isFunctionKey(e.keyCode) else { NSSound.beep(); return nil }
            state.shortcut = Shortcut(keyCode: UInt32(e.keyCode), carbonModifiers: Shortcut.carbon(from: mods),
                                      key: Shortcut.keyName(for: e))
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = rec.monitor { NSEvent.removeMonitor(m) }
        rec.monitor = nil
        if rec.recording { state.hotKeyOK = HotKeyCenter.shared.register(state.shortcut) }
        rec.recording = false
    }
}
