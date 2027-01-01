import Foundation

/// Direction of a slide transition, as resolved by the Rust router.
public enum ClientCoreSlideDirection: String, Sendable, Equatable, Decodable {
    case leading
    case trailing
    case up
    case down

    private enum KindKey: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: KindKey.self),
           let raw = try? container.decode(String.self, forKey: .kind),
           let value = Self(rawValue: raw) {
            self = value
            return
        }
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown slide direction: \(raw)"
                )
            )
        }
        self = value
    }

    /// The direction rendered under the current layout direction.
    /// `leading` and `trailing` mirror in RTL; `up` and `down` never do.
    public func mirrored(isRTL: Bool) -> Self {
        guard isRTL else { return self }
        switch self {
        case .leading: return .trailing
        case .trailing: return .leading
        case .up, .down: return self
        }
    }
}

/// Easing curve for a duration-based transition timing.
public enum ClientCoreTransitionEasing: String, Sendable, Equatable, Decodable {
    case linear
    case easeIn = "ease_in"
    case easeOut = "ease_out"
    case easeInOut = "ease_in_out"

    private enum KindKey: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: KindKey.self),
           let raw = try? container.decode(String.self, forKey: .kind),
           let value = Self(rawValue: raw) {
            self = value
            return
        }
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown transition easing: \(raw)"
                )
            )
        }
        self = value
    }
}

/// Timing for a transition: platform-chosen, a fixed duration, or a spring.
public enum ClientCoreTransitionTiming: Sendable, Equatable, Decodable {
    case platformDefault
    case duration(durationMs: Int, easing: ClientCoreTransitionEasing)
    case spring(responseMs: Int, dampingRatioBps: Int)

    private enum CodingKeys: String, CodingKey {
        case kind
        case durationMs = "duration_ms"
        case easing
        case responseMs = "response_ms"
        case dampingRatioBps = "damping_ratio_bps"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "platform_default":
            self = .platformDefault
        case "duration":
            self = .duration(
                durationMs: try container.decode(Int.self, forKey: .durationMs),
                easing: try container.decode(ClientCoreTransitionEasing.self, forKey: .easing)
            )
        case "spring":
            self = .spring(
                responseMs: try container.decode(Int.self, forKey: .responseMs),
                dampingRatioBps: try container.decode(Int.self, forKey: .dampingRatioBps)
            )
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container,
                debugDescription: "Unknown transition timing kind: \(other)"
            )
        }
    }
}

/// A built-in transition. `custom` transitions always declare one of these
/// as their fallback, so this type has no `custom` case.
public enum ClientCoreBuiltInTransition: Sendable, Equatable, Decodable {
    case platformDefault
    case none
    case slide(direction: ClientCoreSlideDirection, timing: ClientCoreTransitionTiming)
    case fade(timing: ClientCoreTransitionTiming)
    case scale(timing: ClientCoreTransitionTiming)
    case zoom(elementKey: String, timing: ClientCoreTransitionTiming)

    private enum CodingKeys: String, CodingKey {
        case kind
        case direction
        case timing
        case elementKey = "element_key"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let timing = try container.decodeIfPresent(
            ClientCoreTransitionTiming.self, forKey: .timing
        ) ?? .platformDefault
        switch try container.decode(String.self, forKey: .kind) {
        case "platform_default": self = .platformDefault
        case "none": self = .none
        case "slide":
            self = .slide(
                direction: try container.decode(ClientCoreSlideDirection.self, forKey: .direction),
                timing: timing
            )
        case "fade": self = .fade(timing: timing)
        case "scale": self = .scale(timing: timing)
        case "zoom":
            self = .zoom(
                elementKey: try container.decode(String.self, forKey: .elementKey),
                timing: timing
            )
        case let other:
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container,
                debugDescription: "Unknown built-in transition kind: \(other)"
            )
        }
    }

    /// The timing carried by this transition, if it has one.
    public var timing: ClientCoreTransitionTiming? {
        switch self {
        case .platformDefault, .none: return nil
        case .slide(_, let timing), .fade(let timing), .scale(let timing),
             .zoom(_, let timing):
            return timing
        }
    }
}

/// A navigation transition, including named custom transitions.
public enum ClientCoreNavigationTransition: Sendable, Equatable, Decodable {
    case platformDefault
    case none
    case slide(direction: ClientCoreSlideDirection, timing: ClientCoreTransitionTiming)
    case fade(timing: ClientCoreTransitionTiming)
    case scale(timing: ClientCoreTransitionTiming)
    case zoom(elementKey: String, timing: ClientCoreTransitionTiming)
    case custom(
        name: String, fallback: ClientCoreBuiltInTransition,
        timing: ClientCoreTransitionTiming
    )

    private enum CodingKeys: String, CodingKey {
        case kind
        case name
        case fallback
        case timing
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(String.self, forKey: .kind) == "custom" {
            let timing = try container.decodeIfPresent(
                ClientCoreTransitionTiming.self, forKey: .timing
            ) ?? .platformDefault
            self = .custom(
                name: try container.decode(String.self, forKey: .name),
                fallback: try container.decode(ClientCoreBuiltInTransition.self, forKey: .fallback),
                timing: timing
            )
            return
        }
        // Re-decode the same JSON as a built-in transition.
        let builtIn = try ClientCoreBuiltInTransition(from: decoder)
        switch builtIn {
        case .platformDefault: self = .platformDefault
        case .none: self = .none
        case .slide(let direction, let timing): self = .slide(direction: direction, timing: timing)
        case .fade(let timing): self = .fade(timing: timing)
        case .scale(let timing): self = .scale(timing: timing)
        case .zoom(let elementKey, let timing):
            self = .zoom(elementKey: elementKey, timing: timing)
        }
    }

    /// The timing carried by this transition, if it has one.
    public var timing: ClientCoreTransitionTiming? {
        switch self {
        case .platformDefault, .none: return nil
        case .slide(_, let timing), .fade(let timing), .scale(let timing),
             .zoom(_, let timing), .custom(_, _, let timing):
            return timing
        }
    }

    /// The built-in view of this transition, or `nil` for `custom`.
    public var builtIn: ClientCoreBuiltInTransition? {
        switch self {
        case .custom: return nil
        case .platformDefault: return .platformDefault
        case .none: return .none
        case .slide(let direction, let timing):
            return .slide(direction: direction, timing: timing)
        case .fade(let timing): return .fade(timing: timing)
        case .scale(let timing): return .scale(timing: timing)
        case .zoom(let elementKey, let timing):
            return .zoom(elementKey: elementKey, timing: timing)
        }
    }
}

/// Direction of a resolved navigation change, relative to the stack.
public enum ClientCoreTransitionDirection: String, Sendable, Equatable, Decodable {
    case forward
    case reverse
    case neutral

    private enum KindKey: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: KindKey.self),
           let raw = try? container.decode(String.self, forKey: .kind),
           let value = Self(rawValue: raw) {
            self = value
            return
        }
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown transition direction: \(raw)"
                )
            )
        }
        self = value
    }
}

/// The kind of navigation change a resolved transition describes.
public enum ClientCoreNavigationTransitionKind: String, Sendable, Equatable, Decodable {
    case push
    case pop
    case popToRoot = "pop_to_root"
    case popToDepth = "pop_to_depth"
    case replace
    case reset
    case presentModal = "present_modal"
    case dismissModal = "dismiss_modal"
    case dismissAllModals = "dismiss_all_modals"
    case switchTab = "switch_tab"
    case documentTabOpen = "document_tab_open"
    case documentTabClose = "document_tab_close"
    case documentTabReorder = "document_tab_reorder"
    case documentTabSelect = "document_tab_select"
    case deepLink = "deep_link"
    case restore

    private enum KindKey: String, CodingKey { case kind }

    public init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: KindKey.self),
           let raw = try? container.decode(String.self, forKey: .kind),
           let value = Self(rawValue: raw) {
            self = value
            return
        }
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown transition kind: \(raw)"
                )
            )
        }
        self = value
    }
}

/// A transition resolved by the Rust router for one navigation change.
/// `sequenceId` is monotonic, starting at 1; the latest id wins.
public struct ClientCoreResolvedNavigationTransition: Sendable, Equatable, Decodable {
    public var sequenceId: UInt64
    public var kind: ClientCoreNavigationTransitionKind
    public var transition: ClientCoreNavigationTransition
    public var direction: ClientCoreTransitionDirection

    public init(
        sequenceId: UInt64,
        kind: ClientCoreNavigationTransitionKind,
        transition: ClientCoreNavigationTransition,
        direction: ClientCoreTransitionDirection
    ) {
        self.sequenceId = sequenceId
        self.kind = kind
        self.transition = transition
        self.direction = direction
    }

    private enum CodingKeys: String, CodingKey {
        case sequenceId = "sequence_id"
        case kind
        case transition
        case direction
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sequenceId = try container.decode(UInt64.self, forKey: .sequenceId)
        self.kind = try container.decode(
            ClientCoreNavigationTransitionKind.self, forKey: .kind
        )
        self.transition = try container.decode(
            ClientCoreNavigationTransition.self, forKey: .transition
        )
        self.direction = try container.decode(
            ClientCoreTransitionDirection.self, forKey: .direction
        )
    }
}
