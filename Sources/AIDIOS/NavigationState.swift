public enum ClientCoreModalPresentation: String, Sendable, Equatable {
    case sheet
    case fullScreen
}

public protocol ClientCoreModal: Sendable, Equatable {
    associatedtype Route: Hashable & Sendable

    var stack: [Route] { get }
    var modalPresentation: ClientCoreModalPresentation { get }
}

public protocol ClientCoreNavigationState: Sendable, Equatable {
    associatedtype Route: Hashable & Sendable
    associatedtype Modal: ClientCoreModal where Modal.Route == Route

    var activeStack: [Route] { get }
    var modals: [Modal] { get }
    var resolvedTransition: ClientCoreResolvedNavigationTransition? { get }
}

extension ClientCoreNavigationState {
    public var resolvedTransition: ClientCoreResolvedNavigationTransition? {
        nil
    }
}

public enum NavigationPathDiff {
    public static func root<Route>(of stack: [Route]) -> Route? {
        stack.first
    }

    public static func path<Route>(of stack: [Route]) -> [Route] {
        Array(stack.dropFirst())
    }

    public static func popCount<Route: Equatable>(renderedPath: [Route], updatedPath: [Route]) -> Int? {
        if updatedPath == renderedPath {
            return nil
        }
        guard updatedPath.count < renderedPath.count else {
            return nil
        }
        guard Array(renderedPath.prefix(updatedPath.count)) == updatedPath else {
            return nil
        }
        return renderedPath.count - updatedPath.count
    }
}
