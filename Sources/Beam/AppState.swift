import AppKit
import ServiceManagement
import SwiftUI

struct ExternalDisplay: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let key: String
    let name: String
}

final class AppState: ObservableObject {
    static let shared = AppState()

    private let engine = DisplayEngine.shared
    private let defaults = UserDefaults.standard

    @Published private(set) var snapshot = DisplaySnapshot()
    @Published private(set) var externals: [ExternalDisplay] = []
    @Published private(set) var busy: DisplayMode?
    @Published var toast: String?
    @Published var hotKeyOK = true

    // Display behaviour
    @Published var extendMain: MainDisplay { didSet { defaults.set(extendMain.rawValue, forKey: "beam.extendMain") } }
    @Published var primaryExternalKey: String? { didSet { defaults.set(primaryExternalKey, forKey: "beam.primaryExternal") } }
    @Published var macOnlyUsesMirror: Bool { didSet { defaults.set(macOnlyUsesMirror, forKey: "beam.macOnlyUsesMirror") } }

    // App behaviour
    @Published var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "beam.showInMenuBar") } }
    @Published var showInDock: Bool { didSet { defaults.set(showInDock, forKey: "beam.showInDock") } }
    @Published var autoCheckUpdates: Bool { didSet { defaults.set(autoCheckUpdates, forKey: "beam.autoCheckUpdates") } }
    @Published var pcKeyNames: Bool { didSet { defaults.set(pcKeyNames, forKey: "beam.pcKeyNames") } }
    @Published var shortcut: Shortcut {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) { defaults.set(data, forKey: "beam.shortcut") }
            hotKeyOK = HotKeyCenter.shared.register(shortcut)
        }
    }
    @Published private(set) var launchAtLogin = false

    var onApplied: ((DisplayMode, Result<ApplyOutcome, Error>) -> Void)?

    private init() {
        extendMain = MainDisplay(rawValue: defaults.string(forKey: "beam.extendMain") ?? "") ?? .external
        primaryExternalKey = defaults.string(forKey: "beam.primaryExternal")
        macOnlyUsesMirror = defaults.bool(forKey: "beam.macOnlyUsesMirror")
        showInMenuBar = defaults.object(forKey: "beam.showInMenuBar") as? Bool ?? true
        showInDock = defaults.bool(forKey: "beam.showInDock")
        autoCheckUpdates = defaults.object(forKey: "beam.autoCheckUpdates") as? Bool ?? true
        pcKeyNames = defaults.bool(forKey: "beam.pcKeyNames")
        if let d = defaults.data(forKey: "beam.shortcut"), let s = try? JSONDecoder().decode(Shortcut.self, from: d) {
            shortcut = s
        } else {
            shortcut = .default
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        refresh()
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    // MARK: Names

    let builtinName = "MacBook"

    /// Name for one external display: the monitor's own name when macOS knows it.
    private func names(for ids: [CGDirectDisplayID]) -> [ExternalDisplay] {
        var seen: [String: Int] = [:]
        return ids.map { id in
            var name = engine.localizedName(id) ?? "External Display"
            if name.count > 22 { name = String(name.prefix(21)) + "…" }
            seen[name, default: 0] += 1
            if seen[name]! > 1 { name += " (\(seen[name]!))" }
            return ExternalDisplay(id: id, key: engine.key(id), name: name)
        }
    }

    var primaryExternal: ExternalDisplay? {
        externals.first { $0.key == primaryExternalKey } ?? externals.first
    }

    /// Short label for the external side: "External display", or "2 displays".
    var externalLabel: String {
        externals.count > 1 ? "\(externals.count) external displays" : "External display"
    }

    var mainName: String {
        extendMain == .builtin ? builtinName : (externals.count > 1 ? primaryExternal?.name ?? "External" : "External")
    }

    func title(_ m: DisplayMode) -> String {
        switch m {
        case .macOnly: return "\(builtinName) only"
        case .mirror: return "Duplicate"
        case .extend: return "Extend"
        case .externalOnly: return "External only"
        }
    }

    func subtitle(_ m: DisplayMode) -> String {
        switch m {
        case .macOnly: return macOnlyUsesMirror ? "External mirrors Mac" : (externals.count > 1 ? "Externals turn off" : "External turns off")
        case .mirror: return "Same on every screen"
        case .extend: return "\(mainName) is main"
        case .externalOnly: return "Laptop screen off"
        }
    }

    // MARK: Current state

    var currentMode: DisplayMode? { snapshot.mode }

    var currentMainIsDesired: Bool {
        if extendMain == .builtin { return snapshot.mainIsBuiltin }
        guard let p = primaryExternal else { return !snapshot.mainIsBuiltin }
        return snapshot.mainID == p.id
    }

    func isCurrent(_ m: DisplayMode) -> Bool {
        guard currentMode == m else { return false }
        return m == .extend ? currentMainIsDesired : true
    }

    /// The "main display when extended" picker value: "builtin" or a display key.
    var mainSelection: String {
        extendMain == .builtin ? "builtin" : (primaryExternal?.key ?? "external")
    }

    func setMainSelection(_ v: String) {
        if v == "builtin" {
            extendMain = .builtin
        } else {
            extendMain = .external
            if v != "external" { primaryExternalKey = v }
        }
        if currentMode == .extend && !currentMainIsDesired { apply(.extend) }
    }

    // MARK: Actions

    func refresh() {
        snapshot = engine.snapshot()
        let ex = names(for: snapshot.externalIDs)
        if ex != externals { externals = ex }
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
        engine.apply(mode, extendMain: extendMain, primaryExternal: primaryExternal?.key,
                     macOnlyUsesMirror: macOnlyUsesMirror) { [weak self] result in
            guard let self else { return }
            self.busy = nil
            self.refresh()
            switch result {
            case .success(.fellBackToMirror): self.flash("Couldn't turn the external display off. Mirroring instead.")
            case .success: break
            case .failure(let e): self.flash(e.localizedDescription)
            }
            self.onApplied?(mode, result)
        }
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
            flash("Couldn't change login item: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
