// Tests for navigation state rendering and back navigation events.
// Covers path diffing, swipe-back pop dispatch, and modal presentation changes.
import Foundation
import XCTest
import AIDIOS

enum NavRoute: Hashable, Sendable {
    case home
    case settings
    case detail
    case help
}

struct NavModal: ClientCoreModal, Sendable, Equatable {
    typealias Route = NavRoute

    var stack: [NavRoute]
    var modalPresentation: ClientCoreModalPresentation
}

struct NavState: ClientCoreNavigationState, Sendable, Equatable {
    typealias Route = NavRoute
    typealias Modal = NavModal

    var activeStack: [NavRoute]
    var modals: [NavModal]
}

enum NavEvent: Sendable, Equatable {
    case pop
    case dismissModal
    case push(NavRoute)
    case present(NavRoute, ClientCoreModalPresentation)
}

enum NavOutcome: Sendable, Equatable {
    case success
}

struct NavCancelEffect: Sendable, Equatable {
    let id: Int
}

enum NavFailure: Error, Sendable, Equatable, LocalizedError {
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message):
            return "Nav failure: \(message)"
        }
    }
}

struct NavSnapshot: ClientCoreSnapshot, Sendable, Equatable {
    var revision: Int
    var state: NavState
    var closed: Bool

    init(revision: Int, state: NavState, closed: Bool = false) {
        self.revision = revision
        self.state = state
        self.closed = closed
    }
}

final class MockNavigationBinding: ClientCoreBinding, @unchecked Sendable {
    typealias Snapshot = NavSnapshot
    typealias Event = NavEvent
    typealias DispatchOutcome = NavOutcome
    typealias ObserverToken = Int
    typealias CancelEffect = NavCancelEffect
    typealias Failure = NavFailure

    private let lock = NSLock()
    private var currentSnapshot: NavSnapshot
    private var observers: [Int: @Sendable (NavSnapshot) -> Void] = [:]
    private var nextToken = 1
    private var popEventCountStorage = 0
    private var dismissModalEventCountStorage = 0

    init(initialSnapshot: NavSnapshot) {
        self.currentSnapshot = initialSnapshot
    }

    var popEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return popEventCountStorage
    }

    var dismissModalEventCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return dismissModalEventCountStorage
    }

    func snapshot() -> NavSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return currentSnapshot
    }

    func dispatch(event: NavEvent) throws -> NavOutcome {
        lock.lock()
        var changed = false
        switch event {
        case .pop:
            popEventCountStorage += 1
            if var topModal = currentSnapshot.state.modals.last {
                if topModal.stack.count > 1 {
                    topModal.stack.removeLast()
                    currentSnapshot.state.modals[currentSnapshot.state.modals.count - 1] = topModal
                    changed = true
                } else {
                    currentSnapshot.state.modals.removeLast()
                    changed = true
                }
            } else if currentSnapshot.state.activeStack.count > 1 {
                currentSnapshot.state.activeStack.removeLast()
                changed = true
            }
        case .dismissModal:
            dismissModalEventCountStorage += 1
            if !currentSnapshot.state.modals.isEmpty {
                currentSnapshot.state.modals.removeLast()
                changed = true
            }
        case .push(let route):
            currentSnapshot.state.activeStack.append(route)
            changed = true
        case .present(let route, let presentation):
            currentSnapshot.state.modals.append(NavModal(stack: [route], modalPresentation: presentation))
            changed = true
        }
        if changed {
            currentSnapshot.revision += 1
        }
        let updated = currentSnapshot
        let currentObservers = Array(observers.values)
        lock.unlock()
        for observer in currentObservers {
            observer(updated)
        }
        return .success
    }

    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (NavSnapshot) -> Void) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let token = nextToken
        nextToken += 1
        observers[token] = onSnapshot
        return token
    }

    func removeSnapshotObserver(_ token: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return observers.removeValue(forKey: token) != nil
    }

    func close() -> [NavCancelEffect] {
        lock.lock()
        defer { lock.unlock() }
        currentSnapshot.closed = true
        return []
    }
}

final class NavigationAdapterTests: XCTestCase {
    @MainActor
    private func makeAdapter(
        activeStack: [NavRoute],
        modals: [NavModal] = [],
        revision: Int = 1
    ) -> (binding: MockNavigationBinding, store: ClientCoreStore<MockNavigationBinding>, adapter: ClientCoreNavigationAdapter<MockNavigationBinding, NavState>) {
        let binding = MockNavigationBinding(
            initialSnapshot: NavSnapshot(
                revision: revision,
                state: NavState(activeStack: activeStack, modals: modals)
            )
        )
        let store = ClientCoreStore(binding: binding)
        let adapter = ClientCoreNavigationAdapter(
            store: store,
            navigation: { $0 },
            popEvent: .pop,
            dismissModalEvent: .dismissModal
        )
        return (binding, store, adapter)
    }

    @MainActor
    func testPathExcludesRootRoute() {
        let (_, _, adapter) = makeAdapter(activeStack: [.home, .settings, .detail])

        XCTAssertEqual(adapter.rootRoute, .home)
        XCTAssertEqual(adapter.path, [.settings, .detail])
    }

    @MainActor
    func testShorterPrefixPathCountsAsSwipeBackPop() {
        XCTAssertEqual(NavigationPathDiff.popCount(renderedPath: [.settings, .detail] as [NavRoute], updatedPath: [.settings] as [NavRoute]), 1)
        XCTAssertEqual(NavigationPathDiff.popCount(renderedPath: [.settings, .detail] as [NavRoute], updatedPath: [NavRoute]()), 2)
    }

    @MainActor
    func testUnchangedOrLongerPathIsNotAPop() {
        XCTAssertNil(NavigationPathDiff.popCount(renderedPath: [.settings, .detail] as [NavRoute], updatedPath: [.settings, .detail] as [NavRoute]))
        XCTAssertNil(NavigationPathDiff.popCount(renderedPath: [.settings] as [NavRoute], updatedPath: [.settings, .detail] as [NavRoute]))
        XCTAssertNil(NavigationPathDiff.popCount(renderedPath: [.settings, .detail] as [NavRoute], updatedPath: [.home] as [NavRoute]))
    }

    @MainActor
    func testSwipeBackDispatchesPopAndRendersUpdatedStack() {
        let (binding, _, adapter) = makeAdapter(activeStack: [.home, .settings])

        let popCount = adapter.applyPathChange([])

        XCTAssertEqual(popCount, 1)
        XCTAssertEqual(binding.popEventCount, 1)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
        XCTAssertEqual(adapter.path, [])
    }

    @MainActor
    func testSwipeBackAcrossMultipleRoutesDispatchesOnePopPerRoute() {
        let (binding, _, adapter) = makeAdapter(activeStack: [.home, .settings, .detail])

        let popCount = adapter.applyPathChange([])

        XCTAssertEqual(popCount, 2)
        XCTAssertEqual(binding.popEventCount, 2)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
    }

    @MainActor
    func testSheetDismissalDispatchesDismissModal() {
        let (binding, _, adapter) = makeAdapter(
            activeStack: [.home],
            modals: [NavModal(stack: [.help], modalPresentation: .sheet)]
        )

        let dismissed = adapter.applyModalPresentationChange(at: 0, isPresented: false)

        XCTAssertTrue(dismissed)
        XCTAssertEqual(binding.dismissModalEventCount, 1)
        XCTAssertTrue(adapter.modals.isEmpty)
    }

    @MainActor
    func testPresentingModalDoesNotDismiss() {
        let (binding, _, adapter) = makeAdapter(
            activeStack: [.home],
            modals: [NavModal(stack: [.help], modalPresentation: .sheet)]
        )

        let dismissed = adapter.applyModalPresentationChange(at: 0, isPresented: true)

        XCTAssertFalse(dismissed)
        XCTAssertEqual(binding.dismissModalEventCount, 0)
        XCTAssertEqual(adapter.modals.count, 1)
    }

    @MainActor
    func testModalSwipeBackPopsInsideModalStack() {
        let (binding, _, adapter) = makeAdapter(
            activeStack: [.home],
            modals: [NavModal(stack: [.help, .detail], modalPresentation: .sheet)]
        )

        let popCount = adapter.applyModalPathChange(at: 0, updatedPath: [])

        XCTAssertEqual(popCount, 1)
        XCTAssertEqual(binding.popEventCount, 1)
        XCTAssertEqual(adapter.navigationState.modals.first?.stack, [.help])
        XCTAssertEqual(adapter.modalRoot(at: 0), .help)
        XCTAssertEqual(adapter.modalPath(at: 0), [])
    }

    @MainActor
    func testMacOSUsesSheetForFullScreenModal() {
        let (_, _, adapter) = makeAdapter(
            activeStack: [.home],
            modals: [NavModal(stack: [.help], modalPresentation: .fullScreen)]
        )

        #if os(macOS)
        XCTAssertEqual(adapter.presentationStyle(at: 0), .sheet)
        #elseif os(iOS)
        XCTAssertEqual(adapter.presentationStyle(at: 0), .fullScreen)
        #endif
    }
}
