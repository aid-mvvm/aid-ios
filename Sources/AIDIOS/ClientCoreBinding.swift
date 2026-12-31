public protocol ClientCoreSnapshot: Sendable, Equatable {
    associatedtype State: Sendable & Equatable
    associatedtype Revision: Comparable & Sendable

    var revision: Revision { get }
    var state: State { get }
    var closed: Bool { get }
}

public protocol ClientCoreBinding: Sendable {
    associatedtype Snapshot: ClientCoreSnapshot
    associatedtype Event: Sendable
    associatedtype DispatchOutcome: Sendable
    associatedtype ObserverToken: Sendable
    associatedtype CancelEffect: Sendable
    associatedtype Failure: Error & Sendable

    func snapshot() -> Snapshot
    func dispatch(event: Event) throws -> DispatchOutcome
    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (Snapshot) -> Void) -> ObserverToken
    func removeSnapshotObserver(_ token: ObserverToken) -> Bool
    func close() -> [CancelEffect]
}
