// Tests for the generic AIDIOS ClientCoreStore wrapper.
// Covers snapshot loading, dispatch, observer delivery, error mapping, and lifecycle behavior.
import Combine
import Foundation
import XCTest
import AIDIOS

enum MockState: Sendable, Equatable {
    case idle
    case loaded(String)
    case failed(String)
}

struct MockSnapshot: ClientCoreSnapshot, Sendable, Equatable {
    var revision: Int
    var state: MockState
    var closed: Bool

    init(revision: Int, state: MockState, closed: Bool = false) {
        self.revision = revision
        self.state = state
        self.closed = closed
    }
}

enum MockEvent: Sendable, Equatable {
    case update(state: MockState, revision: Int)
    case failDomain
    case failUnexpected
    case succeed
}

enum MockOutcome: Sendable, Equatable {
    case success
}

struct MockCancelEffect: Sendable, Equatable {
    let id: Int
}

enum MockDomainError: Error, Sendable, Equatable, LocalizedError {
    case invalidInput(String)
    case notFound

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message):
            return "Mock domain error: \(message)"
        case .notFound:
            return "Mock domain error: not found"
        }
    }
}

struct UnexpectedTestError: Error, Sendable, Equatable {
    let message: String
}

final class MockClientCoreBinding: ClientCoreBinding, @unchecked Sendable {
    typealias Snapshot = MockSnapshot
    typealias Event = MockEvent
    typealias DispatchOutcome = MockOutcome
    typealias ObserverToken = Int
    typealias CancelEffect = MockCancelEffect
    typealias Failure = MockDomainError

    private let lock = NSLock()
    private var currentSnapshot: MockSnapshot
    private var observers: [Int: @Sendable (MockSnapshot) -> Void] = [:]
    private var nextToken = 1
    private var removedTokensStorage: [Int] = []
    private var domainErrorStorage: MockDomainError
    private var unexpectedErrorStorage: UnexpectedTestError
    private var cancelEffectsStorage: [MockCancelEffect]

    init(
        initialSnapshot: MockSnapshot,
        domainError: MockDomainError = .invalidInput("invalid input"),
        unexpectedError: UnexpectedTestError = UnexpectedTestError(message: "unexpected failure"),
        cancelEffects: [MockCancelEffect] = []
    ) {
        self.currentSnapshot = initialSnapshot
        self.domainErrorStorage = domainError
        self.unexpectedErrorStorage = unexpectedError
        self.cancelEffectsStorage = cancelEffects
    }

    var removedTokens: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return removedTokensStorage
    }

    var activeObserverCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return observers.count
    }

    func configureDomainError(_ error: MockDomainError) {
        lock.lock()
        defer { lock.unlock() }
        domainErrorStorage = error
    }

    func configureUnexpectedError(_ error: UnexpectedTestError) {
        lock.lock()
        defer { lock.unlock() }
        unexpectedErrorStorage = error
    }

    func setCancelEffects(_ effects: [MockCancelEffect]) {
        lock.lock()
        defer { lock.unlock() }
        cancelEffectsStorage = effects
    }

    func snapshot() -> MockSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return currentSnapshot
    }

    func dispatch(event: MockEvent) throws -> MockOutcome {
        switch event {
        case .update(let state, let revision):
            let updated = MockSnapshot(revision: revision, state: state, closed: false)
            lock.lock()
            currentSnapshot = updated
            let currentObservers = Array(observers.values)
            lock.unlock()
            for observer in currentObservers {
                observer(updated)
            }
            return .success
        case .succeed:
            return .success
        case .failDomain:
            lock.lock()
            let error = domainErrorStorage
            lock.unlock()
            throw error
        case .failUnexpected:
            lock.lock()
            let error = unexpectedErrorStorage
            lock.unlock()
            throw error
        }
    }

    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (MockSnapshot) -> Void) -> Int {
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
        guard observers.removeValue(forKey: token) != nil else {
            return false
        }
        removedTokensStorage.append(token)
        return true
    }

    func close() -> [MockCancelEffect] {
        lock.lock()
        defer { lock.unlock() }
        currentSnapshot.closed = true
        return cancelEffectsStorage
    }

    func emitSnapshot(_ snapshot: MockSnapshot) {
        lock.lock()
        currentSnapshot = snapshot
        let currentObservers = Array(observers.values)
        lock.unlock()
        for observer in currentObservers {
            observer(snapshot)
        }
    }

    func emitSnapshotFromBackground(_ snapshot: MockSnapshot) {
        DispatchQueue.global(qos: .userInitiated).async {
            self.emitSnapshot(snapshot)
        }
    }
}

private final class SnapshotRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshotsStorage: [MockSnapshot] = []
    private var mainThreadFlagsStorage: [Bool] = []
    var onSnapshot: (@Sendable (MockSnapshot) -> Void)?

    var snapshots: [MockSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return snapshotsStorage
    }

    var mainThreadFlags: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return mainThreadFlagsStorage
    }

    func record(_ snapshot: MockSnapshot) {
        lock.lock()
        snapshotsStorage.append(snapshot)
        mainThreadFlagsStorage.append(Thread.isMainThread)
        let handler = onSnapshot
        lock.unlock()
        handler?(snapshot)
    }
}

final class ClientCoreStoreTests: XCTestCase {
    private func makeBinding(
        initialSnapshot: MockSnapshot = MockSnapshot(revision: 1, state: .idle),
        domainError: MockDomainError = .invalidInput("invalid input"),
        unexpectedError: UnexpectedTestError = UnexpectedTestError(message: "unexpected failure"),
        cancelEffects: [MockCancelEffect] = []
    ) -> MockClientCoreBinding {
        MockClientCoreBinding(
            initialSnapshot: initialSnapshot,
            domainError: domainError,
            unexpectedError: unexpectedError,
            cancelEffects: cancelEffects
        )
    }

    @MainActor
    func testInitialSnapshotIsLoadedFromBinding() {
        let initial = MockSnapshot(revision: 1, state: .loaded("initial"))
        let binding = makeBinding(initialSnapshot: initial)
        let store = ClientCoreStore(binding: binding)

        XCTAssertEqual(store.snapshot, initial)
        XCTAssertEqual(store.state, .loaded("initial"))
        XCTAssertEqual(store.revision, 1)
        XCTAssertFalse(store.isClosed)
        XCTAssertNil(store.lastError)
    }

    @MainActor
    func testDispatchUpdatesPublishedSnapshotOnMainThread() {
        let binding = makeBinding()
        let store = ClientCoreStore(binding: binding)
        let recorder = SnapshotRecorder()
        let expectation = expectation(description: "Published snapshot updates after dispatch")

        recorder.onSnapshot = { snapshot in
            if snapshot.revision == 2 {
                expectation.fulfill()
            }
        }

        var cancellables = Set<AnyCancellable>()
        store.$snapshot
            .sink { snapshot in
                recorder.record(snapshot)
            }
            .store(in: &cancellables)

        let expected = MockSnapshot(revision: 2, state: .loaded("updated"))
        do {
            let outcome = try store.dispatch(.update(state: .loaded("updated"), revision: 2))
            XCTAssertEqual(outcome, .success)
        } catch {
            XCTFail("Dispatch should not throw: \(error)")
        }

        waitForExpectations(timeout: 2.0)
        XCTAssertEqual(store.snapshot, expected)
        XCTAssertEqual(store.state, .loaded("updated"))
        XCTAssertEqual(store.revision, 2)
        XCTAssertEqual(recorder.snapshots.last, expected)
        XCTAssertTrue(recorder.mainThreadFlags.last ?? false)
        XCTAssertTrue(Thread.isMainThread)
    }

    @MainActor
    func testBackgroundObserverNotificationDeliversOnMainThread() {
        let binding = makeBinding()
        let store = ClientCoreStore(binding: binding)
        let recorder = SnapshotRecorder()
        let expectation = expectation(description: "Background snapshot is delivered on the main thread")

        recorder.onSnapshot = { snapshot in
            if snapshot.revision == 2 {
                expectation.fulfill()
            }
        }

        var cancellables = Set<AnyCancellable>()
        store.$snapshot
            .sink { snapshot in
                recorder.record(snapshot)
            }
            .store(in: &cancellables)

        let expected = MockSnapshot(revision: 2, state: .loaded("from background"))
        binding.emitSnapshotFromBackground(expected)

        waitForExpectations(timeout: 2.0)
        XCTAssertEqual(store.snapshot, expected)
        XCTAssertEqual(store.revision, 2)
        XCTAssertEqual(recorder.snapshots.last, expected)
        XCTAssertTrue(recorder.mainThreadFlags.last ?? false)
    }

    @MainActor
    func testOlderRevisionDoesNotOverwriteNewerSnapshot() {
        let binding = makeBinding()
        let store = ClientCoreStore(binding: binding)

        do {
            try store.dispatch(.update(state: .loaded("revision 3"), revision: 3))
        } catch {
            XCTFail("Dispatch should not throw: \(error)")
        }
        XCTAssertEqual(store.revision, 3)

        binding.emitSnapshot(MockSnapshot(revision: 2, state: .loaded("revision 2")))

        XCTAssertEqual(store.revision, 3)
        XCTAssertEqual(store.state, .loaded("revision 3"))
    }

    @MainActor
    func testDispatchMapsDomainErrorAndRecordsLastError() {
        let expectedDomainError = MockDomainError.invalidInput("bad value")
        let binding = makeBinding(domainError: expectedDomainError)
        let store = ClientCoreStore(binding: binding)

        XCTAssertThrowsError(try store.dispatch(.failDomain)) { error in
            XCTAssertEqual(error as? ClientCoreError<MockDomainError>, .domain(expectedDomainError))
        }
        XCTAssertEqual(store.lastError, .domain(expectedDomainError))
        XCTAssertEqual(store.lastError?.domainError, expectedDomainError)
        XCTAssertFalse(store.lastError?.errorDescription?.isEmpty ?? true)
    }

    @MainActor
    func testDispatchMapsUnexpectedErrorToUnmappedClientCoreError() {
        let binding = makeBinding(unexpectedError: UnexpectedTestError(message: "boom"))
        let store = ClientCoreStore(binding: binding)

        XCTAssertThrowsError(try store.dispatch(.failUnexpected)) { error in
            guard let clientCoreError = error as? ClientCoreError<MockDomainError> else {
                XCTFail("Expected ClientCoreError, got \(type(of: error))")
                return
            }
            if case .unmapped = clientCoreError {
                // Expected case.
            } else {
                XCTFail("Expected .unmapped, got \(clientCoreError)")
            }
            XCTAssertNil(clientCoreError.domainError)
        }
        XCTAssertNotNil(store.lastError)
        if case .unmapped = store.lastError {
            // Expected case.
        } else {
            XCTFail("Expected store.lastError to be .unmapped, got \(String(describing: store.lastError))")
        }
        XCTAssertNil(store.lastError?.domainError)
    }

    @MainActor
    func testSuccessfulDispatchAndClearErrorResetLastError() {
        let binding = makeBinding()
        let store = ClientCoreStore(binding: binding)

        XCTAssertThrowsError(try store.dispatch(.failDomain))
        XCTAssertNotNil(store.lastError)

        store.clearError()
        XCTAssertNil(store.lastError)

        XCTAssertThrowsError(try store.dispatch(.failDomain))
        XCTAssertNotNil(store.lastError)

        do {
            try store.dispatch(.update(state: .loaded("recovered"), revision: 2))
        } catch {
            XCTFail("Dispatch should not throw: \(error)")
        }
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.revision, 2)
    }

    @MainActor
    func testCloseCancelsEffectsMarksClosedAndUnregistersObserver() {
        let expectedEffects = [MockCancelEffect(id: 1), MockCancelEffect(id: 2)]
        let binding = makeBinding(cancelEffects: expectedEffects)
        let store = ClientCoreStore(binding: binding)
        XCTAssertEqual(binding.activeObserverCount, 1)

        let cancelled = store.close()

        XCTAssertEqual(cancelled, expectedEffects)
        XCTAssertTrue(store.isClosed)
        XCTAssertTrue(store.snapshot.closed)
        XCTAssertEqual(binding.activeObserverCount, 0)
        XCTAssertEqual(binding.removedTokens.count, 1)
    }

    @MainActor
    func testDeinitUnregistersObserver() {
        let binding = makeBinding()
        var store: ClientCoreStore<MockClientCoreBinding>? = ClientCoreStore(binding: binding)
        XCTAssertNotNil(store)
        XCTAssertEqual(binding.activeObserverCount, 1)

        store = nil

        XCTAssertEqual(binding.activeObserverCount, 0)
        XCTAssertEqual(binding.removedTokens.count, 1)
    }

    @MainActor
    func testPlatformCurrentMatchesHostPlatform() {
        #if os(macOS)
        XCTAssertEqual(AIDIOSPlatform.current, .macOS)
        XCTAssertFalse(AIDIOSPlatform.supportsUIKit)
        #elseif os(iOS)
        XCTAssertEqual(AIDIOSPlatform.current, .iOS)
        XCTAssertTrue(AIDIOSPlatform.supportsUIKit)
        #endif
    }
}
