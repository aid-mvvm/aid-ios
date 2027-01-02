// DemoTourUITests drives every iOS scene and checkpoint in the shared demo tour
// fixture through the file-based control channel.
import Foundation
import XCTest

#if os(iOS)

@MainActor
final class DemoTourUITests: XCTestCase {
    private enum TourError: Error, LocalizedError {
        case missingControlDirectory
        case invalidMode(String?)
        case missingFixture
        case invalidFixture(String)
        case noIOSScenes
        case unsupportedStep(String)
        case elementNotFound(String)
        case elementNotHittable(String)
        case textNotFound(String)
        case unexpectedState(String)
        case missingCompletedScenes(String)
        case notFinished
        case missingScene(String)
        case checkpointMismatch(expected: Set<String>, captured: Set<String>)

        var errorDescription: String? {
            switch self {
            case .missingControlDirectory:
                return "AID_DEMO_CONTROL_DIR is missing or empty"
            case .invalidMode(let value):
                return "AID_DEMO_MODE must be \"light\", \"dark\", or \"video\" (got \(value ?? "nil"))"
            case .missingFixture:
                return "demo_tour.json was not found in the test bundle"
            case .invalidFixture(let detail):
                return "demo_tour.json was invalid: \(detail)"
            case .noIOSScenes:
                return "No iOS scenes exist in the demo tour fixture"
            case .unsupportedStep(let detail):
                return "Unsupported demo tour step: \(detail)"
            case .elementNotFound(let identifier):
                return "Element with accessibility identifier \(identifier) never appeared"
            case .elementNotHittable(let identifier):
                return "Element with accessibility identifier \(identifier) never became hittable"
            case .textNotFound(let text):
                return "Text \(text) never appeared"
            case .unexpectedState(let detail):
                return "Unexpected UI state: \(detail)"
            case .missingCompletedScenes(let scene):
                return "Scene \(scene) was not reported in completed_scenes"
            case .notFinished:
                return "Demo tour did not report finished == true"
            case .missingScene(let scene):
                return "Required scene was not visited: \(scene)"
            case .checkpointMismatch(let expected, let captured):
                return "Captured checkpoints \(captured.sorted()) differ from expected \(expected.sorted())"
            }
        }
    }

    private struct Checkpoint {
        let id: String
        let step: Int
        let caption: String?
    }

    private struct Scene {
        let id: String
        let startStep: Int
        let endStep: Int
        let platforms: [String]
        let checkpoints: [Checkpoint]
    }

    private struct Tour {
        let scenes: [Scene]
        let steps: [[String: Any]]
    }

    func testDemoTourVisitsEverySceneAndCheckpoint() throws {
        continueAfterFailure = false

        guard let controlDirectoryString = ProcessInfo.processInfo.environment["AID_DEMO_CONTROL_DIR"],
              !controlDirectoryString.isEmpty else {
            throw TourError.missingControlDirectory
        }
        let controlDirectory = URL(fileURLWithPath: controlDirectoryString)
        let mode = ProcessInfo.processInfo.environment["AID_DEMO_MODE"]
        guard let mode, ["light", "dark", "video"].contains(mode) else {
            throw TourError.invalidMode(mode)
        }

        let tour = try loadTour()
        let iosScenes = tour.scenes.filter { $0.platforms.contains("ios") }
        guard !iosScenes.isEmpty else {
            throw TourError.noIOSScenes
        }

        let channel = DemoTourControlChannel(directory: controlDirectory)
        let app = XCUIApplication()
        app.launchArguments = ["--demo-tour", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["AID_DEMO_CONTROL_DIR": controlDirectoryString]
        XCUIDevice.shared.orientation = .portrait
        app.launch()

        _ = try channel.waitForNextStep(0)
        if mode == "video" {
            try channel.requestVideoStart()
        }

        var visitedScenes: [String] = []
        var capturedCheckpoints: Set<String> = []
        var capturedScreenshots: [String] = []
        var previousListKind: String?

        for scene in iosScenes {
            guard scene.endStep >= scene.startStep, scene.endStep <= tour.steps.count else {
                throw TourError.invalidFixture("scene \(scene.id) has invalid step range \(scene.startStep)..<\(scene.endStep)")
            }
            for stepIndex in scene.startStep..<scene.endStep {
                guard stepIndex < tour.steps.count else {
                    throw TourError.invalidFixture("step \(stepIndex) is out of range")
                }
                let step = tour.steps[stepIndex]
                let previousStep = stepIndex > 0 ? tour.steps[stepIndex - 1] : nil
                try performStep(step, at: stepIndex, app: app, channel: channel, previousListKind: previousListKind, previousStep: previousStep)
                _ = try channel.waitForNextStep(stepIndex + 1)
                try verifyExpectedState(step, at: stepIndex, app: app, isCheckpoint: scene.checkpoints.contains { $0.step == stepIndex })

                if let checkpoint = scene.checkpoints.first(where: { $0.step == stepIndex }) {
                    if mode == "video" {
                        Thread.sleep(forTimeInterval: 0.8)
                    } else {
                        Thread.sleep(forTimeInterval: 0.6)
                        let filename = "ios-\(scene.id)-\(checkpoint.id)-\(mode).png"
                        try channel.requestScreenshot(filename: filename)
                        capturedScreenshots.append(filename)
                        capturedCheckpoints.insert("\(scene.id).\(checkpoint.id)")
                    }
                }
                previousListKind = expectedListKind(for: step)
            }

            let status = try channel.readStatus()
            guard status.completedScenes.contains(scene.id) else {
                throw TourError.missingCompletedScenes(scene.id)
            }
            visitedScenes.append(scene.id)
        }

        if mode == "video" {
            Thread.sleep(forTimeInterval: 1.0)
            try channel.requestVideoEnd()
        }

        let finalStatus = try channel.readStatus()
        guard finalStatus.finished else {
            throw TourError.notFinished
        }
        for scene in iosScenes where !visitedScenes.contains(scene.id) {
            throw TourError.missingScene(scene.id)
        }
        if mode != "video" {
            let expectedCheckpoints = Set(iosScenes.flatMap { scene in
                scene.checkpoints.map { "\(scene.id).\($0.id)" }
            })
            guard capturedCheckpoints == expectedCheckpoints else {
                throw TourError.checkpointMismatch(expected: expectedCheckpoints, captured: capturedCheckpoints)
            }
        }

        let completion: [String: Any] = [
            "mode": mode,
            "scenes": visitedScenes,
            "screenshots": mode == "video" ? [] : capturedScreenshots
        ]
        try channel.writeJSONAtomically(
            completion,
            to: controlDirectory.appendingPathComponent("completed-\(mode).json")
        )
    }

    // MARK: - Fixture loading

    private func loadTour() throws -> Tour {
        guard let url = Bundle(for: DemoTourUITests.self).url(forResource: "demo_tour", withExtension: "json") else {
            throw TourError.missingFixture
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TourError.invalidFixture(error.localizedDescription)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TourError.invalidFixture("top-level value is not a JSON object")
        }
        guard (root["schema_version"] as? Int) == 1, (root["tour_version"] as? Int) == 1 else {
            throw TourError.invalidFixture("schema_version and tour_version must both be 1")
        }
        guard let rawScenes = root["scenes"] as? [[String: Any]],
              let steps = root["steps"] as? [[String: Any]] else {
            throw TourError.invalidFixture("missing scenes or steps arrays")
        }
        var scenes: [Scene] = []
        for raw in rawScenes {
            guard let id = raw["id"] as? String,
                  let startStep = raw["start_step"] as? Int,
                  let endStep = raw["end_step"] as? Int,
                  let platforms = raw["platforms"] as? [String] else {
                throw TourError.invalidFixture("scene is missing id, start_step, end_step, or platforms")
            }
            var checkpoints: [Checkpoint] = []
            for rawCheckpoint in (raw["checkpoints"] as? [[String: Any]]) ?? [] {
                guard let checkpointId = rawCheckpoint["id"] as? String,
                      let step = rawCheckpoint["step"] as? Int else {
                    throw TourError.invalidFixture("checkpoint in scene \(id) is missing id or step")
                }
                checkpoints.append(Checkpoint(id: checkpointId, step: step, caption: rawCheckpoint["caption"] as? String))
            }
            scenes.append(Scene(id: id, startStep: startStep, endStep: endStep, platforms: platforms, checkpoints: checkpoints))
        }
        return Tour(scenes: scenes, steps: steps)
    }

    // MARK: - Step performance

    private func performStep(
        _ step: [String: Any],
        at stepIndex: Int,
        app: XCUIApplication,
        channel: DemoTourControlChannel,
        previousListKind: String?,
        previousStep: [String: Any]? = nil
    ) throws {
        guard let input = step["input"] as? [String: Any],
              let kind = input["kind"] as? String else {
            throw TourError.unsupportedStep("step \(stepIndex) has no input kind")
        }
        switch kind {
        case "event":
            guard let event = input["event"] as? [String: Any],
                  let eventKind = event["kind"] as? String else {
                throw TourError.unsupportedStep("event at step \(stepIndex) has no event kind")
            }
            switch eventKind {
            case "load_list":
                if previousListKind == "error" || previousListKind == "empty" {
                    try tapHittable(identifier: "demo.items.retry", in: app)
                } else {
                    try tapHittable(identifier: "demo.items.refresh", in: app)
                }
            case "open_item":
                guard let itemId = event["item_id"] as? String else {
                    throw TourError.unsupportedStep("open_item at step \(stepIndex) has no item_id")
                }
                if activeRouteKind(for: previousStep) == "detail" {
                    try channel.sendScriptedCommand(step: stepIndex)
                } else {
                    try tapHittable(identifier: "demo.items.item.\(itemId)", in: app)
                }
            case "load_detail":
                try tapHittable(identifier: "demo.items.retry", in: app)
            case "back":
                try tapHittable(identifier: "demo.navigation.back", in: app)
            case "select_tab":
                let tabId = (event["tab_id"] as? [String: Any])?["value"] as? String ?? (event["tab_id"] as? String)
                guard tabId == "home" else {
                    throw TourError.unsupportedStep("select_tab at step \(stepIndex) with tab_id \(tabId ?? "nil")")
                }
                try tapHittable(identifier: "demo.navigation.home", in: app)
            case "navigate":
                guard let action = event["action"] as? [String: Any],
                      let actionKind = action["kind"] as? String else {
                    throw TourError.unsupportedStep("navigate at step \(stepIndex) has no action kind")
                }
                switch actionKind {
                case "present_modal":
                    try tapHittable(identifier: "demo.modal.present", in: app)
                case "dismiss_modal":
                    try tapHittable(identifier: "demo.modal.dismiss", in: app)
                case "push":
                    try channel.sendScriptedCommand(step: stepIndex)
                default:
                    throw TourError.unsupportedStep("navigate action \(actionKind) at step \(stepIndex)")
                }
            case "open_deep_link":
                guard let url = event["url"] as? String else {
                    throw TourError.unsupportedStep("open_deep_link at step \(stepIndex) has no url")
                }
                logDeepLinkUITest("request step=\(stepIndex) url=\(url)", directory: channel.directory)
                try channel.requestDeepLink(url: url)
                try confirmDeepLink(stepIndex: stepIndex, url: url, app: app, channel: channel)
            case "close_tab":
                try channel.sendScriptedCommand(step: stepIndex)
            default:
                throw TourError.unsupportedStep("\(eventKind) at step \(stepIndex)")
            }
        case "api_response", "effect_result":
            try channel.sendScriptedCommand(step: stepIndex)
        default:
            throw TourError.unsupportedStep("\(kind) at step \(stepIndex)")
        }
    }

    private func confirmDeepLink(stepIndex: Int, url: String, app: XCUIApplication, channel: DemoTourControlChannel) throws {
        let springBoard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deadline = Date().addingTimeInterval(45)
        var lastStatus: DemoTourControlChannel.Status?
        var tapCount = 0
        while Date() < deadline {
            if let status = try? channel.readStatus() {
                lastStatus = status
                if let error = status.error {
                    throw TourError.unexpectedState("app error after deep link at step \(stepIndex): \(error)")
                }
                if status.nextStep == stepIndex + 1 {
                    logDeepLinkUITest("app handled step=\(stepIndex) url=\(url) next_step=\(status.nextStep)", directory: channel.directory)
                    return
                }
            }
            var openButton = springBoard.alerts.buttons["Open"].firstMatch
            var source = "springboard alert"
            if !openButton.exists {
                openButton = springBoard.buttons["Open"].firstMatch
                source = "springboard"
            }
            if !openButton.exists {
                openButton = app.alerts.buttons["Open"].firstMatch
                source = "app alert"
            }
            if openButton.exists && tapCount < 3 {
                tapCount += 1
                logDeepLinkUITest("Open prompt detected and tapped step=\(stepIndex) source=\(source) tap=\(tapCount)", directory: channel.directory)
                if openButton.isHittable {
                    openButton.tap()
                } else {
                    openButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let lastDescription = lastStatus.map { "next_step=\($0.nextStep) completed_scenes=\($0.completedScenes) error=\($0.error ?? "nil") finished=\($0.finished)" } ?? "no status"
        logDeepLinkUITest("timeout step=\(stepIndex) url=\(url) last_status=\(lastDescription)", directory: channel.directory)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "deeplink-timeout-step-\(stepIndex)"
        attachment.lifetime = .keepAlways
        add(attachment)
        throw TourError.unexpectedState("Timed out waiting for deep link at step \(stepIndex) (\(url)) to advance to next_step \(stepIndex + 1); last status: \(lastDescription)")
    }

    private func logDeepLinkUITest(_ message: String, directory: URL) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        let url = directory.appendingPathComponent("deeplink-uitest.log")
        do {
            if !FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
        }
    }

    // MARK: - Expected-state verification

    private func expectedListKind(for step: [String: Any]) -> String? {
        guard let list = expectedListState(for: step) else { return nil }
        return list["kind"] as? String
    }

    private func expectedListState(for step: [String: Any]) -> [String: Any]? {
        if let state = step["expected"] as? [String: Any],
           let nested = state["state"] as? [String: Any],
           let list = nested["list"] as? [String: Any] {
            return list
        }
        if let expected = step["expected"] as? [String: Any],
           let list = expected["list"] as? [String: Any] {
            return list
        }
        return nil
    }

    private func expectedDetailState(for step: [String: Any]) -> [String: Any]? {
        if let state = step["expected"] as? [String: Any],
           let nested = state["state"] as? [String: Any],
           let detail = nested["detail"] as? [String: Any] {
            return detail
        }
        if let expected = step["expected"] as? [String: Any],
           let detail = expected["detail"] as? [String: Any] {
            return detail
        }
        return nil
    }

    private func activeRouteKind(for step: [String: Any]?) -> String? {
        guard let step, let navigation = expectedNavigation(for: step) else { return nil }
        let modals = (navigation["modals"] as? [[String: Any]]) ?? []
        if let lastModal = modals.last,
           let stack = lastModal["stack"] as? [[String: Any]],
           let last = stack.last {
            return last["kind"] as? String
        }
        if let stack = navigation["active_stack"] as? [[String: Any]], let last = stack.last {
            return last["kind"] as? String
        }
        return nil
    }

    private func expectedNavigation(for step: [String: Any]) -> [String: Any]? {
        if let state = step["expected"] as? [String: Any],
           let nested = state["state"] as? [String: Any],
           let navigation = nested["navigation"] as? [String: Any] {
            return navigation
        }
        if let expected = step["expected"] as? [String: Any],
           let navigation = expected["navigation"] as? [String: Any] {
            return navigation
        }
        return nil
    }

    private func verifyExpectedState(_ step: [String: Any], at stepIndex: Int, app: XCUIApplication, isCheckpoint: Bool) throws {
        guard let navigation = expectedNavigation(for: step) else {
            throw TourError.unexpectedState("step \(stepIndex) has no expected navigation")
        }
        let modals = (navigation["modals"] as? [[String: Any]]) ?? []
        if !modals.isEmpty {
            try waitForExistence(identifier: "demo.modal", in: app)
            try waitForExistence(identifier: "demo.modal.dismiss", in: app)
        } else {
            try waitForNonExistence(identifier: "demo.modal.dismiss", in: app)
        }

        let activeRoute: [String: Any]?
        if let lastModal = modals.last,
           let stack = lastModal["stack"] as? [[String: Any]],
           let last = stack.last {
            activeRoute = last
        } else if let stack = navigation["active_stack"] as? [[String: Any]] {
            activeRoute = stack.last
        } else {
            activeRoute = nil
        }
        guard let route = activeRoute, let routeKind = route["kind"] as? String else {
            throw TourError.unexpectedState("step \(stepIndex) has no active route")
        }
        switch routeKind {
        case "list":
            try verifyList(app: app, step: step, stepIndex: stepIndex)
        case "detail":
            try verifyDetail(app: app, step: step, stepIndex: stepIndex, route: route, isCheckpoint: isCheckpoint)
        default:
            throw TourError.unexpectedState("step \(stepIndex) has unknown route kind \(routeKind)")
        }
    }

    private func verifyList(app: XCUIApplication, step: [String: Any], stepIndex: Int) throws {
        try waitForExistence(identifier: "demo.items.list", in: app)
        guard let list = expectedListState(for: step), let kind = list["kind"] as? String else {
            throw TourError.unexpectedState("step \(stepIndex) has no expected list state")
        }
        switch kind {
        case "loaded":
            for item in (list["items"] as? [[String: Any]]) ?? [] {
                guard let id = item["id"] as? String else {
                    throw TourError.unexpectedState("loaded list item at step \(stepIndex) has no id")
                }
                if let title = item["title"] as? String {
                    try waitForItemLabel(identifier: "demo.items.item.\(id)", title: title, in: app)
                } else {
                    try waitForExistence(identifier: "demo.items.item.\(id)", in: app)
                }
            }
        case "empty":
            try waitForText("No items", in: app)
        case "error":
            if let message = list["message"] as? String {
                try waitForText(message, in: app)
            }
        case "loading":
            try waitForText("Loading items…", in: app)
        case "idle":
            break
        default:
            throw TourError.unexpectedState("step \(stepIndex) has unknown list kind \(kind)")
        }
    }

    private func verifyDetail(app: XCUIApplication, step: [String: Any], stepIndex: Int, route: [String: Any], isCheckpoint: Bool) throws {
        let routeItemId = route["item_id"] as? String
        let detail = expectedDetailState(for: step)
        let detailKind = detail?["kind"] as? String
        let detailItemId = (detail?["item"] as? [String: Any])?["id"] as? String ?? detail?["item_id"] as? String
        let matchesRoute = routeItemId == nil || detailItemId == nil || detailItemId == routeItemId

        switch detailKind {
        case "loaded" where matchesRoute:
            guard let item = detail?["item"] as? [String: Any], let title = item["title"] as? String else {
                throw TourError.unexpectedState("loaded detail at step \(stepIndex) has no item title")
            }
            try waitForText(title, in: app)
            if isCheckpoint, let body = item["body"] as? String, !body.isEmpty {
                try waitForText(body, in: app)
            }
        case "loading" where matchesRoute:
            try waitForText("Loading item…", in: app)
        case "error" where matchesRoute:
            guard let message = detail?["message"] as? String else {
                throw TourError.unexpectedState("error detail at step \(stepIndex) has no message")
            }
            try waitForText(message, in: app)
        case "idle", nil:
            guard let fallback = fallbackTitle(for: routeItemId, in: step) else {
                throw TourError.unexpectedState("step \(stepIndex) has no verifiable detail state")
            }
            try waitForText(fallback, in: app)
        default:
            if let fallback = fallbackTitle(for: routeItemId, in: step) {
                try waitForText(fallback, in: app)
            } else if let title = (detail?["item"] as? [String: Any])?["title"] as? String {
                try waitForText(title, in: app)
            } else {
                throw TourError.unexpectedState("step \(stepIndex) has no verifiable detail state")
            }
        }
    }

    private func fallbackTitle(for itemId: String?, in step: [String: Any]) -> String? {
        guard let itemId, let list = expectedListState(for: step) else { return nil }
        for item in (list["items"] as? [[String: Any]]) ?? [] where item["id"] as? String == itemId {
            return item["title"] as? String
        }
        return nil
    }

    // MARK: - Element helpers

    private func element(identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    private func waitForExistence(identifier: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element(identifier: identifier, in: app).exists {
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw TourError.elementNotFound(identifier)
    }

    private func waitForNonExistence(identifier: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element(identifier: identifier, in: app).exists {
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw TourError.elementNotFound("expected \(identifier) to disappear")
    }

    private func waitForLabel(identifier: String, label: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let matches = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier))
            for index in 0..<matches.count {
                let candidate = matches.element(boundBy: index)
                if candidate.exists && candidate.label == label {
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw TourError.textNotFound(label)
    }

    private func waitForItemLabel(identifier: String, title: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let matches = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier))
            for index in 0..<matches.count {
                let candidate = matches.element(boundBy: index)
                if candidate.exists && (candidate.label == title || candidate.label.hasPrefix(title + ", ")) {
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw TourError.textNotFound(title)
    }

    private func waitForText(_ text: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text))
            if matches.firstMatch.exists {
                return
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw TourError.textNotFound(text)
    }

    private func tapHittable(identifier: String, in app: XCUIApplication, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let matches = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier))
            for index in 0..<matches.count {
                let candidate = matches.element(boundBy: index)
                if candidate.exists && candidate.isHittable {
                    candidate.tap()
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        if !element(identifier: identifier, in: app).exists {
            throw TourError.elementNotFound(identifier)
        }
        throw TourError.elementNotHittable(identifier)
    }
}
#endif
