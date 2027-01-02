import AppKit
import SwiftUI

/// Writes each change of keyboard focus, and what caused it, for a failed UI test to attach.
struct FocusLog: NSViewRepresentable {
    let file: URL
    func makeNSView(context: Context) -> Probe { Probe(file: file) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        private let file: URL
        private var observation: NSKeyValueObservation?
        init(file: URL) { self.file = file; super.init(frame: .zero); setAccessibilityElement(false) }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = window?.observe(\.firstResponder, options: [.initial, .new]) { [file] window, _ in
                let name = MainActor.assumeIsolated { window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing" }
                let caller = Thread.callStackSymbols.dropFirst(2).prefix(24).joined(separator: "\n    ")
                let line = Data("\(Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true))) \(name)\n    \(caller)\n".utf8)
                if let handle = try? FileHandle(forWritingTo: file) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd(); try? handle.write(contentsOf: line)
                } else { try? line.write(to: file) }
            }
        }
    }
}
