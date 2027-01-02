import Combine
import Foundation

@MainActor
public final class ClientCoreNavigationAdapter<StoreBinding: ClientCoreBinding, Navigation: ClientCoreNavigationState>: ObservableObject {
    private let store: ClientCoreStore<StoreBinding>
    private let navigation: (StoreBinding.Snapshot.State) -> Navigation
    private let popEvent: StoreBinding.Event
    private let dismissModalEvent: StoreBinding.Event
    private let parentRoot: ((Navigation) -> Navigation.Route?)?
    private let parentRootEvent: StoreBinding.Event?
    public var transitionRegistry: ClientCoreTransitionRegistry?
    public let transitionSequenceTracker = ClientCoreTransitionSequenceTracker()

    public init(store: ClientCoreStore<StoreBinding>, navigation: @escaping (StoreBinding.Snapshot.State) -> Navigation, popEvent: StoreBinding.Event, dismissModalEvent: StoreBinding.Event, parentRoot: ((Navigation) -> Navigation.Route?)? = nil, parentRootEvent: StoreBinding.Event? = nil) {
        self.store = store
        self.navigation = navigation
        self.popEvent = popEvent
        self.dismissModalEvent = dismissModalEvent
        self.parentRoot = parentRoot
        self.parentRootEvent = parentRootEvent
    }

    public init(
        store: ClientCoreStore<StoreBinding>,
        navigation: @escaping (StoreBinding.Snapshot.State) -> Navigation,
        popEvent: StoreBinding.Event,
        dismissModalEvent: StoreBinding.Event,
        transitionRegistry: ClientCoreTransitionRegistry?
    ) {
        self.store = store
        self.navigation = navigation
        self.popEvent = popEvent
        self.dismissModalEvent = dismissModalEvent
        self.parentRoot = nil
        self.parentRootEvent = nil
        self.transitionRegistry = transitionRegistry
    }

    public var navigationState: Navigation {
        navigation(store.state)
    }

    private var displayedStack: [Navigation.Route] {
        if let parentRoot = parentRoot, let parentRoute = parentRoot(navigationState), !navigationState.activeStack.isEmpty {
            return [parentRoute] + navigationState.activeStack
        }
        return navigationState.activeStack
    }

    public var resolvedTransition: ClientCoreResolvedNavigationTransition? {
        navigationState.resolvedTransition
    }

    public func resolvedNativeTransition(
        environment: ClientCoreTransitionEnvironment
    ) -> ClientCoreResolvedNativeTransition? {
        guard let resolved = resolvedTransition else {
            return nil
        }
        var environment = environment
        if let registry = transitionRegistry {
            environment.registeredCustomTransitions
                .formUnion(registry.registeredNames)
        }
        return ClientCoreNavigationTransitionMapping.map(
            resolved, environment: environment
        )
    }

    public func shouldAnimateResolvedTransition() -> Bool {
        guard let resolved = resolvedTransition else {
            return false
        }
        return transitionSequenceTracker.shouldAnimate(
            sequenceId: resolved.sequenceId
        )
    }

    public var rootRoute: Navigation.Route? {
        NavigationPathDiff.root(of: displayedStack)
    }

    public var path: [Navigation.Route] {
        NavigationPathDiff.path(of: displayedStack)
    }

    public var modals: [Navigation.Modal] {
        navigationState.modals
    }

    @discardableResult
    public func applyPathChange(_ updatedPath: [Navigation.Route]) -> Int {
        guard let popCount = NavigationPathDiff.popCount(
            renderedPath: path, updatedPath: updatedPath
        ), popCount > 0 else {
            return 0
        }
        for _ in 0..<popCount {
            if let parentRoot = parentRoot {
                let parentRoute = parentRoot(navigationState)
                if parentRoute != nil && navigationState.activeStack.count == 1 {
                    guard let parentRootEvent = parentRootEvent else {
                        _ = try? store.dispatch(popEvent)
                        break
                    }
                    do {
                        try store.dispatch(parentRootEvent)
                    } catch {
                        break
                    }
                    continue
                }
            }
            _ = try? store.dispatch(popEvent)
        }
        return popCount
    }

    public func modalRoot(at index: Int) -> Navigation.Route? {
        guard modals.indices.contains(index) else {
            return nil
        }
        return NavigationPathDiff.root(of: modals[index].stack)
    }

    public func modalPath(at index: Int) -> [Navigation.Route] {
        guard modals.indices.contains(index) else {
            return []
        }
        return NavigationPathDiff.path(of: modals[index].stack)
    }

    public func modalPresentation(at index: Int) -> ClientCoreModalPresentation? {
        guard modals.indices.contains(index) else {
            return nil
        }
        return modals[index].modalPresentation
    }

    @discardableResult
    public func applyModalPathChange(at index: Int, updatedPath: [Navigation.Route]) -> Int {
        guard index == modals.count - 1 else {
            return 0
        }
        guard let popCount = NavigationPathDiff.popCount(renderedPath: modalPath(at: index), updatedPath: updatedPath), popCount > 0 else {
            return 0
        }
        for _ in 0..<popCount {
            _ = try? store.dispatch(popEvent)
        }
        return popCount
    }

    public func isModalPresented(at index: Int) -> Bool {
        modals.count > index
    }

    @discardableResult
    public func applyModalPresentationChange(at index: Int, isPresented: Bool) -> Bool {
        guard !isPresented, index == modals.count - 1, isModalPresented(at: index) else {
            return false
        }
        _ = try? store.dispatch(dismissModalEvent)
        return true
    }

    public func presentationStyle(at index: Int) -> ClientCoreModalPresentation {
        #if os(macOS)
        return .sheet
        #else
        return modalPresentation(at: index) ?? .sheet
        #endif
    }
}
