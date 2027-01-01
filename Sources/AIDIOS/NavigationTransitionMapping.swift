import Foundation

/// What the SwiftUI layer should render for a resolved transition.
public enum ClientCoreNativeTransition: Sendable, Equatable {
    /// Native `NavigationStack` push/pop animation with edge swipe-back.
    case navigationStackDefault
    /// Explicit directional slide in an opt-in container. Always used for
    /// explicit slides, even when the direction matches the native default,
    /// so rendering stays deterministic.
    case slide(direction: ClientCoreSlideDirection)
    /// Crossfade, used for `fade` and for `replace`/`reset`.
    case crossfade
    /// Scale animation.
    case scale
    /// No animation (deep links, restore, disabled animations).
    case none
    /// Zoom fallback: iOS 16/17 has no navigation zoom, and a missing zoom
    /// source also falls back. Rendered as a crossfade.
    case zoomFallback
    /// A registered custom implementation, by name.
    case custom(name: String)
    /// Native modal presentation (sheet / full-screen), not a stack animation.
    case nativePresentation
}

/// Platform-supplied inputs to transition mapping. Pure data only.
public struct ClientCoreTransitionEnvironment: Sendable, Equatable {
    public var reduceMotion: Bool
    public var layoutDirectionIsRTL: Bool
    public var zoomSourceAvailable: Bool
    public var registeredCustomTransitions: Set<String>
    /// Android animator duration scale is 0: use `none` instead of a fade.
    public var animationsDisabled: Bool

    public init(
        reduceMotion: Bool = false,
        layoutDirectionIsRTL: Bool = false,
        zoomSourceAvailable: Bool = true,
        registeredCustomTransitions: Set<String> = [],
        animationsDisabled: Bool = false
    ) {
        self.reduceMotion = reduceMotion
        self.layoutDirectionIsRTL = layoutDirectionIsRTL
        self.zoomSourceAvailable = zoomSourceAvailable
        self.registeredCustomTransitions = registeredCustomTransitions
        self.animationsDisabled = animationsDisabled
    }

    public func isCustomRegistered(_ name: String) -> Bool {
        registeredCustomTransitions.contains(name)
    }
}

/// The native result of mapping a resolved transition.
public struct ClientCoreResolvedNativeTransition: Sendable, Equatable {
    public var transition: ClientCoreNativeTransition
    /// Timing to animate with; `nil` means use the platform default.
    public var timing: ClientCoreTransitionTiming?
    public var sequenceId: UInt64
    public var direction: ClientCoreTransitionDirection
    /// Whether the opt-in custom container is required. `false` for
    /// `navigationStackDefault`, `none`, and `nativePresentation`.
    public var requiresCustomContainer: Bool
    /// The slide direction after RTL mirroring, for `slide` results.
    public var effectiveSlideDirection: ClientCoreSlideDirection?

    public init(
        transition: ClientCoreNativeTransition,
        timing: ClientCoreTransitionTiming?,
        sequenceId: UInt64,
        requiresCustomContainer: Bool,
        effectiveSlideDirection: ClientCoreSlideDirection? = nil,
        direction: ClientCoreTransitionDirection = .forward
    ) {
        self.transition = transition
        self.timing = timing
        self.sequenceId = sequenceId
        self.direction = direction
        self.requiresCustomContainer = requiresCustomContainer
        self.effectiveSlideDirection = effectiveSlideDirection
    }
}

/// Pure mapping from a resolved transition to the native iOS result.
/// Does no FFI and keeps no animation state.
public enum ClientCoreNavigationTransitionMapping {
    public static func map(
        _ resolved: ClientCoreResolvedNavigationTransition,
        environment: ClientCoreTransitionEnvironment
    ) -> ClientCoreResolvedNativeTransition {
        // Deep links and restore are always unanimated.
        if resolved.kind == .deepLink || resolved.kind == .restore {
            return result(.none, timing: nil, resolved: resolved)
        }
        if case .none = resolved.transition {
            return result(.none, timing: nil, resolved: resolved)
        }
        if environment.animationsDisabled {
            return result(.none, timing: nil, resolved: resolved)
        }
        if environment.reduceMotion {
            return result(
                .crossfade,
                timing: reducedMotionTiming(resolved.transition.timing),
                resolved: resolved
            )
        }
        switch resolved.transition {
        case .none:
            return result(.none, timing: nil, resolved: resolved)
        case .platformDefault:
            return mapPlatformDefault(resolved)
        case .slide(let direction, let timing):
            let effective = direction.mirrored(isRTL: environment.layoutDirectionIsRTL)
            return result(
                .slide(direction: effective), timing: timing, resolved: resolved,
                effectiveSlideDirection: effective
            )
        case .fade(let timing):
            return result(.crossfade, timing: timing, resolved: resolved)
        case .scale(let timing):
            return result(.scale, timing: timing, resolved: resolved)
        case .zoom(_, let timing):
            // This package targets iOS 16, which has no navigation zoom;
            // a missing source element also uses the fallback.
            return result(.zoomFallback, timing: timing, resolved: resolved)
        case .custom(let name, let fallback, let timing):
            if environment.isCustomRegistered(name) {
                return result(.custom(name: name), timing: timing, resolved: resolved)
            }
            return mapBuiltIn(
                fallback, kind: resolved.kind, resolved: resolved,
                environment: environment
            )
        }
    }

    private static func mapPlatformDefault(
        _ resolved: ClientCoreResolvedNavigationTransition
    ) -> ClientCoreResolvedNativeTransition {
        switch resolved.kind {
        case .push, .pop, .popToRoot, .popToDepth:
            return result(.navigationStackDefault, timing: nil, resolved: resolved)
        case .presentModal, .dismissModal, .dismissAllModals:
            return result(.nativePresentation, timing: nil, resolved: resolved)
        case .replace, .reset:
            return result(.crossfade, timing: .platformDefault, resolved: resolved)
        case .switchTab, .documentTabSelect:
            return result(.none, timing: nil, resolved: resolved)
        case .documentTabOpen, .documentTabClose, .documentTabReorder:
            return result(.navigationStackDefault, timing: nil, resolved: resolved)
        case .deepLink, .restore:
            return result(.none, timing: nil, resolved: resolved)
        }
    }

    private static func mapBuiltIn(
        _ builtIn: ClientCoreBuiltInTransition,
        kind: ClientCoreNavigationTransitionKind,
        resolved: ClientCoreResolvedNavigationTransition,
        environment: ClientCoreTransitionEnvironment
    ) -> ClientCoreResolvedNativeTransition {
        switch builtIn {
        case .platformDefault: return mapPlatformDefault(resolved)
        case .none: return result(.none, timing: nil, resolved: resolved)
        case .slide(let direction, let timing):
            let effective = direction.mirrored(isRTL: environment.layoutDirectionIsRTL)
            return result(
                .slide(direction: effective), timing: timing, resolved: resolved,
                effectiveSlideDirection: effective
            )
        case .fade(let timing):
            return result(.crossfade, timing: timing, resolved: resolved)
        case .scale(let timing):
            return result(.scale, timing: timing, resolved: resolved)
        case .zoom(_, let timing):
            return result(.zoomFallback, timing: timing, resolved: resolved)
        }
    }

    /// Reduced-motion timing: keep a duration of at most 150 ms as-is;
    /// everything else (including platform default and springs) becomes
    /// 150 ms `easeInOut`.
    public static func reducedMotionTiming(
        _ timing: ClientCoreTransitionTiming?
    ) -> ClientCoreTransitionTiming {
        if case .duration(let durationMs, let easing) = timing, durationMs <= 150 {
            return .duration(durationMs: durationMs, easing: easing)
        }
        return .duration(durationMs: 150, easing: .easeInOut)
    }

    private static func result(
        _ transition: ClientCoreNativeTransition,
        timing: ClientCoreTransitionTiming?,
        resolved: ClientCoreResolvedNavigationTransition,
        effectiveSlideDirection: ClientCoreSlideDirection? = nil
    ) -> ClientCoreResolvedNativeTransition {
        let requiresContainer: Bool
        switch transition {
        case .navigationStackDefault, .none, .nativePresentation:
            requiresContainer = false
        case .slide, .crossfade, .scale, .zoomFallback, .custom:
            requiresContainer = true
        }
        return ClientCoreResolvedNativeTransition(
            transition: transition,
            timing: timing,
            sequenceId: resolved.sequenceId,
            requiresCustomContainer: requiresContainer,
            effectiveSlideDirection: effectiveSlideDirection,
            direction: resolved.direction
        )
    }
}
