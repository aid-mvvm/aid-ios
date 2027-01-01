import Foundation
import XCTest
import AIDIOS

enum TransRoute: Hashable, Sendable {
    case home
    case settings
    case detail
    case help
}

struct TransModal: ClientCoreModal, Sendable, Equatable {
    typealias Route = TransRoute
    var stack: [TransRoute]
    var modalPresentation: ClientCoreModalPresentation
}

struct TransStateWithoutTransition: ClientCoreNavigationState, Sendable, Equatable {
    typealias Route = TransRoute
    typealias Modal = TransModal
    var activeStack: [TransRoute]
    var modals: [TransModal]
}

struct TransStateWithTransition: ClientCoreNavigationState, Sendable, Equatable {
    typealias Route = TransRoute
    typealias Modal = TransModal
    var activeStack: [TransRoute]
    var modals: [TransModal]
    var resolvedTransition: ClientCoreResolvedNavigationTransition?
}

enum TransEvent: Sendable, Equatable {
    case pop
    case dismissModal
    case push(TransRoute)
    case present(TransRoute, ClientCoreModalPresentation)
}

enum TransOutcome: Sendable, Equatable { case success }

struct TransCancelEffect: Sendable, Equatable { let id: Int }

enum TransFailure: Error, Sendable, Equatable, LocalizedError {
    case invalidInput(String)
    var errorDescription: String? { "Trans failure: \(self)" }
}

struct TransSnapshot: ClientCoreSnapshot, Sendable, Equatable {
    var revision: Int
    var state: TransStateWithTransition
    var closed: Bool
    init(revision: Int, state: TransStateWithTransition, closed: Bool = false) {
        self.revision = revision
        self.state = state
        self.closed = closed
    }
}

final class TransBinding: ClientCoreBinding, @unchecked Sendable {
    typealias Snapshot = TransSnapshot
    typealias Event = TransEvent
    typealias DispatchOutcome = TransOutcome
    typealias ObserverToken = Int
    typealias CancelEffect = TransCancelEffect
    typealias Failure = TransFailure

    private let lock = NSLock()
    private var currentSnapshot: TransSnapshot
    private var observers: [Int: @Sendable (TransSnapshot) -> Void] = [:]
    private var nextToken = 1
    private var popCountStorage = 0

    init(initialSnapshot: TransSnapshot) { self.currentSnapshot = initialSnapshot }

    var popEventCount: Int {
        lock.lock(); defer { lock.unlock() }
        return popCountStorage
    }

    func snapshot() -> TransSnapshot {
        lock.lock(); defer { lock.unlock() }
        return currentSnapshot
    }

    func dispatch(event: TransEvent) throws -> TransOutcome {
        lock.lock()
        var changed = false
        switch event {
        case .pop:
            popCountStorage += 1
            if currentSnapshot.state.activeStack.count > 1 {
                currentSnapshot.state.activeStack.removeLast()
                changed = true
            }
        case .dismissModal:
            if !currentSnapshot.state.modals.isEmpty {
                currentSnapshot.state.modals.removeLast()
                changed = true
            }
        case .push(let route):
            currentSnapshot.state.activeStack.append(route)
            changed = true
        case .present(let route, let presentation):
            currentSnapshot.state.modals.append(
                TransModal(stack: [route], modalPresentation: presentation))
            changed = true
        }
        if changed { currentSnapshot.revision += 1 }
        let updated = currentSnapshot
        let currentObservers = Array(observers.values)
        lock.unlock()
        for observer in currentObservers { observer(updated) }
        return .success
    }

    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (TransSnapshot) -> Void) -> Int {
        lock.lock(); defer { lock.unlock() }
        let token = nextToken; nextToken += 1
        observers[token] = onSnapshot
        return token
    }

    func removeSnapshotObserver(_ token: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return observers.removeValue(forKey: token) != nil
    }

    func close() -> [TransCancelEffect] {
        lock.lock(); defer { lock.unlock() }
        currentSnapshot.closed = true
        return []
    }
}

final class NavigationTransitionAdapterTests: XCTestCase {
    private func resolvedTransition(
        sequenceId: UInt64 = 1,
        transition: ClientCoreNavigationTransition = .fade(
            timing: .platformDefault)
    ) -> ClientCoreResolvedNavigationTransition {
        ClientCoreResolvedNavigationTransition(
            sequenceId: sequenceId, kind: .push,
            transition: transition, direction: .forward)
    }

    @MainActor
    private func makeAdapter(
        activeStack: [TransRoute],
        resolvedTransition: ClientCoreResolvedNavigationTransition? = nil,
        registry: ClientCoreTransitionRegistry? = nil
    ) -> (TransBinding, ClientCoreNavigationAdapter<TransBinding, TransStateWithTransition>) {
        let binding = TransBinding(initialSnapshot: TransSnapshot(
            revision: 1,
            state: TransStateWithTransition(
                activeStack: activeStack, modals: [],
                resolvedTransition: resolvedTransition)))
        let store = ClientCoreStore(binding: binding)
        let adapter = ClientCoreNavigationAdapter(
            store: store, navigation: { $0 },
            popEvent: .pop, dismissModalEvent: .dismissModal,
            transitionRegistry: registry)
        return (binding, adapter)
    }

    func testDefaultNilTransitionForStateWithoutOne() {
        let state = TransStateWithoutTransition(activeStack: [.home], modals: [])
        XCTAssertNil(state.resolvedTransition)
    }

    @MainActor
    func testStateSupplyingResolvedTransitionIsExposed() {
        let resolved = resolvedTransition(sequenceId: 7)
        let (_, adapter) = makeAdapter(activeStack: [.home], resolvedTransition: resolved)
        XCTAssertEqual(adapter.resolvedTransition, resolved)
        XCTAssertNotNil(adapter.resolvedNativeTransition(environment: .init()))
    }

    @MainActor
    func testNoResolvedTransitionMapsToNil() {
        let (_, adapter) = makeAdapter(activeStack: [.home])
        XCTAssertNil(adapter.resolvedTransition)
        XCTAssertNil(adapter.resolvedNativeTransition(environment: .init()))
    }

    func testRegistryRegistration() {
        var registry = ClientCoreTransitionRegistry()
        XCTAssertFalse(registry.isRegistered("zoom-in"))
        registry.register("zoom-in")
        XCTAssertTrue(registry.isRegistered("zoom-in"))
        XCTAssertFalse(registry.isRegistered("other"))
    }

    @MainActor
    func testUnregisteredCustomFallsBackToBuiltIn() {
        let custom = ClientCoreNavigationTransition.custom(
            name: "zoom-in",
            fallback: .fade(timing: .platformDefault),
            timing: .platformDefault)
        let (_, adapter) = makeAdapter(
            activeStack: [.home], resolvedTransition: resolvedTransition(transition: custom))
        let mapped = adapter.resolvedNativeTransition(environment: .init())
        XCTAssertEqual(mapped?.transition, .crossfade)
    }

    @MainActor
    func testRegisteredCustomMapsToCustom() {
        var registry = ClientCoreTransitionRegistry()
        registry.register("zoom-in")
        let custom = ClientCoreNavigationTransition.custom(
            name: "zoom-in",
            fallback: .fade(timing: .platformDefault),
            timing: .platformDefault)
        let (_, adapter) = makeAdapter(
            activeStack: [.home],
            resolvedTransition: resolvedTransition(transition: custom),
            registry: registry)
        let mapped = adapter.resolvedNativeTransition(environment: .init())
        XCTAssertEqual(mapped?.transition, .custom(name: "zoom-in"))
    }

    @MainActor
    func testSequenceTrackerAnimatesEachSequenceOnce() {
        let tracker = ClientCoreTransitionSequenceTracker()
        XCTAssertTrue(tracker.shouldAnimate(sequenceId: 1))
        XCTAssertFalse(tracker.shouldAnimate(sequenceId: 1))
        XCTAssertFalse(tracker.shouldAnimate(sequenceId: 0))
        XCTAssertTrue(tracker.shouldAnimate(sequenceId: 2))
        XCTAssertFalse(tracker.shouldAnimate(sequenceId: 2))
    }

    @MainActor
    func testCanceledSwipeBackDispatchesNothing() {
        let (binding, adapter) = makeAdapter(activeStack: [.home, .settings])
        XCTAssertEqual(adapter.applyPathChange([.settings]), 0)
        XCTAssertEqual(binding.popEventCount, 0)
    }

    @MainActor
    func testCompletedSinglePopDispatchesExactlyOnePop() {
        let (binding, adapter) = makeAdapter(activeStack: [.home, .settings])
        XCTAssertEqual(adapter.applyPathChange([]), 1)
        XCTAssertEqual(binding.popEventCount, 1)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
    }

    @MainActor
    func testMultiPopDispatchesOnePerRemovedRoute() {
        let (binding, adapter) = makeAdapter(activeStack: [.home, .settings, .detail])
        XCTAssertEqual(adapter.applyPathChange([]), 2)
        XCTAssertEqual(binding.popEventCount, 2)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
    }
}
