/// Absolute monotonic deadlines. Device and IO notifications are the normal
/// path. The slow inventory pass catches missed notifications. A live radio
/// gets a cheap heartbeat check without enumerating audio devices every time.
nonisolated struct WakePlan: Equatable {
    enum Work { case inventory, heartbeat }
    let work: Work
    let deadline: Int

    static func next(
        enabled: Bool, lastInventory: Int, clientRunning: Bool, observing: Bool,
        heartbeat: Int? = nil, radioRetry: Int? = nil, usbRetry: Int? = nil, audioRetry: Int? = nil
    ) -> Self? {
        guard enabled else { return nil }
        let safety = lastInventory + (observing ? (clientRunning ? 2_000 : 30_000) : 1_000)
        let scan = [radioRetry, usbRetry, audioRetry].compactMap { $0 }.min().map { min(safety, $0) } ?? safety
        if let heartbeat, heartbeat < scan {
            return Self(work: .heartbeat, deadline: heartbeat)
        }
        return Self(work: .inventory, deadline: scan)
    }
}
