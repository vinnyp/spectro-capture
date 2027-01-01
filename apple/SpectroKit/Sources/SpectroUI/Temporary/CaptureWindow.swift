import AppKit
import SwiftUI

/// Keeps a cancelled quit's window open, including a quit requested by its close button.
public struct CaptureWindow: NSViewRepresentable {
    private let delegate: CaptureAppDelegate
    public init(delegate: CaptureAppDelegate) { self.delegate = delegate }
    public func makeNSView(context: Context) -> NSView { WindowHook(delegate: delegate) }
    public func updateNSView(_ nsView: NSView, context: Context) {}
}

@MainActor private final class WindowHook: NSView {
    private let closing: CloseRequest
    init(delegate: CaptureAppDelegate) { closing = CloseRequest(owner: delegate); super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        closing.install(on: window)
        window.isRestorable = false
    }
}

/// Answers only the close request; SwiftUI's own window delegate still gets everything else.
@MainActor final class CloseRequest: NSObject, NSWindowDelegate {
    private let owner: CaptureAppDelegate
    nonisolated(unsafe) private weak var original: (any NSWindowDelegate)?
    init(owner: CaptureAppDelegate) { self.owner = owner }
    func install(on window: NSWindow) {
        guard window.delegate !== self else { return }
        original = window.delegate
        window.delegate = self
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { owner.windowShouldClose(sender) }
    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }
    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? { original }
}
