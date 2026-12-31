import SwiftUI
import AIDIOS
import SampleClientCoreBindings

@MainActor
public struct ItemDetailView: View {
    private let itemId: String
    @ObservedObject private var store: ClientCoreStore<ItemsAppBinding>
    @ObservedObject private var controller: ItemsSampleController

    public init(itemId: String, controller: ItemsSampleController) {
        self.itemId = itemId
        self.controller = controller
        self.store = controller.store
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
            ScrollView {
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
    }
}
