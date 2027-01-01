import Foundation
#if os(iOS)
import QuartzCore
#endif
#if canImport(os)
import os
#endif

/// Summary of one measured transition.
public struct ClientCoreTransitionDiagnosticsReport: Sendable, Equatable {
    public var sequenceId: UInt64?
    public var frameCount: Int
    public var missedFrameCount: Int
    public var longestFrameIntervalMs: Double
    public var mainThreadStallCount: Int
    public var refreshRate: Double

    public init(
        sequenceId: UInt64? = nil,
        frameCount: Int = 0,
        missedFrameCount: Int = 0,
        longestFrameIntervalMs: Double = 0,
        mainThreadStallCount: Int = 0,
        refreshRate: Double = 60
    ) {
        self.sequenceId = sequenceId
        self.frameCount = frameCount
        self.missedFrameCount = missedFrameCount
        self.longestFrameIntervalMs = longestFrameIntervalMs
        self.mainThreadStallCount = mainThreadStallCount
        self.refreshRate = refreshRate
    }

    public var missedFrameRatio: Double {
        guard frameCount > 0 else { return 0 }
        return Double(missedFrameCount) / Double(frameCount)
    }

    public var onTimeFrameRatio: Double {
        guard frameCount > 0 else { return 0 }
        return Double(frameCount - missedFrameCount) / Double(frameCount)
    }

    public var isAtLeast99PercentOnTime: Bool {
        frameCount > 0 && onTimeFrameRatio >= 0.99
    }
}

/// Opt-in transition frame diagnostics. Disabled by default; when
/// disabled, recording calls return after checking `isEnabled`.
@MainActor
public final class ClientCoreTransitionDiagnostics {
    public static let mainThreadStallThresholdMs: Double = 50
    public static let missedFrameMultiplier: Double = 1.5

    public var isEnabled: Bool = false {
        didSet {
            if !isEnabled {
                stopDisplayLink()
            }
        }
    }

    public private(set) var latestReport: ClientCoreTransitionDiagnosticsReport?

    private var isMeasuring = false
    private var currentSequenceId: UInt64?
    private var hasExplicitRefreshRate = false
    private var currentRefreshRate: Double = 60
    private var frameCount = 0
    private var missedFrameCount = 0
    private var longestFrameIntervalMs: Double = 0
    private var mainThreadStallCount = 0
    private var lastDisplayLinkTimestamp: CFTimeInterval?

    #if os(iOS)
    private var displayLink: CADisplayLink?
    private var displayLinkTarget: DisplayLinkTarget?
    #endif

    #if canImport(os)
    private let signposter = OSSignposter(
        subsystem: "AIDIOS",
        category: "TransitionDiagnostics"
    )
    private var signpostState: OSSignpostIntervalState?
    #endif

    public init() {}

    public func enable() {
        isEnabled = true
    }

    public func disable() {
        isEnabled = false
    }

    public static func frameBudgetMs(forRefreshRate refreshRate: Double) -> Double {
        guard refreshRate > 0 else { return 1000.0 / 60.0 }
        return 1000.0 / refreshRate
    }

    public static func frameBudgetSeconds(forRefreshRate refreshRate: Double) -> Double {
        frameBudgetMs(forRefreshRate: refreshRate) / 1000.0
    }

    public static func isMissedFrame(
        intervalMs: Double,
        refreshRate: Double
    ) -> Bool {
        intervalMs > missedFrameMultiplier * frameBudgetMs(
            forRefreshRate: refreshRate
        )
    }

    public func beginTransition(
        sequenceId: UInt64,
        refreshRate: Double? = nil
    ) {
        guard isEnabled else { return }
        stopDisplayLink()
        isMeasuring = true
        currentSequenceId = sequenceId
        hasExplicitRefreshRate = refreshRate != nil
        currentRefreshRate = refreshRate ?? 60
        frameCount = 0
        missedFrameCount = 0
        longestFrameIntervalMs = 0
        mainThreadStallCount = 0
        lastDisplayLinkTimestamp = nil
        #if canImport(os)
        signpostState = signposter.beginInterval(
            "transition",
            id: OSSignpostID(sequenceId)
        )
        #endif
        #if os(iOS)
        startDisplayLink()
        #endif
    }

    public func endTransition() {
        guard isMeasuring else { return }
        #if os(iOS)
        stopDisplayLink()
        #endif
        #if canImport(os)
        if let signpostState {
            signposter.endInterval("transition", signpostState)
            self.signpostState = nil
        }
        #endif
        latestReport = currentReport
        isMeasuring = false
        currentSequenceId = nil
        lastDisplayLinkTimestamp = nil
    }

    public var currentReport: ClientCoreTransitionDiagnosticsReport {
        ClientCoreTransitionDiagnosticsReport(
            sequenceId: currentSequenceId,
            frameCount: frameCount,
            missedFrameCount: missedFrameCount,
            longestFrameIntervalMs: longestFrameIntervalMs,
            mainThreadStallCount: mainThreadStallCount,
            refreshRate: currentRefreshRate
        )
    }

    public func recordFrameInterval(_ intervalMs: Double) {
        guard isEnabled, isMeasuring else { return }
        guard intervalMs >= 0 else { return }
        frameCount += 1
        if intervalMs > longestFrameIntervalMs {
            longestFrameIntervalMs = intervalMs
        }
        if Self.isMissedFrame(
            intervalMs: intervalMs,
            refreshRate: currentRefreshRate
        ) {
            missedFrameCount += 1
        }
        if intervalMs >= Self.mainThreadStallThresholdMs {
            mainThreadStallCount += 1
        }
    }

    public func recordFrameInterval(seconds: Double) {
        recordFrameInterval(seconds * 1000.0)
    }

    public func reset() {
        #if os(iOS)
        stopDisplayLink()
        #endif
        isMeasuring = false
        currentSequenceId = nil
        hasExplicitRefreshRate = false
        currentRefreshRate = 60
        frameCount = 0
        missedFrameCount = 0
        longestFrameIntervalMs = 0
        mainThreadStallCount = 0
        lastDisplayLinkTimestamp = nil
        latestReport = nil
        #if canImport(os)
        signpostState = nil
        #endif
    }

    #if os(iOS)
    private func startDisplayLink() {
        let target = DisplayLinkTarget()
        target.diagnostics = self
        let link = CADisplayLink(
            target: target,
            selector: #selector(DisplayLinkTarget.displayLinkDidFire(_:))
        )
        link.preferredFrameRateRange = CAFrameRateRange(
            minimum: 60,
            maximum: 120,
            preferred: 120
        )
        link.add(to: .main, forMode: .common)
        displayLink = link
        displayLinkTarget = target
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkTarget = nil
        lastDisplayLinkTimestamp = nil
    }

    internal func handleDisplayLink(timestamp: Double, targetTimestamp: Double) {
        guard isEnabled, isMeasuring else { return }
        if !hasExplicitRefreshRate {
            let duration = targetTimestamp - timestamp
            if duration > 0 {
                currentRefreshRate = Double(round(1.0 / duration))
            }
        }
        if let previous = lastDisplayLinkTimestamp {
            recordFrameInterval(seconds: timestamp - previous)
        }
        lastDisplayLinkTimestamp = timestamp
    }

    #else
    private func stopDisplayLink() {}
    #endif
}

#if os(iOS)
private final class DisplayLinkTarget: NSObject {
    weak var diagnostics: ClientCoreTransitionDiagnostics?

    @objc func displayLinkDidFire(_ link: CADisplayLink) {
        guard let diagnostics else { return }
        let timestamp: Double = link.timestamp
        let targetTimestamp: Double = link.targetTimestamp
        Task { @MainActor in
            diagnostics.handleDisplayLink(timestamp: timestamp, targetTimestamp: targetTimestamp)
        }
    }
}
#endif
