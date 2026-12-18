import AppKit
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
                let ok = s.mode == (o == .fellBackToMirror ? .mirror : mode)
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
        print("usage: Beam [status|selftest|mac-only [--mirror]|mirror|extend|extend-mac|external-only]")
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
    save(MenuView(state: state), "menu-light", dark: false)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let switcher = SwitcherController()
    private let state = AppState.shared
    private var refreshWork: DispatchWorkItem?

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "rectangle.on.rectangle", accessibilityDescription: "Beam")
            img?.isTemplate = true
            button.image = img?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
            button.action = #selector(togglePopover)
            button.target = self
        }

        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(rootView: MenuView(state: state))

        HotKeyCenter.shared.handler = { [weak self] in self?.switcher.hotKey() }
        state.hotKeyOK = HotKeyCenter.shared.register(state.shortcut)

        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.beginConfigurationFlag) { return }
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.displaysChanged() }
        }, nil)

        let d = UserDefaults.standard
        if !d.bool(forKey: "beam.didFirstLaunch") {
            d.set(true, forKey: "beam.didFirstLaunch")
            state.setLaunchAtLogin(true)
        }
    }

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
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = statusItem.button {
            state.refresh()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // beam://switch  ·  beam://menu  ·  beam://mac-only | mirror | extend | extend-mac | external-only
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let cmd = url.host ?? ""
            switch cmd {
            case "switch": switcher.show()
            case "menu": togglePopover()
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
