import AppKit
import Foundation

@MainActor public final class SystemAnnouncer: Announcing {
    private let post: (Any, NSAccessibility.Notification, [NSAccessibility.NotificationUserInfoKey: Any]) -> Void
    public init(post: @escaping (Any, NSAccessibility.Notification, [NSAccessibility.NotificationUserInfoKey: Any]) -> Void = {
        NSAccessibility.post(element: $0, notification: $1, userInfo: $2)
    }) { self.post = post }
    public func announce(_ text: String, interrupting: Bool) {
        post(NSApplication.shared, .announcementRequested, [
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
