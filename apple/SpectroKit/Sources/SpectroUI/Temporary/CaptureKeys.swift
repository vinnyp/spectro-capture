import AppKit
import Observation
import SwiftUI

@MainActor @Observable final class CaptureFocus {
    weak var target: CaptureKeyTarget.Probe?
    var focused = false
    @ObservationIgnored private var wanted = false
    func focusCapture() {
        wanted = true
        // macOS 15 drops focus requested before the focusable view has been drawn.
        Task { [weak self] in self?.meetRequest() }
    }
    /// A request made before the view is in a window waits for it instead of being lost.
    func meetRequest() {
        guard wanted, let target, let window = target.window else { return }
        wanted = false
        window.makeFirstResponder(target)
    }
    /// Wait until AppKit finishes tracking the press before redrawing the table.
    func focusTable(_ table: NSTableView, selected: @escaping @MainActor () -> Void = {}) {
        wanted = false
        RunLoop.main.perform(inModes: [.default]) { [weak table] in
            MainActor.assumeIsolated {
                guard let table, let window = table.window else { return }
                if window.firstResponder !== table { window.makeFirstResponder(table) }
                selected()
            }
        }
    }

}

struct CaptureKeyTarget: NSViewRepresentable {
    let model: CaptureModel
    let focus: CaptureFocus
    func makeNSView(context: Context) -> Probe {
        let view = Probe(model: model, focus: focus)
        focus.target = view
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        let model: CaptureModel
        let focus: CaptureFocus
        init(model: CaptureModel, focus: CaptureFocus) {
            self.model = model; self.focus = focus
            super.init(frame: .zero)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { Task { [weak self] in self?.focus.meetRequest() } }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func becomeFirstResponder() -> Bool {
            focus.focused = true; model.captureFocusChanged(true); return true
        }
        override func resignFirstResponder() -> Bool { focus.focused = false; return true }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if window?.firstResponder === self, Self.shortcut(event) != nil { return true }
            return super.performKeyEquivalent(with: event)
        }
        override func keyDown(with event: NSEvent) {}
        static func shortcut(_ event: NSEvent) -> String? {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if event.keyCode == 36, modifiers.isEmpty { return "Return" }
            if modifiers == .command {
                switch event.keyCode {
                case 124: return "Command-Right Arrow"
                case 51: return "Command-Delete"
                case 47: return "Command-Period"
                default:
                    if let value = event.charactersIgnoringModifiers, let n = Int(value), (1...5).contains(n) { return "Command-\(n)" }
                }
            }
            if modifiers == [.shift, .command], event.keyCode == 14 { return "Shift-Command-E" }
            return nil
        }
    }
}

struct CaptureKeys: NSViewRepresentable {
    let model: CaptureModel
    let focus: CaptureFocus
    func makeNSView(context: Context) -> Probe { Probe(model: model, focus: focus) }
    func updateNSView(_ view: Probe, context: Context) {}
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }
    final class Probe: NSView {
        let model: CaptureModel
        let focus: CaptureFocus
        var monitor: Any?
        init(model: CaptureModel, focus: CaptureFocus) {
            self.model = model; self.focus = focus
            super.init(frame: .zero)
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window else { return }
                    if event.type == .leftMouseDown {
                        if self.model.state.isCapturing, let target = self.focus.target,
                           target.bounds.contains(target.convert(event.locationInWindow, from: nil)) {
                            self.focus.focusCapture()
                        } else if let table = Self.swatchTable(under: event) {
                            self.tablePressed(table, row: table.row(at: table.convert(event.locationInWindow, from: nil)), modifiers: event.modifierFlags)
                        }
                        return
                    }
                    guard let key = CaptureKeyTarget.Probe.shortcut(event) else { return }
                    guard !event.isARepeat else { return }
                    let focused = self.focus.target != nil && self.window?.firstResponder === self.focus.target
                    self.model.performShortcut(key, captureFocused: focused)
                }
                return event
            }
        }
        func tablePressed(_ table: NSTableView, row: Int, modifiers: NSEvent.ModifierFlags) {
            let plain = modifiers.intersection(.deviceIndependentFlagsMask).isEmpty
            let id = plain && model.rows.indices.contains(row) ? model.rows[row].id : nil
            let selection = model.selection
            focus.focusTable(table) { [weak model] in
                if let id, model?.selection == selection, model?.selection != id { model?.selectRow(id) }
            }
        }
        private static func swatchTable(under event: NSEvent) -> NSTableView? {
            var view = event.window?.contentView?.hitTest(event.locationInWindow)
            while let current = view {
                if current is NSTableHeaderView { return nil }
                if let table = current as? NSTableView { return table.tableColumns.count == 7 ? table : nil }
                view = current.superview
            }
            return nil
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
}
