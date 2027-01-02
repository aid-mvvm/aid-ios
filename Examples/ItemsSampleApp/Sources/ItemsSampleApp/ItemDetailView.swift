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
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("demo.items.detail")
            .modifier(HideNavigationBackButtonModifier())
            .toolbar { detailToolbar }
    }

    private struct HideNavigationBackButtonModifier: ViewModifier {
        func body(content: Content) -> some View {
            #if os(iOS)
            return content.navigationBarBackButtonHidden(true)
            #else
            return content
            #endif
        }
    }

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .topBarLeading) {
            Button {
                controller.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .accessibilityIdentifier("demo.navigation.back")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                try? controller.goHome()
            } label: {
                Label("Home", systemImage: "house")
            }
            .accessibilityIdentifier("demo.navigation.home")
        }
        #else
        ToolbarItem(placement: .automatic) {
            Button {
                controller.goBack()
            } label: {
                Label("Back", systemImage: "chevron.backward")
            }
            .accessibilityIdentifier("demo.navigation.back")
        }
        ToolbarItem(placement: .automatic) {
            Button {
                try? controller.goHome()
            } label: {
                Label("Home", systemImage: "house")
            }
            .accessibilityIdentifier("demo.navigation.home")
        }
        #endif
    }

    private var matchingSummary: ItemSummary? {
        guard case .loaded(let items) = store.state.list else { return nil }
        return items.first { $0.id == itemId }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state.detail {
        case .idle:
            fallbackContent
        case .loading(let loadingId):
            if loadingId == itemId {
                ProgressView("Loading item…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                fallbackContent
            }
        case .error(let failedId, let message):
            if failedId == itemId {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Unable to load item")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Retry") {
                        _ = try? controller.retryDetail(failedId)
                    }
                    .accessibilityIdentifier("demo.items.retry")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                fallbackContent
            }
        case .loaded(let item):
            if item.id == itemId {
                if scrollable {
                    ScrollView {
                        loadedDetailContent(item)
                    }
                } else {
                    loadedDetailContent(item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                fallbackContent
            }
        }
    }

    @ViewBuilder
    private var fallbackContent: some View {
        if let summary = matchingSummary {
            VStack(alignment: .leading, spacing: 16) {
                Text(summary.title)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(summary.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(24)
        } else {
            VStack(spacing: 16) {
                Text("Item unavailable")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("This item could not be loaded.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    @ViewBuilder
    private func loadedDetailContent(_ item: ItemDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(item.title)
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(item.body)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if !scrollable {
                Button("Back to Items") {
                    controller.goBack()
                }
            }
        }
        .padding(24)
    }
}
