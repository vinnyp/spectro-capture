import AppKit
import Foundation

@MainActor public final class SystemAnnouncer: Announcing {
    public init() {}
    public func announce(_ text: String, interrupting: Bool) {
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: (interrupting ? NSAccessibilityPriorityLevel.high : .low).rawValue,
        ])
    }
}

@MainActor public final class SystemSleepObserver: SleepObserving {
    private var action: (@MainActor () -> Void)?
    public init() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep),
            name: NSWorkspace.willSleepNotification, object: nil)
    }
    public func onWillSleep(_ action: @escaping @MainActor () -> Void) { self.action = action }
    @objc private func willSleep(_ notification: Notification) { action?() }
    deinit { NSWorkspace.shared.notificationCenter.removeObserver(self) }
}
