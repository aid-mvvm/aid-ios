import SwiftUI
import AIDIOS
import SampleClientCoreBindings

@MainActor
public struct ItemsRootView: View {
    @ObservedObject private var controller: ItemsSampleController

    public init(controller: ItemsSampleController) {
        self.controller = controller
    }

    @ViewBuilder
    private func routeView(for route: ItemsRoute) -> some View {
        switch route {
        case .list:
            ItemsListView(controller: controller)
        case .detail(let itemId):
            ItemDetailView(itemId: itemId, controller: controller)
        }
    }

    public var body: some View {
        ClientCoreNavigationView(
            store: controller.store,
            adapter: controller.adapter,
            root: { routeView(for: $0) },
            destination: { routeView(for: $0) }
        )
        .onOpenURL { url in
            _ = try? controller.openDeepLink(url)
        }
        .task {
            if controller.store.state.list == .idle {
                _ = try? controller.loadList()
            }
        }
    }
}

@MainActor
public struct ItemsScreenPreviewFrame<Content: View>: View {
    private let title: String
    private let showBack: Bool
    private let content: () -> Content

    public init(title: String, showBack: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.showBack = showBack
        self.content = content
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                if showBack {
                    Text("< Items")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                if showBack {
                    Text("< Items")
                        .font(.subheadline)
                        .foregroundStyle(.clear)
                }
            }
            .padding()
            Divider()
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 390, height: 844)
        .background(AdaptiveColor.background)
    }
}
