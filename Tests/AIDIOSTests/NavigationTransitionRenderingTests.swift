import Foundation
import SwiftUI
import XCTest
@testable import AIDIOS

final class NavigationTransitionRenderingTests: XCTestCase {
    func testPlatformDefaultTimingUsesDefaultDuration() {
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.durationSeconds(
                for: .platformDefault
            ),
            0.35
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.durationSeconds(for: nil),
            0.35
        )
    }

    func testDurationTimingConvertsMillisecondsToSeconds() {
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.durationSeconds(
                for: .duration(durationMs: 250, easing: .easeOut)
            ),
            0.25
        )
    }

    func testSpringTimingUsesResponseAsDuration() {
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.durationSeconds(
                for: .spring(responseMs: 400, dampingRatioBps: 8000)
            ),
            0.4
        )
    }

    func testSlideInsertionAndRemovalEdgesForward() {
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.insertionEdge(
                direction: .leading, isReverse: false
            ),
            .leading
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.removalEdge(
                direction: .leading, isReverse: false
            ),
            .trailing
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.insertionEdge(
                direction: .up, isReverse: false
            ),
            .top
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.removalEdge(
                direction: .down, isReverse: false
            ),
            .top
        )
    }

    func testSlideEdgesReverseForPops() {
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.insertionEdge(
                direction: .leading, isReverse: true
            ),
            .trailing
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.removalEdge(
                direction: .leading, isReverse: true
            ),
            .leading
        )
        XCTAssertEqual(
            ClientCoreTransitionAnimationConverter.insertionEdge(
                direction: .trailing, isReverse: true
            ),
            .leading
        )
    }

    func testCustomTransitionLookupRegistered() {
        var registry = ClientCoreTransitionViewRegistry()
        registry.register("hero", transition: .opacity)
        XCTAssertTrue(registry.isRegistered("hero"))
        XCTAssertNotNil(registry.transition(for: "hero"))
    }

    func testCustomTransitionLookupUnregistered() {
        let registry = ClientCoreTransitionViewRegistry()
        XCTAssertFalse(registry.isRegistered("missing"))
        XCTAssertNil(registry.transition(for: "missing"))
    }

    func testCustomTransitionFallsBackWhenUnregistered() {
        let native = ClientCoreNativeTransition.custom(
            name: "missing",
            fallback: .fade(timing: .platformDefault),
            timing: .platformDefault
        )
        let transition = ClientCoreTransitionAnimationConverter.transition(
            for: native,
            direction: .forward,
            timing: .platformDefault,
            viewRegistry: ClientCoreTransitionViewRegistry()
        )
        XCTAssertNotNil(transition)
    }

    func testZoomFallbackUsesOpacityTransition() {
        let native = ClientCoreNativeTransition.zoom(
            elementKey: "hero", timing: .platformDefault
        )
        let transition = ClientCoreTransitionAnimationConverter.transition(
            for: native,
            direction: .forward,
            timing: .platformDefault,
            viewRegistry: nil
        )
        XCTAssertNotNil(transition)
    }

    @MainActor
    func testSequenceAnimatesOnlyOnce() {
        let tracker = ClientCoreTransitionSequenceTracker()
        XCTAssertTrue(tracker.shouldAnimate(sequenceId: 1))
        XCTAssertFalse(tracker.shouldAnimate(sequenceId: 1))
        XCTAssertFalse(tracker.shouldAnimate(sequenceId: 0))
        XCTAssertTrue(tracker.shouldAnimate(sequenceId: 2))
        tracker.reset()
        XCTAssertTrue(tracker.shouldAnimate(sequenceId: 1))
    }
}
