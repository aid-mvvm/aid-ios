// Integration tests covering dispatch, main-thread delivery, and error mapping for the sample binding.
import Combine
import Foundation
import XCTest
import AIDIOS
import SampleClientCoreBindings

@MainActor
final class SampleClientCoreIntegrationTests: XCTestCase {
    private func makeConfig() -> SampleConfig {
        SampleConfig(apiBaseUrl: "https://example.invalid", environment: "test", maxItems: 50)
    }

    @MainActor
    func testSampleAppDispatchUpdatesPublishedSnapshotOnMainThread() throws {
        let app = try SampleApp(config: makeConfig())
        let store = ClientCoreStore(binding: SampleAppBinding(app: app))

        var receivedSnapshots: [AppSnapshot] = []
        var receivedOnMainThread = true
        var cancellables = Set<AnyCancellable>()
        store.$snapshot
            .sink { snapshot in
                if !Thread.isMainThread {
                    receivedOnMainThread = false
                }
                receivedSnapshots.append(snapshot)
            }
            .store(in: &cancellables)

        XCTAssertNoThrow(try store.dispatch(.loadItems))
        XCTAssertTrue(store.state.loading)
        XCTAssertTrue(receivedOnMainThread)
        XCTAssertFalse(receivedSnapshots.isEmpty)

        XCTAssertNoThrow(try store.dispatch(.itemsLoaded(items: [CatalogItem(id: "item-1", title: "First", completed: false)])))
        XCTAssertEqual(store.state.items.count, 1)
        XCTAssertEqual(store.state.items.first?.id, "item-1")
        XCTAssertEqual(store.state.items.first?.title, "First")
        XCTAssertTrue(receivedOnMainThread)
        XCTAssertFalse(receivedSnapshots.isEmpty)
    }

    @MainActor
    func testSampleAppBackgroundDispatchDeliversSnapshotOnMainThread() throws {
        let app = try SampleApp(config: makeConfig())
        let store = ClientCoreStore(binding: SampleAppBinding(app: app))

        let expectation = expectation(description: "Snapshot delivered on main thread")
        var cancellables = Set<AnyCancellable>()
        store.$snapshot
            .dropFirst()
            .sink { snapshot in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(snapshot.state.loading)
                expectation.fulfill()
            }
            .store(in: &cancellables)

        DispatchQueue.global(qos: .userInitiated).async {
            do {
                _ = try app.dispatch(event: .loadItems)
            } catch {
                XCTFail("Background dispatch failed: \(error)")
            }
        }

        wait(for: [expectation], timeout: 5.0)
        XCTAssertTrue(store.state.loading)
    }

    @MainActor
    func testSampleAppEmptyItemIdMapsToClientCoreDomainError() throws {
        let app = try SampleApp(config: makeConfig())
        let store = ClientCoreStore(binding: SampleAppBinding(app: app))

        XCTAssertThrowsError(try store.dispatch(.selectItem(itemId: ""))) { error in
            XCTAssertEqual(error as? ClientCoreError<SampleError>, .domain(.EmptyItemId))
        }
        XCTAssertEqual(store.lastError, .domain(.EmptyItemId))
    }

    @MainActor
    func testSampleAppClosedStoreMapsScreenClosedError() throws {
        let app = try SampleApp(config: makeConfig())
        let store = ClientCoreStore(binding: SampleAppBinding(app: app))

        _ = store.close()
        XCTAssertTrue(store.isClosed)

        XCTAssertThrowsError(try store.dispatch(.loadItems)) { error in
            XCTAssertEqual(error as? ClientCoreError<SampleError>, .domain(.Core(source: .ScreenClosed)))
        }
        XCTAssertEqual(store.lastError, .domain(.Core(source: .ScreenClosed)))
    }
}
