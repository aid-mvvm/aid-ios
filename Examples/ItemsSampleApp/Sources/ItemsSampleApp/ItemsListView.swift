import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import AIDIOS
import SampleClientCoreBindings

enum AdaptiveColor {
    static var background: Color {
        #if canImport(UIKit)
        return Color(UIColor.systemBackground)
        #elseif canImport(AppKit)
        return Color(NSColor.windowBackgroundColor)
        #else
        return Color.gray.opacity(0.1)
        #endif
    }

    static var card: Color {
        #if canImport(UIKit)
        return Color(UIColor.secondarySystemBackground)
        #elseif canImport(AppKit)
        return Color(NSColor.controlBackgroundColor)
        #else
        return Color.gray.opacity(0.2)
        #endif
    }
}

@MainActor
public struct ItemsListView: View {
    @Environment(\.isClientCoreModal) private var isClientCoreModal
    @ObservedObject private var store: ClientCoreStore<ItemsAppBinding>
    @ObservedObject private var controller: ItemsSampleController
    private let scrollable: Bool

    public init(controller: ItemsSampleController, scrollable: Bool = true) {
        self.controller = controller
        self.store = controller.store
        self.scrollable = scrollable
    }

    public var body: some View {
        VStack(spacing: 0) {
            if controller.demoTour == nil, !isClientCoreModal {
                modeSelector
                Divider()
            }
            content
        }
        .background(AdaptiveColor.background)
        .toolbar {
            if !isClientCoreModal, controller.demoTour != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        _ = try? controller.loadList()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh items")
                    .accessibilityIdentifier("demo.items.refresh")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        _ = try? controller.presentItemsSheet()
                    } label: {
                        Image(systemName: "square.on.square")
                    }
                    .accessibilityLabel("Open items overview")
                    .accessibilityIdentifier("demo.modal.present")
                }
            }
        }
    }

    private var modeSelector: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                modeButton(title: "Success", mode: .success)
                modeButton(title: "Empty", mode: .empty)
                modeButton(title: "Error", mode: .error)
            }
            HStack(spacing: 12) {
                Button("Reload") {
                    _ = try? controller.loadList()
                }
                Button("Deep Link") {
                    if let url = URL(string: "aid://items/detail?id=item-2") {
                        _ = try? controller.openDeepLink(url)
                    }
                }
            }
        }
        .padding()
    }

    private func modeButton(title: String, mode: SampleTransportMode) -> some View {
        Button(title) {
            controller.mode = mode
            _ = try? controller.loadList()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(controller.mode == mode ? AdaptiveColor.card : Color.clear)
        .foregroundStyle(.primary)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var content: some View {
        switch store.state.list {
        case .idle, .loading:
            ProgressView("Loading items…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("demo.items.list")
        case .empty:
            VStack(spacing: 16) {
                Image(systemName: "tray")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("No items")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("There are no items to show right now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Reload") {
                    _ = try? controller.loadList()
                }
                .accessibilityIdentifier("demo.items.retry")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("demo.items.list")
        case .error(let message):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Unable to load items")
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") {
                    _ = try? controller.loadList()
                }
                .accessibilityIdentifier("demo.items.retry")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("demo.items.list")
        case .loaded(let items):
            if scrollable {
                ScrollView {
                    loadedItemsContent(items)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("demo.items.list")
            } else {
                loadedItemsContent(items)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("demo.items.list")
            }
        }
    }

    @ViewBuilder
    private func loadedItemsContent(_ items: [ItemSummary]) -> some View {
        VStack(spacing: 16) {
            ForEach(items, id: \.id) { item in
                Button {
                    _ = try? controller.openItem(item.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(item.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AdaptiveColor.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("demo.items.item.\(item.id)")
            }
        }
        .padding(16)
    }
}
