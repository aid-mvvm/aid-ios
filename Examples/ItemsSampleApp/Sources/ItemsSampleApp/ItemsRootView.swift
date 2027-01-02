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
        ModalAwareRouteView(route: route, controller: controller)
    }

    @MainActor
    private struct ModalAwareRouteView: View {
        @Environment(\.isClientCoreModal) private var isClientCoreModal
        let route: ItemsRoute
        let controller: ItemsSampleController

        private var listContent: some View {
            #if os(iOS)
            return ItemsListView(controller: controller)
                .navigationTitle("Items")
                .navigationBarTitleDisplayMode(.inline)
            #else
            return ItemsListView(controller: controller)
                .navigationTitle("Items")
            #endif
        }

        private func detailContent(itemId: String) -> some View {
            #if os(iOS)
            return ItemDetailView(itemId: itemId, controller: controller)
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
            #else
            return ItemDetailView(itemId: itemId, controller: controller)
                .navigationTitle("")
            #endif
        }

        var body: some View {
            let content: AnyView = {
                switch route {
                case .list:
                    AnyView(listContent)
                case .detail(let itemId):
                    AnyView(detailContent(itemId: itemId))
                }
            }()
            if isClientCoreModal {
                content
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("demo.modal")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                _ = try? controller.dismissSheet()
                            }
                            .accessibilityIdentifier("demo.modal.dismiss")
                        }
                    }
            } else {
                content
            }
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
            if let demoTour = controller.demoTour {
                demoTour.logDeepLinkReceived(url.absoluteString)
                do {
                    try controller.openDeepLink(url)
                    demoTour.logDeepLinkHandled(url.absoluteString)
                } catch {
                    demoTour.logDeepLinkFailed(url.absoluteString, error: error)
                }
            } else {
                _ = try? controller.openDeepLink(url)
            }
        }
        .task {
            if controller.demoTour == nil, controller.store.state.list == .idle {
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
