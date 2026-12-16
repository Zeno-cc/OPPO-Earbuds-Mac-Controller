import Foundation
import BudsCore

/// The existing transport/session callbacks run on main. Hop here when an injected
/// transport delivers off-main; never take over Buds' presentation callback.
@MainActor
final class CommandObservationBridge {
    private var session: EarbudsSession?
    private var token: UUID?

    func attach(to session: EarbudsSession,
                receive: @escaping @MainActor @Sendable (SessionObservation) -> Void) {
        detach()
        self.session = session
        token = session.subscribe { @Sendable snapshot in
            if Thread.isMainThread {
                MainActor.assumeIsolated { receive(snapshot) }
            } else {
                DispatchQueue.main.async { receive(snapshot) }
            }
        }
    }

    func detach() {
        if let token { session?.unsubscribe(token) }
        token = nil
        session = nil
    }

    isolated deinit {
        detach()
    }
}
