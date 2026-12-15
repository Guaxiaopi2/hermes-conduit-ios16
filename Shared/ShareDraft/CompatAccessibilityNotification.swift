import UIKit

// iOS 16 compat: SwiftUI's AccessibilityNotification (Announcement/post) is iOS 17+.
// A module-local type shadows the imported one, so existing call sites keep working.

struct AccessibilityNotification {
    struct Announcement {
        let message: String

        init(_ message: String) { self.message = message }

        func post() {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }
}
