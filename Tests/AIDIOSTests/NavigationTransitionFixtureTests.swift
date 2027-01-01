import Foundation
import XCTest
@testable import AIDIOS

/// Conformance tests for the shared navigation-transition fixture.
///
/// The fixture was copied from aid-mvvm at the commit below; keep this
/// constant in sync when the fixture is re-copied.
final class NavigationTransitionFixtureTests: XCTestCase {
    static let aidMvvmSourceCommit = "c85e6b3b1ed52d8acf85ec5571c491f9d735e72d"

    private func fixtureURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("fixtures/transitions/navigation_transitions.json")
    }

    private func loadFixture() throws -> [String: Any] {
        let data = try Data(contentsOf: fixtureURL())
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("Fixture root is not a JSON object")
            return [:]
        }
        return root
    }

    private func decode<T: Decodable>(_ value: Any, as type: T.Type) -> T? {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func environment(from input: [String: Any]) -> ClientCoreTransitionEnvironment {
        let registered: Set<String> = (input["custom_registered"] as? Bool) == true
            ? ["hero_zoom"] : []
        return ClientCoreTransitionEnvironment(
            reduceMotion: (input["reduced_motion"] as? Bool) ?? false,
            layoutDirectionIsRTL: (input["rtl"] as? Bool) ?? false,
            zoomSourceAvailable: (input["zoom_source_present"] as? Bool) ?? true,
            registeredCustomTransitions: registered,
            animationsDisabled: (input["android_animations_disabled"] as? Bool) ?? false
        )
    }

    func testFixtureSchemaVersionAndSourceCommit() throws {
        let root = try loadFixture()
        XCTAssertEqual((root["schema_version"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual((root["fixture_version"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual(Self.aidMvvmSourceCommit.count, 40)
        XCTAssertFalse(Self.aidMvvmSourceCommit.isEmpty)
    }

    func testEveryFixtureCaseMapsToExpectedNativeResult() throws {
        let root = try loadFixture()
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for fixtureCase in cases {
            let id = fixtureCase["id"] as? String ?? "<unknown>"
            guard let input = fixtureCase["input"] as? [String: Any],
                  let expected = fixtureCase["expected"] as? [String: Any] else {
                XCTFail("\(id): missing input or expected"); continue
            }
            guard let expectedTransition = expected["transition"] else {
                XCTFail("\(id): missing expected.transition"); continue
            }
            if expectedTransition is NSNull {
                // Rejected or no-op events emit no transition and no animation.
                XCTAssertNil(
                    expected["transition"] as? [String: Any],
                    "\(id): expected null transition"
                )
                continue
            }
            guard let resolved: ClientCoreResolvedNavigationTransition =
                decode(expectedTransition, as: ClientCoreResolvedNavigationTransition.self) else {
                XCTFail("\(id): expected.transition did not decode"); continue
            }
            let mapped = ClientCoreNavigationTransitionMapping.map(
                resolved, environment: environment(from: input)
            )
            XCTAssertEqual(mapped.sequenceId, resolved.sequenceId, "\(id): sequenceId")
            assertNativeResult(id: id, resolved: resolved, input: input, mapped: mapped)
        }
    }

    private func assertNativeResult(
        id: String,
        resolved: ClientCoreResolvedNavigationTransition,
        input: [String: Any],
        mapped: ClientCoreResolvedNativeTransition
    ) {
        let reduceMotion = (input["reduced_motion"] as? Bool) ?? false
        if resolved.kind == .deepLink || resolved.kind == .restore {
            XCTAssertEqual(mapped.transition, .none, "\(id): deepLink/restore is none")
            return
        }
        if case .none = resolved.transition {
            XCTAssertEqual(mapped.transition, .none, "\(id): none stays none")
            return
        }
        if reduceMotion {
            XCTAssertEqual(mapped.transition, .crossfade, "\(id): reduced motion crossfades")
            return
        }
        switch resolved.transition {
        case .none:
            XCTAssertEqual(mapped.transition, .none, "\(id): none stays none")
        case .platformDefault:
            switch resolved.kind {
            case .push, .pop, .popToRoot, .popToDepth:
                XCTAssertEqual(mapped.transition, .navigationStackDefault, "\(id)")
                XCTAssertFalse(mapped.requiresCustomContainer, "\(id)")
            case .presentModal, .dismissModal, .dismissAllModals:
                XCTAssertEqual(mapped.transition, .nativePresentation, "\(id)")
            case .replace, .reset:
                XCTAssertEqual(mapped.transition, .crossfade, "\(id)")
            default:
                break
            }
        case .slide(let direction, _):
            let expected = direction.mirrored(isRTL: (input["rtl"] as? Bool) ?? false)
            XCTAssertEqual(mapped.transition, .slide(direction: expected), "\(id)")
            XCTAssertEqual(mapped.effectiveSlideDirection, expected, "\(id)")
        case .fade:
            XCTAssertEqual(mapped.transition, .crossfade, "\(id)")
        case .scale:
            XCTAssertEqual(mapped.transition, .scale, "\(id)")
        case .zoom:
            XCTAssertEqual(mapped.transition, .zoomFallback, "\(id)")
        case .custom(let name, let fallback, _):
            if (input["custom_registered"] as? Bool) == true {
                XCTAssertEqual(mapped.transition, .custom(name: name), "\(id)")
            } else if case .fade = fallback {
                XCTAssertEqual(
                    mapped.transition, .crossfade,
                    "\(id): unregistered custom uses fallback"
                )
            }
        }
    }

    // MARK: - Unit tests

    private func resolved(
        kind: ClientCoreNavigationTransitionKind = .push,
        transition: ClientCoreNavigationTransition,
        sequenceId: UInt64 = 1
    ) -> ClientCoreResolvedNavigationTransition {
        ClientCoreResolvedNavigationTransition(
            sequenceId: sequenceId, kind: kind, transition: transition, direction: .forward
        )
    }

    func testRTLmirrorsLeadingAndTrailingOnly() {
        let leading = resolved(transition: .slide(direction: .leading, timing: .platformDefault))
        let trailing = resolved(transition: .slide(direction: .trailing, timing: .platformDefault))
        let up = resolved(transition: .slide(direction: .up, timing: .platformDefault))
        let rtl = ClientCoreTransitionEnvironment(layoutDirectionIsRTL: true)
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(leading, environment: rtl).transition,
            .slide(direction: .trailing)
        )
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(trailing, environment: rtl).transition,
            .slide(direction: .leading)
        )
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(up, environment: rtl).transition,
            .slide(direction: .up)
        )
    }

    func testReducedMotionKeepsShortDurationAndCapsOthers() {
        let env = ClientCoreTransitionEnvironment(reduceMotion: true)
        let short = resolved(
            transition: .slide(
                direction: .leading,
                timing: .duration(durationMs: 100, easing: .linear)
            )
        )
        let mappedShort = ClientCoreNavigationTransitionMapping.map(short, environment: env)
        XCTAssertEqual(mappedShort.transition, .crossfade)
        XCTAssertEqual(mappedShort.timing, .duration(durationMs: 100, easing: .linear))

        let long = resolved(
            transition: .slide(
                direction: .leading,
                timing: .duration(durationMs: 400, easing: .linear)
            )
        )
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(long, environment: env).timing,
            .duration(durationMs: 150, easing: .easeInOut)
        )
        let spring = resolved(
            transition: .fade(
                timing: .spring(responseMs: 300, dampingRatioBps: 10000)
            )
        )
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(spring, environment: env).timing,
            .duration(durationMs: 150, easing: .easeInOut)
        )
        let none = resolved(transition: .none)
        XCTAssertEqual(
            ClientCoreNavigationTransitionMapping.map(none, environment: env).transition,
            .none
        )
    }

    func testDecodesFixtureTransitionShapes() throws {
        let slideJSON: [String: Any] = [
            "kind": "slide",
            "direction": ["kind": "leading"],
            "timing": ["kind": "platform_default"]
        ]
        let slide: ClientCoreNavigationTransition = try XCTUnwrap(
            decode(slideJSON, as: ClientCoreNavigationTransition.self)
        )
        XCTAssertEqual(slide, .slide(direction: .leading, timing: .platformDefault))

        let customJSON: [String: Any] = [
            "kind": "custom", "name": "hero_zoom",
            "fallback": ["kind": "fade"],
            "timing": ["kind": "duration", "duration_ms": 150, "easing": ["kind": "ease_in_out"]]
        ]
        let custom: ClientCoreNavigationTransition = try XCTUnwrap(
            decode(customJSON, as: ClientCoreNavigationTransition.self)
        )
        XCTAssertEqual(
            custom,
            .custom(name: "hero_zoom", fallback: .fade(timing: .platformDefault),
                    timing: .duration(durationMs: 150, easing: .easeInOut))
        )
    }
}
