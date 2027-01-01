import SwiftUI

@MainActor
public struct ClientCoreNavigationView<StoreBinding: ClientCoreBinding, Navigation: ClientCoreNavigationState, Root: View, Destination: View>: View {
    @ObservedObject private var store: ClientCoreStore<StoreBinding>
    private let adapter: ClientCoreNavigationAdapter<StoreBinding, Navigation>
    private let root: (Navigation.Route) -> Root
    private let destination: (Navigation.Route) -> Destination
    private let transitionViewRegistry: ClientCoreTransitionViewRegistry?

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    public init(store: ClientCoreStore<StoreBinding>, adapter: ClientCoreNavigationAdapter<StoreBinding, Navigation>, root: @escaping (Navigation.Route) -> Root, destination: @escaping (Navigation.Route) -> Destination) {
        self.store = store
        self.adapter = adapter
        self.root = root
        self.destination = destination
        self.transitionViewRegistry = nil
    }

    public init(
        store: ClientCoreStore<StoreBinding>,
        adapter: ClientCoreNavigationAdapter<StoreBinding, Navigation>,
        root: @escaping (Navigation.Route) -> Root,
        destination: @escaping (Navigation.Route) -> Destination,
        transitionViewRegistry: ClientCoreTransitionViewRegistry?
    ) {
        self.store = store
        self.adapter = adapter
        self.root = root
        self.destination = destination
        self.transitionViewRegistry = transitionViewRegistry
    }

    private var transitionEnvironment: ClientCoreTransitionEnvironment {
        ClientCoreTransitionEnvironment(
            reduceMotion: reduceMotion,
            layoutDirectionIsRTL: layoutDirection == .rightToLeft,
            zoomSourceAvailable: true,
            registeredCustomTransitions: [],
            animationsDisabled: false
        )
    }

    public var body: some View {
        let resolved = adapter.resolvedNativeTransition(
            environment: transitionEnvironment
        )
        let shouldAnimate: Bool
        if let resolved {
            _ = resolved
            shouldAnimate = adapter.shouldAnimateResolvedTransition()
        } else {
            shouldAnimate = true
        }
        if resolved?.requiresCustomContainer == true {
            return AnyView(presentingModal(
                ClientCoreNavigationTransitionContainer(
                    stack: adapter.navigationState.activeStack,
                    root: root,
                    destination: destination,
                    resolved: resolved,
                    shouldAnimate: shouldAnimate,
                    viewRegistry: transitionViewRegistry,
                    popAction: popOnce,
                    swipePopAction: popOnce
                )
            ))
        }
        return AnyView(presentingModal(
            NavigationStack(path: Binding<[Navigation.Route]>(get: {
                adapter.path
            }, set: { newValue in
                adapter.applyPathChange(newValue)
            })) {
                if let rootRoute = adapter.rootRoute {
                    root(rootRoute)
                        .navigationDestination(for: Navigation.Route.self) { route in
                            destination(route)
                        }
                } else {
                    EmptyView()
                }
            }
        ))
    }

    private func popOnce() {
        let updatedPath = Array(adapter.path.dropLast())
        adapter.applyPathChange(updatedPath)
    }

    private func presentingModal<Content: View>(_ content: Content, at index: Int = 0) -> AnyView {
        let isPresented = Binding<Bool>(get: {
            adapter.isModalPresented(at: index)
        }, set: { newValue in
            adapter.applyModalPresentationChange(at: index, isPresented: newValue)
        })
        if adapter.presentationStyle(at: index) == .fullScreen {
            #if os(iOS)
            return AnyView(content.fullScreenCover(isPresented: isPresented) {
                ModalView(adapter: adapter, destination: destination, index: index)
            })
            #else
            return AnyView(content.sheet(isPresented: isPresented) {
                ModalView(adapter: adapter, destination: destination, index: index)
            })
            #endif
        } else {
            return AnyView(content.sheet(isPresented: isPresented) {
                ModalView(adapter: adapter, destination: destination, index: index)
            })
        }
    }

    @MainActor
    private struct ModalView: View {
        let adapter: ClientCoreNavigationAdapter<StoreBinding, Navigation>
        let destination: (Navigation.Route) -> Destination
        let index: Int

        var body: some View {
            presentingNextModal(
                NavigationStack(path: Binding<[Navigation.Route]>(get: {
                    adapter.modalPath(at: index)
                }, set: { newValue in
                    adapter.applyModalPathChange(at: index, updatedPath: newValue)
                })) {
                    if let modalRoot = adapter.modalRoot(at: index) {
                        destination(modalRoot)
                            .navigationDestination(for: Navigation.Route.self) { route in
                                destination(route)
                            }
                    } else {
                        EmptyView()
                    }
                }
            )
        }

        private func presentingNextModal<Content: View>(_ content: Content) -> AnyView {
            let nextIndex = index + 1
            let isPresented = Binding<Bool>(get: {
                adapter.isModalPresented(at: nextIndex)
            }, set: { newValue in
                adapter.applyModalPresentationChange(at: nextIndex, isPresented: newValue)
            })
            if adapter.presentationStyle(at: nextIndex) == .fullScreen {
                #if os(iOS)
                return AnyView(content.fullScreenCover(isPresented: isPresented) {
                    ModalView(adapter: adapter, destination: destination, index: nextIndex)
                })
                #else
                return AnyView(content.sheet(isPresented: isPresented) {
                    ModalView(adapter: adapter, destination: destination, index: nextIndex)
                })
                #endif
            } else {
                return AnyView(content.sheet(isPresented: isPresented) {
                    ModalView(adapter: adapter, destination: destination, index: nextIndex)
                })
            }
        }
    }
}
