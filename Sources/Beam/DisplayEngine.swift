import AppKit
import CoreGraphics

// MARK: - Model

enum DisplayMode: String, CaseIterable, Identifiable, Codable {
    case macOnly, mirror, extend, externalOnly
    var id: String { rawValue }
}

enum MainDisplay: String, Codable { case external, builtin }

struct DisplaySnapshot: Equatable {
    var builtinID: CGDirectDisplayID?
    var externalIDs: [CGDirectDisplayID] = []
    var builtinActive = false
    var externalActive = false
    var mirrored = false
    var mainIsBuiltin = true

    var externalID: CGDirectDisplayID? { externalIDs.first }
    var hasExternal: Bool { !externalIDs.isEmpty }

    var mode: DisplayMode? {
        switch (builtinActive, externalActive) {
        case (true, true): return mirrored ? .mirror : .extend
        case (true, false): return .macOnly
        case (false, true): return .externalOnly
        default: return nil
        }
    }
}

enum DisplayError: LocalizedError {
    case noExternal, noBuiltin, cg(String, CGError), timeout(String)
    var errorDescription: String? {
        switch self {
        case .noExternal: return "No external display connected"
        case .noBuiltin: return "MacBook display unavailable (lid closed?)"
        case .cg(let what, let err): return "\(what) failed (CGError \(err.rawValue))"
        case .timeout(let what): return "Timed out waiting for \(what)"
        }
    }
}

enum ApplyOutcome { case done, fellBackToMirror }

// MARK: - Engine

/// Talks to CoreGraphics (and, for true "disconnect", the private
/// CGSConfigureDisplayEnabled call that BetterDisplay & friends use).
final class DisplayEngine {
    static let shared = DisplayEngine()

    private let queue = DispatchQueue(label: "app.beam.display")
    private let defaults = UserDefaults.standard
    private(set) var isApplying = false

    private typealias EnableFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
    private lazy var enableFn: EnableFn? = {
        let candidates: [(String?, String)] = [
            (nil, "CGSConfigureDisplayEnabled"),
            ("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", "SLSConfigureDisplayEnabled"),
        ]
        for (path, symbol) in candidates {
            guard let handle = dlopen(path, RTLD_NOW), let sym = dlsym(handle, symbol) else { continue }
            return unsafeBitCast(sym, to: EnableFn.self)
        }
        return nil
    }()

    var canDisconnect: Bool { enableFn != nil }

    // MARK: Persistence

    private var disabledIDs: Set<CGDirectDisplayID> {
        get { Set((defaults.array(forKey: "beam.disabledDisplays") as? [Int] ?? []).map { CGDirectDisplayID($0) }) }
        set { defaults.set(newValue.map { Int($0) }, forKey: "beam.disabledDisplays") }
    }

    private var knownBuiltin: CGDirectDisplayID? {
        get { (defaults.object(forKey: "beam.knownBuiltin") as? Int).map { CGDirectDisplayID($0) } }
        set { defaults.set(newValue.map { Int($0) }, forKey: "beam.knownBuiltin") }
    }

    private func key(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id))-\(CGDisplayModelNumber(id))-\(CGDisplaySerialNumber(id))"
    }

    // MARK: Snapshot

    func onlineIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(32, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    func activeIDs() -> [CGDirectDisplayID] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var n: UInt32 = 0
        CGGetActiveDisplayList(32, &ids, &n)
        return Array(ids.prefix(Int(n)))
    }

    /// "Lit up": drawable, or a hardware-mirror member (Apple Silicon mirrors report as
    /// inactive even though they're showing a picture).
    private func isActive(_ id: CGDirectDisplayID) -> Bool {
        if activeIDs().contains(id) { return true }
        guard onlineIDs().contains(id) else { return false }
        return CGDisplayIsActive(id) != 0 || CGDisplayIsInMirrorSet(id) != 0
    }

    func snapshot() -> DisplaySnapshot {
        let online = onlineIDs()
        // Self-heal: anything we disabled that macOS has since turned back on (replug, reboot).
        var healed = disabledIDs
        if !isApplying {
            healed = healed.filter { !isActive($0) }
            if healed != disabledIDs { disabledIDs = healed }
        }
        let disabled = healed
        var s = DisplaySnapshot()

        var builtin = online.first { CGDisplayIsBuiltin($0) != 0 }
        if builtin == nil, let b = knownBuiltin, disabled.contains(b) { builtin = b }
        if let b = builtin, CGDisplayIsBuiltin(b) != 0 { knownBuiltin = b }
        s.builtinID = builtin

        var externals = online.filter { $0 != builtin && CGDisplayIsBuiltin($0) == 0 }
        for id in disabled.sorted() where id != builtin && !externals.contains(id) { externals.append(id) }
        s.externalIDs = externals

        if let b = builtin { s.builtinActive = isActive(b) }
        s.externalActive = externals.contains { isActive($0) }
        if let b = builtin, s.builtinActive, s.externalActive {
            s.mirrored = CGDisplayIsInMirrorSet(b) != 0 || externals.contains { CGDisplayIsInMirrorSet($0) != 0 }
        }
        s.mainIsBuiltin = CGMainDisplayID() == builtin
        return s
    }

    // MARK: Apply

    func apply(_ mode: DisplayMode, extendMain: MainDisplay, macOnlyUsesMirror: Bool,
               completion: @escaping (Result<ApplyOutcome, Error>) -> Void) {
        queue.async {
            self.isApplying = true
            let result = Result { try self.perform(mode, extendMain: extendMain, macOnlyUsesMirror: macOnlyUsesMirror) }
            self.isApplying = false
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Synchronous variant (CLI).
    func applySync(_ mode: DisplayMode, extendMain: MainDisplay, macOnlyUsesMirror: Bool) throws -> ApplyOutcome {
        try queue.sync { try perform(mode, extendMain: extendMain, macOnlyUsesMirror: macOnlyUsesMirror) }
    }

    private func perform(_ mode: DisplayMode, extendMain: MainDisplay, macOnlyUsesMirror: Bool) throws -> ApplyOutcome {
        rememberLayoutIfExtended()
        let snap = snapshot()
        guard let ext = snap.externalID else { throw DisplayError.noExternal }
        guard let b = snap.builtinID else { throw DisplayError.noBuiltin }
        let all = [b] + snap.externalIDs

        switch mode {
        case .extend:
            try ensureEnabled(all)
            try unmirror(all)
            restoreModes(all)
            try arrange(builtin: b, external: ext, main: extendMain)
            return .done

        case .mirror:
            try ensureEnabled(all)
            try mirror(externals: snap.externalIDs, onto: b)
            return .done

        case .macOnly:
            try ensureEnabled([b])
            if macOnlyUsesMirror || !canDisconnect {
                try mirror(externals: snap.externalIDs, onto: b)
                return macOnlyUsesMirror ? .done : .fellBackToMirror
            }
            try unmirror(all)
            do {
                try setEnabled(snap.externalIDs, false)
                return .done
            } catch {
                // Disconnect didn't take — mirroring is the next best thing.
                try? ensureEnabled(snap.externalIDs)
                try mirror(externals: snap.externalIDs, onto: b)
                return .fellBackToMirror
            }

        case .externalOnly:
            guard canDisconnect else { throw DisplayError.cg("Disconnect API unavailable", .notImplemented) }
            try ensureEnabled(snap.externalIDs)
            try unmirror(all)
            restoreModes(snap.externalIDs)
            try arrange(builtin: b, external: ext, main: .external)
            try setEnabled([b], false)
            return .done
        }
    }

    // MARK: Steps

    private func transaction(_ option: CGConfigureOption = .permanently, _ body: (CGDisplayConfigRef) throws -> Void) throws {
        var cfg: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&cfg)
        guard begin == .success, let cfg else { throw DisplayError.cg("Begin configuration", begin) }
        do { try body(cfg) } catch { CGCancelDisplayConfiguration(cfg); throw error }
        let done = CGCompleteDisplayConfiguration(cfg, option)
        guard done == .success else { throw DisplayError.cg("Apply configuration", done) }
    }

    private func check(_ err: CGError, _ what: String) throws {
        guard err == .success else { throw DisplayError.cg(what, err) }
    }

    @discardableResult
    private func wait(_ timeout: TimeInterval, settle: TimeInterval = 0.35, _ cond: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if cond() { Thread.sleep(forTimeInterval: settle); return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return cond()
    }

    private func ensureEnabled(_ ids: [CGDirectDisplayID]) throws {
        let disabled = disabledIDs
        let needs = ids.filter { disabled.contains($0) || !isActive($0) }
        guard !needs.isEmpty else { return }
        guard let fn = enableFn else { return }
        try transaction(.forSession) { cfg in
            for id in needs { try check(fn(cfg, id, true), "Enable display") }
        }
        let ok = wait(6, settle: 0.8) { needs.allSatisfy { isActive($0) } }
        var d = disabledIDs; needs.forEach { d.remove($0) }; disabledIDs = d
        if !ok { throw DisplayError.timeout("display to turn back on") }
    }

    private func setEnabled(_ ids: [CGDirectDisplayID], _ enabled: Bool) throws {
        guard let fn = enableFn else { throw DisplayError.cg("Disconnect API unavailable", .notImplemented) }
        if !enabled { var d = disabledIDs; ids.forEach { d.insert($0) }; disabledIDs = d }
        do {
            try transaction(.forSession) { cfg in
                for id in ids { try check(fn(cfg, id, enabled), enabled ? "Enable display" : "Disable display") }
            }
        } catch {
            if !enabled { var d = disabledIDs; ids.forEach { d.remove($0) }; disabledIDs = d }
            throw error
        }
        if !wait(6, { ids.allSatisfy { isActive($0) == enabled } }) {
            if !enabled { var d = disabledIDs; ids.forEach { d.remove($0) }; disabledIDs = d }
            throw DisplayError.timeout(enabled ? "display to turn on" : "display to turn off")
        }
    }

    private func unmirror(_ ids: [CGDirectDisplayID]) throws {
        guard ids.contains(where: { CGDisplayIsInMirrorSet($0) != 0 }) else { return }
        try transaction { cfg in
            for id in ids { try check(CGConfigureDisplayMirrorOfDisplay(cfg, id, 0), "Stop mirroring") }
        }
        wait(5, settle: 0.6) { !ids.contains { CGDisplayIsInMirrorSet($0) != 0 } }
    }

    private func mirror(externals: [CGDirectDisplayID], onto master: CGDirectDisplayID) throws {
        try transaction { cfg in
            try check(CGConfigureDisplayOrigin(cfg, master, 0, 0), "Set main display")
            for id in externals { try check(CGConfigureDisplayMirrorOfDisplay(cfg, id, master), "Mirror display") }
        }
        if !wait(6, { externals.allSatisfy { CGDisplayIsInMirrorSet($0) != 0 } }) {
            throw DisplayError.timeout("mirroring to start")
        }
    }

    private func arrange(builtin b: CGDirectDisplayID, external e: CGDirectDisplayID, main: MainDisplay) throws {
        let eb = CGDisplayBounds(e), bb = CGDisplayBounds(b)
        let rel = savedOffset(for: e) ?? CGPoint(x: ((eb.width - bb.width) / 2).rounded(), y: eb.height)
        let (ePos, bPos): (CGPoint, CGPoint) = main == .external
            ? (.zero, rel)
            : (CGPoint(x: -rel.x, y: -rel.y), .zero)
        try transaction { cfg in
            try check(CGConfigureDisplayOrigin(cfg, e, Int32(ePos.x), Int32(ePos.y)), "Arrange displays")
            try check(CGConfigureDisplayOrigin(cfg, b, Int32(bPos.x), Int32(bPos.y)), "Arrange displays")
        }
        let wantMain = main == .external ? e : b
        wait(4) { CGMainDisplayID() == wantMain }
    }

    // MARK: Layout memory

    /// Remember where the MacBook sits relative to the external (and each display's
    /// resolution) so "Extend" always restores *your* arrangement.
    func rememberLayoutIfExtended() {
        let s = snapshot()
        guard s.mode == .extend, let b = s.builtinID, let e = s.externalID else { return }
        let eb = CGDisplayBounds(e), bb = CGDisplayBounds(b)
        defaults.set([bb.origin.x - eb.origin.x, bb.origin.y - eb.origin.y], forKey: "beam.offset.\(key(e))")
        for id in [b] + s.externalIDs { saveMode(id) }
    }

    private func savedOffset(for e: CGDirectDisplayID) -> CGPoint? {
        guard let a = defaults.array(forKey: "beam.offset.\(key(e))") as? [Double], a.count == 2 else { return nil }
        return CGPoint(x: a[0], y: a[1])
    }

    private func saveMode(_ id: CGDirectDisplayID) {
        guard let m = CGDisplayCopyDisplayMode(id) else { return }
        defaults.set([m.width, m.height, m.pixelWidth, m.pixelHeight, Int(m.refreshRate.rounded())],
                     forKey: "beam.mode.\(key(id))")
    }

    private func restoreModes(_ ids: [CGDirectDisplayID]) {
        for id in ids {
            guard let want = defaults.array(forKey: "beam.mode.\(key(id))") as? [Int], want.count == 5,
                  let cur = CGDisplayCopyDisplayMode(id) else { continue }
            let sig = { (m: CGDisplayMode) in [m.width, m.height, m.pixelWidth, m.pixelHeight, Int(m.refreshRate.rounded())] }
            if sig(cur) == want { continue }
            let opts = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
            guard let modes = CGDisplayCopyAllDisplayModes(id, opts) as? [CGDisplayMode],
                  let match = modes.first(where: { sig($0) == want }) else { continue }
            try? transaction { cfg in _ = CGConfigureDisplayWithDisplayMode(cfg, id, match, nil) }
            wait(3) { CGDisplayCopyDisplayMode(id).map(sig) == want }
        }
    }

    // MARK: Safety net

    /// If every screen ends up dark (e.g. "Odyssey only" and the Odyssey drops off
    /// because you switched its input), bring the MacBook back.
    func ensureSomethingIsOn() {
        queue.async {
            guard !self.isApplying, self.activeIDs().isEmpty, let b = self.knownBuiltin else { return }
            NSLog("Beam: no active displays — re-enabling built-in display")
            try? self.ensureEnabled([b])
        }
    }

    // MARK: Names

    func localizedName(_ id: CGDirectDisplayID) -> String? {
        let cacheKey = "beam.name.\(key(id))"
        for screen in NSScreen.screens {
            if let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               n.uint32Value == id {
                defaults.set(screen.localizedName, forKey: cacheKey)
                return screen.localizedName
            }
        }
        return defaults.string(forKey: cacheKey)
    }
}
