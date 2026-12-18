import AppKit
import SwiftUI

/// The Win+P style flyout: hotkey opens it, hotkey again cycles,
/// release the modifiers (or ↩ / click / 1-4) to apply.
final class SwitcherModel: ObservableObject {
    @Published var selected: DisplayMode = .extend
    @Published var status: String?
    var cycled = false
    let modes = DisplayMode.allCases

    func step(_ d: Int) {
        let i = modes.firstIndex(of: selected) ?? 0
        selected = modes[(i + d + modes.count) % modes.count]
    }
}

final class SwitcherPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    var onResign: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }

    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

final class SwitcherController {
    private let state = AppState.shared
    private let model = SwitcherModel()
    private lazy var panel: SwitcherPanel = makePanel()
    private var modifierTimer: Timer?
    private var closing = false

    var isVisible: Bool { panel.isVisible }

    private func makePanel() -> SwitcherPanel {
        let p = SwitcherPanel()
        let host = NSHostingView(rootView: SwitcherView(state: state, model: model) { [weak self] m in
            self?.commit(m)
        })
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 300)
        p.contentView = host
        p.setContentSize(host.fittingSize)
        p.onKey = { [weak self] e in self?.handleKey(e) ?? false }
        p.onResign = { [weak self] in
            guard let self, !self.closing, self.state.busy == nil else { return }
            self.hide()
        }
        return p
    }

    /// Hotkey pressed.
    func hotKey() {
        if panel.isVisible {
            guard state.busy == nil else { return }
            model.step(1)
            model.cycled = true
        } else {
            show()
        }
    }

    func show() {
        state.refresh()
        model.selected = state.currentMode ?? .extend
        model.cycled = false
        model.status = nil
        closing = false

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let host = panel.contentView { panel.setContentSize(host.fittingSize) }
        if let vf = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: vf.midX - size.width / 2, y: vf.minY + vf.height * 0.55 - size.height / 2))
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        startModifierWatch()
    }

    func hide() {
        guard panel.isVisible, !closing else { return }
        closing = true
        stopModifierWatch()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.panel.orderOut(nil)
            self?.closing = false
        })
    }

    private func commit(_ mode: DisplayMode) {
        model.selected = mode
        model.cycled = false
        stopModifierWatch()
        if state.isCurrent(mode) { hide(); return }
        state.onApplied = { [weak self] _, result in
            guard let self else { return }
            switch result {
            case .success(.fellBackToMirror):
                self.model.status = self.state.toast
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { self.hide() }
            case .success:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.hide() }
            case .failure(let e):
                self.model.status = e.localizedDescription
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.hide() }
            }
            self.state.onApplied = nil
        }
        state.apply(mode)
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard state.busy == nil else { return true }
        switch Int(e.keyCode) {
        case 123, 126: model.step(-1)                 // ← ↑
        case 124, 125, 48: model.step(1)              // → ↓ ⇥
        case 36, 76, 49: commit(model.selected)       // ↩ enter space
        case 53: hide()                               // esc
        case 18, 19, 20, 21:                          // 1-4
            let i = [18: 0, 19: 1, 20: 2, 21: 3][Int(e.keyCode)]!
            commit(model.modes[i])
        default: return false
        }
        return true
    }

    // Cmd-Tab style: if you cycled with the hotkey, letting go of the modifiers applies.
    private func startModifierWatch() {
        stopModifierWatch()
        let required = state.shortcut.flags
        modifierTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 40, repeats: true) { [weak self] _ in
            guard let self, self.model.cycled, self.state.busy == nil else { return }
            let held = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
            if required.isEmpty || !held.isSuperset(of: required) {
                self.commit(self.model.selected)
            }
        }
    }

    private func stopModifierWatch() {
        modifierTimer?.invalidate()
        modifierTimer = nil
    }
}

struct SwitcherView: View {
    @ObservedObject var state: AppState
    @ObservedObject var model: SwitcherModel
    var commit: (DisplayMode) -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                HStack(spacing: 7) {
                    Image(systemName: "rays")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Beam.gradient)
                    Text("Beam")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                }
                Spacer()
                Text(state.snapshot.hasExternal ? "\(state.builtinName) + " + state.externals.map(\.name).joined(separator: ", ") : "No external display")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            HStack(spacing: 12) {
                ForEach(Array(model.modes.enumerated()), id: \.element) { i, m in
                    ModeCard(state: state, mode: m, selected: model.selected == m, number: i + 1) {
                        commit(m)
                    }
                    .frame(width: 162)
                }
            }

            Group {
                if let s = model.status {
                    Label(s, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    HStack(spacing: 14) {
                        hint(state.shortcut.parts(pcNames: state.pcKeyNames), "cycle")
                        hint(["↩"], "apply")
                        hint(["1–4"], "jump")
                        hint(["esc"], "close")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .frame(height: 20)
        }
        .padding(18)
        .background(VisualEffect(material: .hudWindow))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: model.selected)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: 5) {
            KeyCaps(parts: keys, small: true)
            Text(label)
        }
    }
}
