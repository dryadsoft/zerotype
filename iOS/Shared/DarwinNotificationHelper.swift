import Foundation

private let zeroTypeLocalBridgeNotification = Notification.Name("com.zerotype.local.bridge.updated")

private func handleDarwinBridgeNotification(
    center: CFNotificationCenter?,
    observer: UnsafeMutableRawPointer?,
    name: CFNotificationName?,
    object: UnsafeRawPointer?,
    userInfo: CFDictionary?
) {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: zeroTypeLocalBridgeNotification, object: nil)
    }
}

enum DarwinNotificationHelper {
    static func postBridgeUpdated() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let name = CFNotificationName(SharedAppConfig.darwinBridgeUpdatedName as CFString)
        CFNotificationCenterPostNotification(center, name, nil, nil, true)
    }

    final class ObserverToken: @unchecked Sendable {
        private var isActive = true
        private let localToken: NSObjectProtocol
        private let observerObject: UnsafeMutableRawPointer

        fileprivate init(observerObject: UnsafeMutableRawPointer, localToken: NSObjectProtocol) {
            self.observerObject = observerObject
            self.localToken = localToken
        }

        func invalidate() {
            guard isActive else { return }
            isActive = false
            NotificationCenter.default.removeObserver(localToken)
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let name = CFNotificationName(SharedAppConfig.darwinBridgeUpdatedName as CFString)
            CFNotificationCenterRemoveObserver(center, observerObject, name, nil)
        }

        deinit {
            invalidate()
        }
    }

    @MainActor
    static func observeBridgeUpdated(_ handler: @escaping @MainActor () -> Void) -> ObserverToken {
        let localToken = NotificationCenter.default.addObserver(
            forName: zeroTypeLocalBridgeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                handler()
            }
        }

        let marker = Unmanaged.passUnretained(localToken as AnyObject).toOpaque()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let name = CFNotificationName(SharedAppConfig.darwinBridgeUpdatedName as CFString)

        CFNotificationCenterAddObserver(
            center,
            marker,
            handleDarwinBridgeNotification,
            name.rawValue,
            nil,
            .deliverImmediately
        )

        return ObserverToken(observerObject: marker, localToken: localToken)
    }
}
