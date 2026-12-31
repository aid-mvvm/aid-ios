import Combine
import Foundation
import AIDIOS
import SampleClientCoreBindings

@MainActor
public final class ItemsSampleController: ObservableObject {
    public let store: ClientCoreStore<ItemsAppBinding>
    public let adapter: ClientCoreNavigationAdapter<ItemsAppBinding, ItemsNavigationState>
    private let binding: ItemsAppBinding
    private let transport: BundledSampleTransport

    @Published public var mode: SampleTransportMode = .success
    @Published public var lastTransportMessage: String?

    public init(
        config: SampleConfig = SampleConfig(apiBaseUrl: "https://example.invalid", environment: "sample", maxItems: 50),
        transport: BundledSampleTransport = BundledSampleTransport(),
        mode: SampleTransportMode = .success
    ) throws {
        let app = try ItemsApp(config: config)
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
            dismissModalEvent: .navigate(action: .dismissModal)
        )
    }

    public func loadList(executeEffects: Bool = true) throws {
        let outcome = try store.dispatch(.loadList)
        if executeEffects {
            self.executeEffects(outcome.effects)
        }
    }

    public func openItem(_ itemId: String, executeEffects: Bool = true) throws {
        let outcome = try store.dispatch(.openItem(itemId: itemId))
        if executeEffects {
            self.executeEffects(outcome.effects)
        }
    }

    public func retryDetail(_ itemId: String, executeEffects: Bool = true) throws {
        let outcome = try store.dispatch(.loadDetail(itemId: itemId))
        if executeEffects {
            self.executeEffects(outcome.effects)
        }
    }

    public func goBack() {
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
        let outcome = try store.dispatch(.openDeepLink(url: normalizedURL))
        if executeEffects {
            self.executeEffects(outcome.effects)
        }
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
}
