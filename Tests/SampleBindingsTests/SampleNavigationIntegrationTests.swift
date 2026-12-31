// Integration tests covering navigation rendering, back navigation, and modal presentation for the sample binding.
import XCTest
import AIDIOS
import SampleClientCoreBindings

extension AppModalEntry: ClientCoreModal {
    public var modalPresentation: ClientCoreModalPresentation {
        switch presentation {
        case .sheet:
            return .sheet
        case .fullScreen:
            return .fullScreen
        }
    }
}

extension AppNavigationState: ClientCoreNavigationState {
    public typealias Route = SampleRoute
    public typealias Modal = AppModalEntry
}

@MainActor
final class SampleNavigationIntegrationTests: XCTestCase {
    private func makeConfig() -> SampleConfig {
        SampleConfig(apiBaseUrl: "https://example.invalid", environment: "test", maxItems: 50)
    }

    private func makeAdapter() throws -> ClientCoreNavigationAdapter<SampleAppBinding, AppNavigationState> {
        let app = try SampleApp(config: makeConfig())
        let store = ClientCoreStore(binding: SampleAppBinding(app: app))
        return ClientCoreNavigationAdapter(
            store: store,
            navigation: { $0.navigation },
            popEvent: .navigate(action: .pop),
            dismissModalEvent: .navigate(action: .dismissModal)
        )
    }

    @MainActor
    func testPushRendersSettingsOnNavigationPath() throws {
        let adapter = try makeAdapter()

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .push(route: .settings))))

        XCTAssertEqual(adapter.rootRoute, .home)
        XCTAssertEqual(adapter.path, [.settings])
        XCTAssertEqual(adapter.navigationState.activeStack, [.home, .settings])
    }

    @MainActor
    func testSwipeBackSendsPopAndRendersHome() throws {
        let adapter = try makeAdapter()

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .push(route: .settings))))
        XCTAssertEqual(adapter.path, [.settings])

        let popCount = adapter.applyPathChange([])

        XCTAssertEqual(popCount, 1)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
        XCTAssertEqual(adapter.path, [])
    }

    @MainActor
    func testPresentSheetRendersModalState() throws {
        let adapter = try makeAdapter()

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .presentModal(route: .helpModal, presentation: .sheet))))

        XCTAssertEqual(adapter.modals.count, 1)
        XCTAssertEqual(adapter.modalRoot(at: 0), .helpModal)
        XCTAssertEqual(adapter.modalPresentation(at: 0), .sheet)
        XCTAssertTrue(adapter.isModalPresented(at: 0))
    }

    @MainActor
    func testSheetDismissalSendsDismissAndClearsModal() throws {
        let adapter = try makeAdapter()

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .presentModal(route: .helpModal, presentation: .sheet))))
        XCTAssertEqual(adapter.modals.count, 1)

        let dismissed = adapter.applyModalPresentationChange(at: 0, isPresented: false)

        XCTAssertTrue(dismissed)
        XCTAssertTrue(adapter.modals.isEmpty)
        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
    }

    @MainActor
    func testPopAfterPushMatchesFixtureNavigation() throws {
        let adapter = try makeAdapter()

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .push(route: .settings))))
        XCTAssertEqual(adapter.navigationState.activeStack, [.home, .settings])

        XCTAssertNoThrow(try adapter.store.dispatch(.navigate(action: .pop)))

        XCTAssertEqual(adapter.navigationState.activeStack, [.home])
        XCTAssertEqual(adapter.path, [])
    }
}
