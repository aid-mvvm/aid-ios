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
