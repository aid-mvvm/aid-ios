import AIDIOS
import SampleClientCoreBindings

extension ItemsSnapshot: ClientCoreSnapshot {}

extension ItemsModalEntry: ClientCoreModal {
    public var modalPresentation: ClientCoreModalPresentation {
        switch presentation {
        case .sheet:
            return .sheet
        case .fullScreen:
            return .fullScreen
        }
    }
}

extension ItemsNavigationState: ClientCoreNavigationState {
    public typealias Route = ItemsRoute
    public typealias Modal = ItemsModalEntry
}

final class ItemsObserverBridge: ItemsStateObserver, @unchecked Sendable {
    private let handler: @Sendable (ItemsSnapshot) -> Void

    init(handler: @escaping @Sendable (ItemsSnapshot) -> Void) {
        self.handler = handler
    }

    func onSnapshot(snapshot: ItemsSnapshot) {
        handler(snapshot)
    }
}

public struct ItemsAppBinding: ClientCoreBinding {
    public typealias Snapshot = ItemsSnapshot
    public typealias Event = ItemsEvent
    public typealias DispatchOutcome = ItemsDispatchOutcome
    public typealias ObserverToken = ObserverId
    public typealias CancelEffect = SampleClientCoreBindings.CancelEffect
    public typealias Failure = ItemsError

    private let app: ItemsApp

    public init(app: ItemsApp) {
        self.app = app
    }

    public func snapshot() -> Snapshot {
        app.snapshot()
    }

    public func dispatch(event: Event) throws -> DispatchOutcome {
        try app.dispatch(event: event)
    }

    public func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (Snapshot) -> Void) -> ObserverToken {
        let bridge = ItemsObserverBridge(handler: onSnapshot)
        return app.addObserver(observer: bridge)
    }

    public func removeSnapshotObserver(_ token: ObserverToken) -> Bool {
        app.removeObserver(observerId: token)
    }

    public func close() -> [CancelEffect] {
        app.close()
    }

    public func submitEffectResult(effectId: EffectId, event: ItemsEvent) throws -> ItemsDispatchOutcome {
        try app.submitEffectResult(effectId: effectId, event: event)
    }

    public func submitApiResponse(effectId: EffectId, response: ApiResponse) throws -> ItemsDispatchOutcome {
        try app.submitApiResponse(effectId: effectId, response: response)
    }
}
