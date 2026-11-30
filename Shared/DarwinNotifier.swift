import Foundation

/// Lightweight wrapper over CFNotificationCenterGetDarwinNotifyCenter
/// for signaling between BroadcastExtension and Main App.
final class DarwinNotifier {
    private var handlers: [String: () -> Void] = [:]

    static func post(name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    func observe(name: String, handler: @escaping () -> Void) {
        handlers[name] = handler
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, observer, notificationName, _, _ in
                guard let observer = observer,
                      let cfName = notificationName else {
                    return
                }
                let rawName = cfName.rawValue as String
                let instance = Unmanaged<DarwinNotifier>.fromOpaque(observer).takeUnretainedValue()
                instance.dispatch(name: rawName)
            },
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func dispatch(name: String) {
        if let handler = handlers[name] {
            DispatchQueue.main.async {
                handler()
            }
        }
    }

    func removeAllObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveEveryObserver(center, observer)
        handlers.removeAll()
    }

    deinit {
        removeAllObservers()
    }
}
