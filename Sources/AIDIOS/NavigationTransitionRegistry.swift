import SwiftUI

/// View-level registry for custom SwiftUI transitions by name.
/// Name-only registration in `ClientCoreTransitionRegistry` is
/// unchanged; this registry additionally stores the `AnyTransition`
/// used when a custom transition is rendered.
public struct ClientCoreTransitionViewRegistry {
    private var transitions: [String: AnyTransition] = [:]

    public init() {}

    public mutating func register(
        _ name: String, transition: AnyTransition
    ) {
        transitions[name] = transition
    }

    public func transition(for name: String) -> AnyTransition? {
        transitions[name]
    }

    public func isRegistered(_ name: String) -> Bool {
        transitions[name] != nil
    }

    public var registeredNames: Set<String> {
        Set(transitions.keys)
    }
}

/// Registration of custom transition names. Rendering is supplied later
/// by the view through SwiftUI transitions; this only tracks names.
public struct ClientCoreTransitionRegistry: Sendable, Equatable {
    public private(set) var registeredNames: Set<String>

    public init(registeredNames: Set<String> = []) {
        self.registeredNames = registeredNames
    }

    public mutating func register(_ name: String) {
        registeredNames.insert(name)
    }

    public func isRegistered(_ name: String) -> Bool {
        registeredNames.contains(name)
    }
}

/// Records the last animated sequence id so each resolved transition
/// sequence animates only once. Stale or repeated ids do not animate.
@MainActor
public final class ClientCoreTransitionSequenceTracker {
    public private(set) var lastAnimatedSequenceId: UInt64?

    public init() {}

    public func shouldAnimate(sequenceId: UInt64) -> Bool {
        if let last = lastAnimatedSequenceId, sequenceId <= last {
            return false
        }
        lastAnimatedSequenceId = sequenceId
        return true
    }

    public func reset() {
        lastAnimatedSequenceId = nil
    }
}
