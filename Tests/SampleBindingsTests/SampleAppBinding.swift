// Adapter that exposes the generated SampleApp as a ClientCoreBinding.
import AIDIOS
import SampleClientCoreBindings

extension AppSnapshot: ClientCoreSnapshot {}

final class SampleObserverBridge: AppStateObserver, @unchecked Sendable {
    private let handler: @Sendable (AppSnapshot) -> Void

    init(handler: @escaping @Sendable (AppSnapshot) -> Void) {
        self.handler = handler
    }

    func onSnapshot(snapshot: AppSnapshot) {
        handler(snapshot)
    }
}

struct SampleAppBinding: ClientCoreBinding {
    typealias Snapshot = AppSnapshot
    typealias Event = SampleEvent
    typealias DispatchOutcome = AppDispatchOutcome
    typealias ObserverToken = ObserverId
    typealias CancelEffect = SampleClientCoreBindings.CancelEffect
    typealias Failure = SampleError

    private let app: SampleApp

    init(app: SampleApp) {
        self.app = app
    }

    func snapshot() -> Snapshot {
        app.snapshot()
    }

    func dispatch(event: Event) throws -> DispatchOutcome {
        try app.dispatch(event: event)
    }

    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (Snapshot) -> Void) -> ObserverToken {
        let bridge = SampleObserverBridge(handler: onSnapshot)
        return app.addObserver(observer: bridge)
    }

    func removeSnapshotObserver(_ token: ObserverToken) -> Bool {
        app.removeObserver(observerId: token)
    }

    func close() -> [CancelEffect] {
        app.close()
    }
}
