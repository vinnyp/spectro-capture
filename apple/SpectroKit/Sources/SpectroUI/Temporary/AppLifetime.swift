import AppKit
import Foundation
import SpectroCore
import SystemSeams

/// Owns the stream and sleep registration for the entire app lifetime.
@MainActor public final class CaptureApplication {
    public var coreVersion: String { CoreVersion.current }
    public let model: CaptureModel
    private let stream: EngineStream
    private let sleep: any SleepObserving

    public convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(home: home, support: home.appendingPathComponent("Library/Application Support/SpectroCapture"),
                  defaults: .standard)
    }

    /// macOS can hold a saved record of "no windows" and restore it, so the app opens to nothing.
    /// Seen on macOS 27; `NSQuitAlwaysKeepsWindows` and SwiftUI's launch and restoration modifiers did
    /// not help. There is one window and nothing to restore, so the record is ignored.
    static func ignoreSavedWindows(in defaults: UserDefaults) {
        defaults.register(defaults: ["ApplePersistenceIgnoreState": true])
    }

    public init(home: URL, support: URL, defaults: UserDefaults,
                sleep: any SleepObserving = SystemSleepObserver()) {
        Self.ignoreSavedWindows(in: .standard)
        stream = EngineStream { CaptureEngine.demo(listener: $0) }
        self.sleep = sleep
        model = CaptureModel(stream: stream, facts: SystemMachineFacts(), cues: SystemCuePlayer(),
            announcements: SystemAnnouncer(), home: home, support: support, defaults: defaults, sleep: sleep)
    }
}

@MainActor public final class CaptureAppDelegate: NSObject, NSApplicationDelegate {
    public var model: CaptureModel?
    private var pending = false
    private let reply: @MainActor (Bool) -> Void
    private let quit: @MainActor () -> Void

    public override convenience init() {
        self.init(reply: { NSApplication.shared.reply(toApplicationShouldTerminate: $0) })
    }

    init(reply: @escaping @MainActor (Bool) -> Void,
         quit: @escaping @MainActor () -> Void = { NSApplication.shared.terminate(nil) }) {
        self.reply = reply; self.quit = quit
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.state == .fatal { return .terminateNow }
        guard !pending else { return .terminateLater }
        pending = true
        model.requestQuit { [weak self] allowed in
            // A synchronous failure can answer before AppKit has received terminateLater.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pending = false
                self.reply(allowed)
            }
        }
        return .terminateLater
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        quit()
        return false
    }
}
