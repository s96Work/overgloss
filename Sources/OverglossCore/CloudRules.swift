import Foundation

/// What the user allows at this moment, for a cloud engine to look at right before text leaves.
///
/// A capture keeps the settings it started with. That is right for its target and its glossary, but not for this:
/// off means off, also for what is already on its way to being sent.
public final class CloudRules: @unchecked Sendable {
    private struct Values: Equatable {
        /// Nil while the cloud is off, not agreed to or not selected.
        var model: CloudModel?
        var neverSend: [String]

        init(_ settings: AppSettings) {
            model = settings.usesCloud ? settings.cloud.model : nil
            neverSend = settings.cloud.neverSend
        }
    }

    private let lock = NSLock()
    private var values: Values
    private var watchers: [Int: @Sendable () -> Void] = [:]
    private var last = 0

    /// Off, until the app says otherwise.
    public init(_ settings: AppSettings = AppSettings()) { values = Values(settings) }

    /// Call it on the spot when a setting changes, not a moment later. Requests that may not go on have ended when it returns.
    public func use(_ settings: AppSettings) {
        let new = Values(settings)
        let told: [@Sendable () -> Void] = lock.withLock {
            guard new != values else { return [] }
            values = new
            return Array(watchers.values)
        }
        for tell in told { tell() }
    }

    /// Whether text from these windows may leave now, to this model.
    public func allows(_ apps: ScreenApps, to model: CloudModel) -> Bool {
        let now = lock.withLock { values }
        return now.model == model && CloudGuard.reasonToStay(apps, neverSend: now.neverSend) == nil
    }

    /// Whether a request that is out already may go on. Another model is no reason to stop it: the text is there.
    public func stillAllows(_ apps: ScreenApps) -> Bool {
        let now = lock.withLock { values }
        return now.model != nil && CloudGuard.reasonToStay(apps, neverSend: now.neverSend) == nil
    }

    /// Calls `changed` after every change, until the returned function is called.
    public func watch(_ changed: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        let number = lock.withLock {
            last += 1
            watchers[last] = changed
            return last
        }
        return { [weak self] in
            guard let self else { return }
            _ = lock.withLock { self.watchers.removeValue(forKey: number) }
        }
    }
}
