import AppKit
import Observation
import SwiftUI

@MainActor @Observable final class CaptureFocus {
    weak var target: CaptureKeyTarget.Probe?
    var focused = false
    func focusCapture() {
        // macOS 15 drops focus requested before the focusable view has been drawn.
        Task { [weak self] in
            guard let target = self?.target else { return }
            target.window?.makeFirstResponder(target)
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
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
}
