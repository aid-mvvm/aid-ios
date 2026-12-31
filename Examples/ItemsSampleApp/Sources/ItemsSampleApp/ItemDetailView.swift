import SwiftUI
import AIDIOS
import SampleClientCoreBindings

@MainActor
public struct ItemDetailView: View {
    private let itemId: String
    @ObservedObject private var store: ClientCoreStore<ItemsAppBinding>
    @ObservedObject private var controller: ItemsSampleController
    private let scrollable: Bool

    public init(itemId: String, controller: ItemsSampleController, scrollable: Bool = true) {
        self.itemId = itemId
        self.controller = controller
        self.store = controller.store
        self.scrollable = scrollable
    }

    public var body: some View {
        content
            .background(AdaptiveColor.background)
    }

    @ViewBuilder
    private var content: some View {
        switch store.state.detail {
        case .idle, .loading:
            ProgressView("Loading item…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .error(let failedId, let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("Unable to load item")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") {
                    _ = try? controller.retryDetail(failedId)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        case .loaded(let item):
            if scrollable {
                ScrollView {
                    loadedDetailContent(item)
                }
            } else {
                loadedDetailContent(item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func loadedDetailContent(_ item: ItemsAppBinding.Item) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
            Text(item.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Divider()
            Text(item.body)
                .font(.body)
                .foregroundStyle(.primary)
            Button("Back to Items") {
                controller.goBack()
            }
        }
        .padding()
    }
}
