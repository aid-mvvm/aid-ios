// Demo tour session driving the sample app through fixture steps.
import AIDIOS
import Foundation
import SampleClientCoreBindings

@MainActor
public final class DemoTourSession {
    internal enum StepKind {
        case event(ItemsEvent)
        case apiResponse(effectId: EffectId, response: ApiResponse)
        case effectResult(effectId: EffectId, event: ItemsEvent)
    }

    internal struct Scene {
        var id: String
        var startStep: Int
        var endStep: Int
    }

    internal struct Step {
        var index: Int
        var kind: StepKind
        var expected: [String: Any]
    }

    internal weak var controller: ItemsSampleController?
    private var steps: [Step] = []
    private var scenes: [Scene] = []
    private var nextStepIndex: Int = 0
    private var completedSceneIds: [String] = []
    private var failureMessage: String?
    private var controlDirectory: URL?
    private var controlTask: Task<Void, Never>?
    private var ack: Int = 0
    private var isControlRunning: Bool = false

    internal init(data: Data) throws {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard let root = object as? [String: Any] else {
            throw DemoTourError.invalid("Fixture root must be an object")
        }
        guard let schemaVersion = root["schema_version"] as? NSNumber, schemaVersion.intValue == 1 else {
            throw DemoTourError.invalid("schema_version must be 1")
        }
        guard let tourVersion = root["tour_version"] as? NSNumber, tourVersion.intValue == 1 else {
            throw DemoTourError.invalid("tour_version must be 1")
        }
        guard let sceneArray = root["scenes"] as? [[String: Any]] else {
            throw DemoTourError.missingField("scenes")
        }
        var parsedScenes: [Scene] = []
        for sceneDict in sceneArray {
            guard let platforms = sceneDict["platforms"] as? [String] else {
                throw DemoTourError.missingField("platforms")
            }
            guard platforms.contains("ios") else { continue }
            guard let id = sceneDict["id"] as? String, let start = (sceneDict["start_step"] as? NSNumber)?.intValue, let end = (sceneDict["end_step"] as? NSNumber)?.intValue else {
                throw DemoTourError.invalid("iOS scene missing id, start_step, or end_step")
            }
            guard start >= 0, end > start else {
                throw DemoTourError.invalid("Invalid iOS scene range \(start)..<\(end)")
            }
            parsedScenes.append(Scene(id: id, startStep: start, endStep: end))
        }
        guard !parsedScenes.isEmpty else {
            throw DemoTourError.invalid("No iOS scenes")
        }
        guard parsedScenes.first?.startStep == 0 else {
            throw DemoTourError.invalid("First iOS scene must start at step 0")
        }
        for (previous, current) in zip(parsedScenes, parsedScenes.dropFirst()) {
            guard current.startStep == previous.endStep else {
                throw DemoTourError.invalid("iOS scene ranges are not contiguous: \(previous.endStep) != \(current.startStep)")
            }
        }
        guard let topSteps = root["steps"] as? [[String: Any]] else {
            throw DemoTourError.missingField("steps")
        }
        guard let lastEnd = parsedScenes.last?.endStep, lastEnd <= topSteps.count else {
            throw DemoTourError.invalid("iOS scene range exceeds available steps")
        }
        var iosSteps: [Step] = []
        for (index, raw) in topSteps.enumerated() where parsedScenes.contains(where: { $0.startStep <= index && index < $0.endStep }) {
            iosSteps.append(try Self.parseStep(raw, index: index))
        }
        guard let lastEnd = parsedScenes.last?.endStep, iosSteps.count == lastEnd, iosSteps.map(\.index).sorted() == Array(0..<lastEnd) else {
            throw DemoTourError.invalid("iOS steps do not cover contiguous range 0..<\(lastEnd ?? -1)")
        }
        iosSteps.sort { $0.index < $1.index }
        self.scenes = parsedScenes
        self.steps = iosSteps.sorted { $0.index < $1.index }
    }

    public static func config(from data: Data) throws -> SampleConfig {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        guard let root = object as? [String: Any], let configDict = root["config"] as? [String: Any] else {
            throw DemoTourError.missingField("config")
        }
        guard let apiBaseUrl = configDict["api_base_url"] as? String,
              let environment = configDict["environment"] as? String,
              let maxItems = configDict["max_items"] as? NSNumber else {
            throw DemoTourError.invalid("Invalid config")
        }
        return SampleConfig(apiBaseUrl: apiBaseUrl, environment: environment, maxItems: UInt32(maxItems.intValue))
    }

    internal func performUIEvent(_ event: ItemsEvent) throws {
        if let failureMessage { throw DemoTourError.failure(failureMessage) }
        guard nextStepIndex < steps.count else {
            throw recordFailure("No more steps")
        }
        let step = steps[nextStepIndex]
        guard case .event(let expectedEvent) = step.kind else {
            throw recordFailure("Step \(step.index) is not an event step")
        }
        guard DemoTourJSON.eventsEqual(expectedEvent, event) else {
            throw recordFailure("Event mismatch at step \(step.index): expected \(expectedEvent), got \(event)")
        }
        try executeStep(step)
    }

    internal func performScriptedStep(expectedIndex: Int) throws {
        if let failureMessage { throw DemoTourError.failure(failureMessage) }
        guard expectedIndex == nextStepIndex else {
            throw recordFailure("Scripted step \(expectedIndex) does not match next step \(nextStepIndex)")
        }
        guard nextStepIndex < steps.count else {
            throw recordFailure("No more steps")
        }
        let step = steps[nextStepIndex]
        switch step.kind {
        case .apiResponse, .effectResult:
            break
        case .event(let event):
            switch event {
            case .navigate(let action):
                switch action {
                case .push: break
                default: throw recordFailure("Scripted step \(step.index) navigate action is not push")
                }
            case .closeTab:
                break
            case .openItem:
                break
            default:
                throw recordFailure("Scripted step \(step.index) is not allowed as scripted")
            }
        }
        try executeStep(step)
    }

    private func executeStep(_ step: Step) throws {
        guard let controller else {
            throw recordFailure("Controller is not attached")
        }
        var thrownError: Error?
        var outcome: ItemsDispatchOutcome?
        switch step.kind {
        case .event(let event):
            do {
                outcome = try controller.store.dispatch(event)
            } catch {
                thrownError = error
            }
        case .apiResponse(let effectId, let response):
            do {
                outcome = try controller.binding.submitApiResponse(effectId: effectId, response: response)
                controller.store.refreshSnapshot()
            } catch {
                thrownError = error
            }
        case .effectResult(let effectId, let event):
            do {
                outcome = try controller.binding.submitEffectResult(effectId: effectId, event: event)
                controller.store.refreshSnapshot()
            } catch {
                thrownError = error
            }
        }
        if let outcome {
            controller.store.refreshSnapshot()
        }
        do {
            try verify(step: step, outcome: outcome, thrownError: thrownError)
        } catch {
            if failureMessage == nil {
                failureMessage = error.localizedDescription
            }
            writeStatus()
            throw error
        }
        nextStepIndex += 1
        for scene in scenes where scene.endStep == nextStepIndex && !completedSceneIds.contains(scene.id) {
            completedSceneIds.append(scene.id)
        }
        writeStatus()
    }

    private func verify(step: Step, outcome: ItemsDispatchOutcome?, thrownError: Error?) throws {
        let expected = step.expected
        let expectedError = expected["error"]
        if let expectedError, !(expectedError is NSNull) {
            guard let thrownError else {
                throw DemoTourError.failure("Step \(step.index) expected an error but none was thrown")
            }
            guard isExpectedError(expectedError, thrownError) else {
                throw DemoTourError.failure("Step \(step.index) error mismatch: \(thrownError)")
            }
        } else if let thrownError {
            throw DemoTourError.failure("Step \(step.index) threw unexpected error: \(thrownError)")
        }
        guard let controller else {
            throw DemoTourError.failure("Controller is not attached")
        }
        let snapshot = controller.binding.snapshot()
        if let expectedState = expected["state"] {
            guard DemoTourJSON.jsonEqual(DemoTourJSON.stateJSON(snapshot.state), expectedState) else {
                throw DemoTourError.failure("Step \(step.index) state mismatch")
            }
        }
        if let expectedNavigation = expected["navigation"] {
            guard DemoTourJSON.jsonEqual(DemoTourJSON.navigationJSON(snapshot.state.navigation), expectedNavigation) else {
                throw DemoTourError.failure("Step \(step.index) navigation mismatch")
            }
        }
        if let outcome {
            if let expectedEffects = expected["effects"] {
                guard DemoTourJSON.jsonEqual(outcome.effects.map { DemoTourJSON.effectJSON($0) }, expectedEffects) else {
                    throw DemoTourError.failure("Step \(step.index) effects mismatch")
                }
            }
            if let expectedCancelled = expected["cancelled_effects"] {
                guard DemoTourJSON.jsonEqual(outcome.cancelledEffects.map { DemoTourJSON.cancelledEffectJSON($0) }, expectedCancelled) else {
                    throw DemoTourError.failure("Step \(step.index) cancelled_effects mismatch")
                }
            }
            if let expectedIgnored = expected["ignored"] as? Bool {
                guard outcome.ignored == expectedIgnored else {
                    throw DemoTourError.failure("Step \(step.index) ignored mismatch")
                }
            }
            if let expectedQueued = expected["queued"] as? Bool {
                guard outcome.queued == expectedQueued else {
                    throw DemoTourError.failure("Step \(step.index) queued mismatch")
                }
            }
        } else if expectedError != nil {
            if let expectedEffects = expected["effects"], !(expectedEffects is [Any] && (expectedEffects as! [Any]).isEmpty) {
                throw DemoTourError.failure("Step \(step.index) expected effects on error step")
            }
        }
    }

    private func isExpectedError(_ expected: Any, _ error: Error) -> Bool {
        guard Self.isCannotPopRootExpected(expected) else { return false }
        guard let coreError = error as? ClientCoreError<ItemsError>, case .domain(let domainError) = coreError else {
            return false
        }
        guard case .Router(source: .CannotPopRoot) = domainError else {
            return false
        }
        return true
    }

    private static func isCannotPopRootExpected(_ value: Any) -> Bool {
        guard let dict = value as? [String: Any], dict["kind"] as? String == "reducer",
              let errorDict = dict["error"] as? [String: Any], errorDict["kind"] as? String == "router",
              let source = errorDict["source"] as? [String: Any], source["kind"] as? String == "cannot_pop_root" else {
            return false
        }
        return true
    }

    private func recordFailure(_ message: String) -> DemoTourError {
        if failureMessage == nil {
            failureMessage = message
        }
        writeStatus()
        return DemoTourError.failure(failureMessage ?? message)
    }

    public func startControl(directory: URL) {
        controlDirectory = directory
        ack = 0
        isControlRunning = true
        writeStatus()
        controlTask?.cancel()
        controlTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isControlRunning else { return }
                await self.pollControl()
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    public func stopControl() {
        isControlRunning = false
        controlTask?.cancel()
        controlTask = nil
    }

    private func pollControl() {
        guard let directory = controlDirectory else { return }
        let commandURL = directory.appendingPathComponent("command.json")
        guard FileManager.default.fileExists(atPath: commandURL.path) else { return }
        guard let data = try? Data(contentsOf: commandURL) else { return }
        try? FileManager.default.removeItem(at: commandURL)
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let dict = object as? [String: Any],
              let id = (dict["id"] as? NSNumber)?.intValue,
              let action = dict["action"] as? String else {
            if failureMessage == nil {
                failureMessage = "Malformed command"
            }
            writeStatus()
            return
        }
        if action == "scripted" {
            guard let step = (dict["step"] as? NSNumber)?.intValue else {
                ack = id
                if failureMessage == nil { failureMessage = "Scripted command missing step" }
                writeStatus()
                return
            }
            do {
                try performScriptedStep(expectedIndex: step)
            } catch {
                if failureMessage == nil {
                    failureMessage = error.localizedDescription
                }
            }
            ack = id
            writeStatus()
        } else {
            ack = id
            if failureMessage == nil {
                failureMessage = "Unknown action: \(action)"
            }
            writeStatus()
        }
    }

    internal func logDeepLinkReceived(_ url: String) {
        logDeepLink("app received url=\(url)")
    }

    internal func logDeepLinkHandled(_ url: String) {
        logDeepLink("app handled url=\(url)")
    }

    internal func logDeepLinkFailed(_ url: String, error: Error) {
        logDeepLink("app failed url=\(url) error=\(error.localizedDescription)")
    }

    internal func logDeepLink(_ message: String) {
        guard let directory = controlDirectory else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) next_step=\(nextStepIndex) \(message)\n"
        let url = directory.appendingPathComponent("deeplink-app.log")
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

    private func writeStatus() {
        guard let directory = controlDirectory else { return }
        let status: [String: Any] = [
            "next_step": nextStepIndex,
            "completed_scenes": completedSceneIds,
            "error": failureMessage as Any? ?? NSNull(),
            "ack": ack,
            "finished": nextStepIndex >= steps.count
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: status, options: [.sortedKeys]) else { return }
        try? data.write(to: directory.appendingPathComponent("status.json"), options: [.atomic])
    }

    private static func parseStep(_ raw: Any, index: Int) throws -> Step {
        guard let dict = raw as? [String: Any] else {
            throw DemoTourError.invalid("Step must be an object")
        }
        guard let _ = dict["label"] as? String else { throw DemoTourError.missingField("label") }
        guard let input = dict["input"] as? [String: Any] else { throw DemoTourError.missingField("input") }
        guard let expected = dict["expected"] as? [String: Any] else { throw DemoTourError.missingField("expected") }
        guard let kindString = input["kind"] as? String else { throw DemoTourError.missingField("kind") }
        switch kindString {
        case "event":
            guard let eventValue = input["event"] else { throw DemoTourError.missingField("event") }
            return Step(index: index, kind: .event(try DemoTourJSON.parseEvent(eventValue)), expected: expected)
        case "api_response":
            guard let effectIdValue = input["effect_id"] else { throw DemoTourError.missingField("effect_id") }
            guard let responseDict = input["response"] as? [String: Any] else { throw DemoTourError.missingField("response") }
            let effectId = try DemoTourJSON.parseEffectId(effectIdValue)
            guard let status = (responseDict["status"] as? NSNumber)?.intValue else { throw DemoTourError.missingField("status") }
            guard let headerDicts = responseDict["headers"] as? [[String: Any]] else { throw DemoTourError.missingField("headers") }
            let headers: [Header] = try headerDicts.map { headerDict in
                guard let name = headerDict["name"] as? String, let value = headerDict["value"] as? String else {
                    throw DemoTourError.invalid("Invalid header")
                }
                return Header(name: name, value: value)
            }
            let body = try parseBody(responseDict["body"])
            return Step(index: index, kind: .apiResponse(effectId: effectId, response: ApiResponse(effectId: effectId, status: UInt16(status), headers: headers, body: body)), expected: expected)
        case "effect_result":
            guard let effectIdValue = input["effect_id"] else { throw DemoTourError.missingField("effect_id") }
            guard let eventValue = input["event"] else { throw DemoTourError.missingField("event") }
            return Step(index: index, kind: .effectResult(effectId: try DemoTourJSON.parseEffectId(effectIdValue), event: try DemoTourJSON.parseEvent(eventValue)), expected: expected)
        default:
            throw DemoTourError.unknownKind(kindString)
        }
    }

    private static func parseBody(_ value: Any?) throws -> Data {
        guard let value else { return Data() }
        if let bytes = value as? [NSNumber] {
            return Data(bytes.map { UInt8($0.intValue) })
        }
        if let string = value as? String {
            return Data(string.utf8)
        }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            return data
        }
        return Data()
    }
}
