import AppKit
import ServiceManagement
import SwiftUI

final class AppState: ObservableObject {
    static let shared = AppState()

    private let engine = DisplayEngine.shared
    private let defaults = UserDefaults.standard

    @Published private(set) var snapshot = DisplaySnapshot()
    @Published private(set) var busy: DisplayMode?
    @Published var toast: String?
    @Published var hotKeyOK = true

    @Published var extendMain: MainDisplay {
        didSet { defaults.set(extendMain.rawValue, forKey: "beam.extendMain") }
    }
    @Published var macOnlyUsesMirror: Bool {
        didSet { defaults.set(macOnlyUsesMirror, forKey: "beam.macOnlyUsesMirror") }
    }
    @Published var pcKeyNames: Bool {
        didSet { defaults.set(pcKeyNames, forKey: "beam.pcKeyNames") }
    }
    @Published var externalNickname: String {
        didSet { defaults.set(externalNickname, forKey: "beam.externalNickname") }
    }
    @Published var shortcut: Shortcut {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) { defaults.set(data, forKey: "beam.shortcut") }
            hotKeyOK = HotKeyCenter.shared.register(shortcut)
        }
    }
    @Published var launchAtLogin: Bool = false

    var onApplied: ((DisplayMode, Result<ApplyOutcome, Error>) -> Void)?

    private init() {
        extendMain = MainDisplay(rawValue: defaults.string(forKey: "beam.extendMain") ?? "") ?? .external
        macOnlyUsesMirror = defaults.bool(forKey: "beam.macOnlyUsesMirror")
        pcKeyNames = defaults.object(forKey: "beam.pcKeyNames") as? Bool ?? true
        externalNickname = defaults.string(forKey: "beam.externalNickname") ?? ""
        if let d = defaults.data(forKey: "beam.shortcut"), let s = try? JSONDecoder().decode(Shortcut.self, from: d) {
            shortcut = s
        } else {
            shortcut = .default
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    // MARK: Derived

    var currentMode: DisplayMode? { snapshot.mode }
    var builtinName: String { "MacBook" }

    var externalName: String {
        let nick = externalNickname.trimmingCharacters(in: .whitespaces)
        if !nick.isEmpty { return nick }
        guard let id = snapshot.externalID, let raw = engine.localizedName(id) else { return "Monitor" }
        let up = raw.uppercased()
        if up.contains("ODYSSEY") || up.contains("C49G9") || up.contains("C49RG9") || up.contains("C49AG9") {
            return "Odyssey"
        }
        return raw.count > 14 ? String(raw.prefix(13)) + "…" : raw
    }

    func title(_ m: DisplayMode) -> String {
        switch m {
        case .macOnly: return "\(builtinName) only"
        case .mirror: return "Duplicate"
        case .extend: return "Extend"
        case .externalOnly: return "\(externalName) only"
        }
    }

    func subtitle(_ m: DisplayMode) -> String {
        switch m {
        case .macOnly: return macOnlyUsesMirror ? "\(externalName) mirrors Mac" : "\(externalName) turns off"
        case .mirror: return "Same on both"
        case .extend: return "\(extendMain == .external ? externalName : builtinName) is main"
        case .externalOnly: return "Laptop screen off"
        }
    }

    func isCurrent(_ m: DisplayMode) -> Bool {
        guard currentMode == m else { return false }
        if m == .extend { return snapshot.mainIsBuiltin == (extendMain == .builtin) }
        return true
    }

    // MARK: Actions

    func refresh() {
        snapshot = engine.snapshot()
        if snapshot.mode == .extend { engine.rememberLayoutIfExtended() }
    }

    func apply(_ mode: DisplayMode) {
        guard busy == nil else { return }
        guard snapshot.hasExternal else {
            flash("No external display connected")
            onApplied?(mode, .failure(DisplayError.noExternal))
            return
        }
        busy = mode
        engine.apply(mode, extendMain: extendMain, macOnlyUsesMirror: macOnlyUsesMirror) { [weak self] result in
            guard let self else { return }
            self.busy = nil
            self.refresh()
            switch result {
            case .success(.fellBackToMirror): self.flash("Couldn't turn the \(self.externalName) off — mirroring instead")
            case .success: break
            case .failure(let e): self.flash(e.localizedDescription)
            }
            self.onApplied?(mode, result)
        }
    }

    func setExtendMain(_ m: MainDisplay) {
        extendMain = m
        if currentMode == .extend { apply(.extend) }
    }

    func flash(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            flash("Login item: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
