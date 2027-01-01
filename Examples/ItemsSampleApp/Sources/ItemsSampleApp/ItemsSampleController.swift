import Combine
import Foundation
import AIDIOS
import SampleClientCoreBindings

@MainActor
public final class ItemsSampleController: ObservableObject {
    public let store: ClientCoreStore<ItemsAppBinding>
    public let adapter: ClientCoreNavigationAdapter<ItemsAppBinding, ItemsNavigationState>
    internal let binding: ItemsAppBinding
    private let transport: BundledSampleTransport

    @Published public var mode: SampleTransportMode = .success
    @Published public var lastTransportMessage: String?
    public private(set) var demoTour: DemoTourSession?

    public init(
        config: SampleConfig = SampleConfig(apiBaseUrl: "https://example.invalid", environment: "sample", maxItems: 50),
        transport: BundledSampleTransport = BundledSampleTransport(),
        mode: SampleTransportMode = .success,
        demoTourData: Data? = nil
    ) throws {
        let effectiveConfig: SampleConfig
        if let demoTourData {
            effectiveConfig = try DemoTourSession.config(from: demoTourData)
        } else {
            effectiveConfig = config
        }
        let app = try ItemsApp(config: effectiveConfig)
        let binding = ItemsAppBinding(app: app)
        let store = ClientCoreStore(binding: binding)
        self.binding = binding
        self.transport = transport
        self.store = store
        self.mode = mode
        self.lastTransportMessage = nil
        self.adapter = ClientCoreNavigationAdapter(
            store: store,
            navigation: { $0.navigation },
            popEvent: .navigate(action: .pop),
            dismissModalEvent: .navigate(action: .dismissModal),
            parentRoot: { navigation in
                switch navigation.activeStack.first {
                case .detail:
                    return .list
                default:
                    return nil
                }
            },
            parentRootEvent: .selectTab(tabId: TabId(value: "home"))
        )
        if let demoTourData {
            let session = try DemoTourSession(data: demoTourData)
            self.demoTour = session
            session.controller = self
        } else {
            self.demoTour = nil
        }
    }

    private func performUserAction(_ event: ItemsEvent, executeEffects: Bool = true) throws {
        if let demoTour {
            try demoTour.performUIEvent(event)
            return
        }
        let outcome = try store.dispatch(event)
        if executeEffects {
            self.executeEffects(outcome.effects)
        }
    }

    public func loadList(executeEffects: Bool = true) throws {
        try performUserAction(.loadList, executeEffects: executeEffects)
    }

    public func openItem(_ itemId: String, executeEffects: Bool = true) throws {
        try performUserAction(.openItem(itemId: itemId), executeEffects: executeEffects)
    }

    public func retryDetail(_ itemId: String, executeEffects: Bool = true) throws {
        try performUserAction(.loadDetail(itemId: itemId), executeEffects: executeEffects)
    }

    public func goHome() throws {
        try performUserAction(.selectTab(tabId: TabId(value: "home")))
    }

    public func presentItemsSheet() throws {
        try performUserAction(.navigate(action: .presentModal(route: .list, presentation: .sheet)))
    }

    public func dismissSheet() throws {
        try performUserAction(.navigate(action: .dismissModal))
    }

    public func goBack() {
        if let demoTour {
            _ = try? demoTour.performUIEvent(.back)
            return
        }
        if adapter.modals.isEmpty && adapter.navigationState.activeStack.count == 1 {
            switch adapter.navigationState.activeStack.first {
            case .detail:
                _ = try? store.dispatch(.selectTab(tabId: TabId(value: "home")))
                return
            default:
                break
            }
        }
        _ = try? store.dispatch(.back)
    }

    public func openDeepLink(_ url: URL, executeEffects: Bool = true) throws {
        let normalizedURL: String
        if url.scheme == "aid", url.host == "items" {
            var built = "https://example.com/items" + url.path
            if let query = url.query, !query.isEmpty {
                built += "?" + query
            }
            normalizedURL = built
        } else {
            normalizedURL = url.absoluteString
        }
        try performUserAction(.openDeepLink(url: normalizedURL), executeEffects: executeEffects)
    }

    public func executeEffects(_ effects: [ItemsEffect]) {
        for effect in effects {
            switch effect {
            case .fetchList(let effectId, let request):
                let response = transport.execute(request, mode: mode)
                if response.status >= 200 && response.status < 300 {
                    _ = try? binding.submitApiResponse(effectId: effectId, response: response)
                    store.refreshSnapshot()
                } else {
                    let message = "Unable to load items (HTTP \(response.status))."
                    lastTransportMessage = message
                    _ = try? binding.submitEffectResult(effectId: effectId, event: .listLoadFailed(message: message))
                    store.refreshSnapshot()
                }
            case .fetchDetail(let effectId, let itemId, let request):
                let response = transport.execute(request, mode: mode)
                if response.status >= 200 && response.status < 300 {
                    _ = try? binding.submitApiResponse(effectId: effectId, response: response)
                    store.refreshSnapshot()
                } else {
                    let message = "Unable to load item (HTTP \(response.status))."
                    lastTransportMessage = message
                    _ = try? binding.submitEffectResult(effectId: effectId, event: .detailLoadFailed(itemId: itemId, message: message))
                    store.refreshSnapshot()
                }
            }
        }
    }

    public func close() -> [SampleClientCoreBindings.CancelEffect] {
        store.close()
    }

    public static func makeDemoTour() throws -> ItemsSampleController {
        guard let url = Bundle.main.url(forResource: "demo_tour", withExtension: "json") else {
            throw DemoTourError.invalid("demo_tour.json not found in main bundle")
        }
        let data = try Data(contentsOf: url)
        let controller = try ItemsSampleController(demoTourData: data)
        guard let controlDir = ProcessInfo.processInfo.environment["AID_DEMO_CONTROL_DIR"], !controlDir.isEmpty else {
            throw DemoTourError.invalid("Demo mode requires AID_DEMO_CONTROL_DIR to be set")
        }
        controller.demoTour?.startControl(directory: URL(fileURLWithPath: controlDir))
        return controller
    }
}
