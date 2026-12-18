import AppKit
import Combine
import SwiftUI

// MARK: - CLI  (Beam.app/Contents/MacOS/Beam status | mac-only | mirror | extend | extend-mac | external-only)

let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn") }
if let cmd = args.first {
    let engine = DisplayEngine.shared
    let state = engine.snapshot()
    func describe(_ s: DisplaySnapshot) -> String {
        "mode=\(s.mode?.rawValue ?? "none") builtin=\(s.builtinID.map(String.init) ?? "-")(\(s.builtinActive ? "on" : "off")) "
            + "external=\(s.externalIDs.map(String.init).joined(separator: ","))(\(s.externalActive ? "on" : "off")) "
            + "mirrored=\(s.mirrored) main=\(s.mainIsBuiltin ? "builtin" : "external") canDisconnect=\(engine.canDisconnect)"
    }
    let map: [String: (DisplayMode, MainDisplay)] = [
        "mac-only": (.macOnly, .builtin), "mirror": (.mirror, .builtin), "duplicate": (.mirror, .builtin),
        "extend": (.extend, .external), "extend-mac": (.extend, .builtin), "external-only": (.externalOnly, .external),
    ]
    if cmd == "snapshot", args.count > 1 {   // dev: render UI offscreen to PNGs
        renderSnapshots(to: args[1]); exit(0)
    }
    if cmd == "selftest" {   // cycles every mode and puts things back how they were
        guard state.hasExternal, let startMode = state.mode else { print("needs an external display connected"); exit(1) }
        let startMain: MainDisplay = state.mainIsBuiltin ? .builtin : .external
        print("start:", describe(state))
        let steps: [(String, DisplayMode, MainDisplay)] = [
            ("mirror", .mirror, .builtin), ("extend (mac main)", .extend, .builtin),
            ("mac-only (disconnect)", .macOnly, .builtin), ("extend (original main)", .extend, startMain),
        ]
        var failed = false
        for (label, mode, main) in steps {
            let t = Date()
            do {
                let o = try engine.applySync(mode, extendMain: main, macOnlyUsesMirror: false)
                let s = engine.snapshot()
                let ok = s.mode == (o == .fellBackToMirror ? .mirror : mode) && (mode != .extend || s.mainIsBuiltin == (main == .builtin))
                if !ok { failed = true }
                print(ok ? "PASS" : "FAIL", label, String(format: "%.1fs", Date().timeIntervalSince(t)),
                      o == .fellBackToMirror ? "(fell back to mirror)" : "", "→", describe(s))
            } catch { failed = true; print("FAIL", label, error.localizedDescription) }
            Thread.sleep(forTimeInterval: 2)
        }
        if startMode != .extend { _ = try? engine.applySync(startMode, extendMain: startMain, macOnlyUsesMirror: false) }
        print("end:  ", describe(engine.snapshot()))
        exit(failed ? 1 : 0)
    }
    if cmd == "update-check" {   // dev: prints what the updater sees on GitHub
        Updater.shared.fetchLatest { r in
            switch r {
            case .success(let rel):
                print("latest=\(rel.version) current=\(AppState.version) newer=\(Updater.isNewer(rel.version, than: AppState.version)) zip=\(rel.zipURL?.absoluteString ?? "none")")
                exit(0)
            case .failure(let e): print("error:", e.localizedDescription); exit(1)
            }
        }
        dispatchMain()
    }
    if cmd == "update-install", args.count > 1 {   // dev: install latest release into a given .app path
        _ = NSApplication.shared
        Updater.shared.fetchLatest { r in
            guard case .success(let rel) = r else { print("fetch failed"); exit(1) }
            Updater.shared.install(rel, into: args[1], relaunch: false)
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                if case .failed(let m) = Updater.shared.status { print("error:", m); exit(1) }
            }
        }
        dispatchMain()
    }
    if cmd == "status" {
        print(describe(state)); exit(0)
    } else if let (mode, main) = map[cmd] {
        let useMirror = cmd == "mac-only" && args.contains("--mirror")
        do {
            let outcome = try engine.applySync(mode, extendMain: main, macOnlyUsesMirror: useMirror)
            print(outcome == .fellBackToMirror ? "fell back to mirror" : "ok")
            print(describe(engine.snapshot())); exit(0)
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr); exit(1)
        }
    } else {
        print("usage: Beam [status|selftest|update-check|mac-only [--mirror]|mirror|extend|extend-mac|external-only]")
        exit(2)
    }
}

// MARK: - App

func renderSnapshots(to dir: String) {
    _ = NSApplication.shared
    let state = AppState.shared
    let model = SwitcherModel()
    model.selected = .mirror
    func save<V: View>(_ v: V, _ name: String, dark: Bool) {
        let host = NSHostingView(rootView: v.background(Color(white: dark ? 0.13 : 0.95))
            .environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    save(SwitcherView(state: state, model: model) { _ in }, "switcher-dark", dark: true)
    save(MenuView(state: state), "menu-dark", dark: true)
    save(SettingsView(), "settings-dark", dark: true)
    SettingsModel.shared.tab = .displays
    save(SettingsView(), "settings-displays-dark", dark: true)
    SettingsModel.shared.tab = .updates
    save(SettingsView(), "settings-updates-dark", dark: true)
    let notes = "## What's new\n- **Settings window** with Dock, menu bar & login options\n- Works with any external display, including several at once\n- Check for updates from GitHub"
    save(UpdatePromptView(release: .init(version: "1.2.0", notes: notes, pageURL: URL(string: "https://github.com")!,
                                         zipURL: nil, published: Date())) {}, "update-dark", dark: true)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let switcher = SwitcherController()
    private let state = AppState.shared
    private var refreshWork: DispatchWorkItem?
    private var bag: [AnyCancellable] = []

    func applicationDidFinishLaunching(_ note: Notification) {
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuView(state: state) { [weak self] in
            self?.popover.performClose(nil)
            WindowManager.shared.showSettings()
        })

        NSApp.mainMenu = buildMainMenu()

        // Menu bar / Dock presence follows the settings live.
        state.$showInMenuBar.combineLatest(state.$showInDock)
            .receive(on: RunLoop.main)
            .sink { [weak self] menu, dock in self?.applyPresence(menuBar: menu, dock: dock) }
            .store(in: &bag)

        HotKeyCenter.shared.handler = { [weak self] in self?.switcher.hotKey() }
        state.hotKeyOK = HotKeyCenter.shared.register(state.shortcut)

        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.displaysChanged() }
        }, nil)

        Updater.shared.onUpdateFound = { r in WindowManager.shared.showUpdate(r) }
        Updater.shared.startAutomaticChecks()

        let d = UserDefaults.standard
        if !d.bool(forKey: "beam.didFirstLaunch") {
            d.set(true, forKey: "beam.didFirstLaunch")
            WindowManager.shared.showSettings(tab: .general)   // say hello so people know it's running
        }
    }

    // MARK: Presence

    private func applyPresence(menuBar: Bool, dock: Bool) {
        if menuBar, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let button = item.button {
                let img = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Beam")
                img?.isTemplate = true
                button.image = img?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
                button.action = #selector(togglePopover)
                button.target = self
            }
            statusItem = item
        } else if !menuBar, let item = statusItem {
            popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        let policy: NSApplication.ActivationPolicy = dock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            // Switching policy can hide our windows: bring Settings back if it was open.
            DispatchQueue.main.async {
                if NSApp.windows.contains(where: { $0.isVisible && $0 is HostedWindow }) {
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
        }
    }

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let m = NSMenu()
        m.addItem(withTitle: "About Beam", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        m.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Hide Beam", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Beam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = m

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let w = NSMenu(title: "Window")
        w.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        w.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = w
        return main
    }

    @objc func openSettings() { WindowManager.shared.showSettings() }

    @objc func checkForUpdates() {
        WindowManager.shared.showSettings(tab: .updates)
        Updater.shared.check(userInitiated: true)
    }

    @objc private func applyFromMenu(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = DisplayMode(rawValue: raw) { state.apply(m) }
    }

    // Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        state.refresh()
        let menu = NSMenu()
        for m in DisplayMode.allCases {
            let item = NSMenuItem(title: state.title(m), action: #selector(applyFromMenu(_:)), keyEquivalent: "")
            item.representedObject = m.rawValue
            item.target = self
            item.state = state.isCurrent(m) ? .on : .off
            item.isEnabled = state.snapshot.hasExternal
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        return menu
    }

    // Opening Beam again (Dock click, Finder, Spotlight) shows Settings. This is the way back in when
    // both the menu bar icon and the Dock icon are hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowManager.shared.showSettings()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Displays

    func displaysChanged() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.state.busy == nil { self.state.refresh() }
            DisplayEngine.shared.ensureSomethingIsOn()
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            state.refresh()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // beam://switch · menu · settings · mac-only | mirror | extend | extend-mac | external-only
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch url.host ?? "" {
            case "switch": switcher.show()
            case "menu": statusItem == nil ? WindowManager.shared.showSettings() : togglePopover()
            case "settings": WindowManager.shared.showSettings()
            case "mac-only": state.apply(.macOnly)
            case "mirror", "duplicate": state.apply(.mirror)
            case "extend": state.extendMain = .external; state.apply(.extend)
            case "extend-mac": state.extendMain = .builtin; state.apply(.extend)
            case "external-only": state.apply(.externalOnly)
            default: break
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
