import SwiftUI


/// Pure helpers converting resolved transitions to SwiftUI values.
/// Kept separate from rendering so they can be unit tested.
public enum ClientCoreTransitionAnimationConverter {
    public static let defaultDuration: Double = 0.35

    public static func durationSeconds(
        for timing: ClientCoreTransitionTiming?
    ) -> Double {
        switch timing {
        case .none, .platformDefault:
            return defaultDuration
        case .duration(let durationMs, _):
            return Double(durationMs) / 1000.0
        case .spring(let responseMs, _):
            return Double(responseMs) / 1000.0
        }
    }

    public static func animation(
        for timing: ClientCoreTransitionTiming?
    ) -> Animation {
        switch timing {
        case .none, .platformDefault:
            return .easeInOut(duration: defaultDuration)
        case .duration(let durationMs, let easing):
            let seconds = Double(durationMs) / 1000.0
            switch easing {
            case .linear:
                return .linear(duration: seconds)
            case .easeIn:
                return .easeIn(duration: seconds)
            case .easeOut:
                return .easeOut(duration: seconds)
            case .easeInOut:
                return .easeInOut(duration: seconds)
            }
        case .spring(let responseMs, let dampingRatioBps):
            return .spring(
                response: Double(responseMs) / 1000.0,
                dampingFraction: Double(dampingRatioBps) / 10000.0
            )
        }
    }

    public static func edge(
        for direction: ClientCoreSlideDirection
    ) -> Edge {
        switch direction {
        case .leading: return .leading
        case .trailing: return .trailing
        case .up: return .top
        case .down: return .bottom
        }
    }

    public static func opposite(_ edge: Edge) -> Edge {
        switch edge {
        case .leading: return .trailing
        case .trailing: return .leading
        case .top: return .bottom
        case .bottom: return .top
        @unknown default: return .trailing
        }
    }

    public static func insertionEdge(
        direction: ClientCoreSlideDirection,
        isReverse: Bool
    ) -> Edge {
        let base = edge(for: direction)
        return isReverse ? opposite(base) : base
    }

    public static func removalEdge(
        direction: ClientCoreSlideDirection,
        isReverse: Bool
    ) -> Edge {
        opposite(insertionEdge(direction: direction, isReverse: isReverse))
    }

    public static func transition(
        for native: ClientCoreNativeTransition,
        direction: ClientCoreTransitionDirection,
        timing: ClientCoreTransitionTiming?,
        viewRegistry: ClientCoreTransitionViewRegistry?
    ) -> AnyTransition {
        switch native {
        case .navigationStackDefault, .nativePresentation, .none:
            return .identity
        case .slide(let slideDirection):
            let isReverse = direction == .reverse
            return .asymmetric(
                insertion: .move(
                    edge: insertionEdge(
                        direction: slideDirection, isReverse: isReverse
                    )
                ),
                removal: .move(
                    edge: removalEdge(
                        direction: slideDirection, isReverse: isReverse
                    )
                )
            )
        case .crossfade, .zoomFallback:
            return .opacity
        case .scale:
            return .scale(scale: 0.9).combined(with: .opacity)
        case .custom(let name):
            if let registered = viewRegistry?.transition(for: name) {
                return registered
            }
            return .opacity
        }
    }
}

/// Opt-in container rendering only the current top route of the
/// router stack. The router remains the source of truth; this
/// view never keeps its own stack.
@MainActor
public struct ClientCoreNavigationTransitionContainer<
    Route: Hashable & Sendable, Root: View, Destination: View
>: View {
    public let stack: [Route]
    public let root: (Route) -> Root
    public let destination: (Route) -> Destination
    public let resolved: ClientCoreResolvedNativeTransition?
    public let shouldAnimate: Bool
    public let viewRegistry: ClientCoreTransitionViewRegistry?
    public let popAction: () -> Void
    public let swipePopAction: () -> Void

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var dragOffset: CGFloat = 0
    @State private var dragStartedFromLeadingEdge = false

    public init(
        stack: [Route],
        root: @escaping (Route) -> Root,
        destination: @escaping (Route) -> Destination,
        resolved: ClientCoreResolvedNativeTransition?,
        shouldAnimate: Bool,
        viewRegistry: ClientCoreTransitionViewRegistry?,
        popAction: @escaping () -> Void,
        swipePopAction: @escaping () -> Void
    ) {
        self.stack = stack
        self.root = root
        self.destination = destination
        self.resolved = resolved
        self.shouldAnimate = shouldAnimate
        self.viewRegistry = viewRegistry
        self.popAction = popAction
        self.swipePopAction = swipePopAction
    }

    private var isRTL: Bool {
        layoutDirection == .rightToLeft
    }

    private var transition: AnyTransition {
        guard let resolved else { return .identity }
        return ClientCoreTransitionAnimationConverter.transition(
            for: resolved.transition,
            direction: resolved.direction,
            timing: resolved.timing,
            viewRegistry: viewRegistry
        )
    }

    private var animation: Animation {
        ClientCoreTransitionAnimationConverter.animation(
            for: resolved?.timing
        )
    }

    public var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if stack.count > 1 {
                    HStack {
                        Button(action: popAction) {
                            Label("Back", systemImage: "chevron.left")
                        }
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                ZStack(alignment: .topLeading) {
                    if let top = stack.last {
                        topView(for: top)
                            .id(stack)
                            .transition(transition)
                            .animation(animation, value: stack)
                            .transaction { transaction in
                                if !shouldAnimate {
                                    transaction.disablesAnimations = true
                                }
                            }
                            .offset(x: dragOffset)
                    } else {
                        EmptyView()
                    }
                    if stack.count > 1 {
                        Color.clear
                            .frame(width: 24)
                            .frame(
                                maxWidth: .infinity,
                                alignment: isRTL ? .trailing : .leading
                            )
                            .contentShape(Rectangle())
                            .gesture(dragGesture(in: geometry.size))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func topView(for route: Route) -> some View {
        if stack.count == 1 {
            root(route)
        } else {
            destination(route)
        }
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard stack.count > 1 else { return }
                if !dragStartedFromLeadingEdge {
                    let leadingEdgeX: CGFloat = isRTL
                        ? size.width : 0
                    let distance = isRTL
                        ? abs(value.startLocation.x - leadingEdgeX)
                        : abs(value.startLocation.x - leadingEdgeX)
                    dragStartedFromLeadingEdge = distance <= 24
                }
                guard dragStartedFromLeadingEdge else { return }
                let raw = isRTL ? -value.translation.width
                    : value.translation.width
                dragOffset = max(0, raw)
            }
            .onEnded { value in
                defer {
                    dragOffset = 0
                    dragStartedFromLeadingEdge = false
                }
                guard stack.count > 1, dragStartedFromLeadingEdge else {
                    return
                }
                let raw = isRTL ? -value.translation.width
                    : value.translation.width
                if raw > 80 || abs(value.predictedEndLocation.x
                    - value.location.x) > 80 {
                    swipePopAction()
                }
            }
    }
}
