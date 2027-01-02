// DemoTourControlChannel implements the file-based control and host protocols
// used to drive the demo tour from XCUITests.
import Foundation

#if os(iOS)
import XCTest

@MainActor
public final class DemoTourControlChannel {
    public enum ControlError: Error, LocalizedError {
        case missingStatusFile
        case invalidStatusFile(String)
        case appError(String)
        case timeout(String)
        case hostRequestFailed(String)
        case invalidHostResponse(String)
        case writeFailed(String)

        public var errorDescription: String? {
            switch self {
            case .missingStatusFile:
                return "status.json was not found in the control directory"
            case .invalidStatusFile(let detail):
                return "status.json was invalid: \(detail)"
            case .appError(let message):
                return "Demo app reported an error: \(message)"
            case .timeout(let detail):
                return "Timed out waiting for \(detail)"
            case .hostRequestFailed(let message):
                return "Host request failed: \(message)"
            case .invalidHostResponse(let detail):
                return "host-response.json was invalid: \(detail)"
            case .writeFailed(let detail):
                return "Failed to write control file: \(detail)"
            }
        }
    }

    public struct Status {
        public let nextStep: Int
        public let completedScenes: [String]
        public let error: String?
        public let ack: Int
        public let finished: Bool
    }

    public let directory: URL

    private var nextAppCommandId = 1
    private var nextHostRequestId = 1

    public init(directory: URL) {
        self.directory = directory
    }

    private var statusURL: URL {
        directory.appendingPathComponent("status.json")
    }

    private var commandURL: URL {
        directory.appendingPathComponent("command.json")
    }

    private var hostRequestURL: URL {
        directory.appendingPathComponent("host-request.json")
    }

    private var hostResponseURL: URL {
        directory.appendingPathComponent("host-response.json")
    }

    public func readStatus() throws -> Status {
        guard FileManager.default.fileExists(atPath: statusURL.path) else {
            throw ControlError.missingStatusFile
        }
        let data: Data
        do {
            data = try Data(contentsOf: statusURL)
        } catch {
            throw ControlError.invalidStatusFile(error.localizedDescription)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ControlError.invalidStatusFile("top-level value is not a JSON object")
        }
        guard let nextStep = object["next_step"] as? Int else {
            throw ControlError.invalidStatusFile("missing or invalid next_step")
        }
        let completedScenes = (object["completed_scenes"] as? [String]) ?? []
        let error = object["error"] as? String
        let ack = (object["ack"] as? Int) ?? 0
        let finished = (object["finished"] as? Bool) ?? false
        return Status(
            nextStep: nextStep,
            completedScenes: completedScenes,
            error: error,
            ack: ack,
            finished: finished
        )
    }

    public func waitForStatus(
        timeout: TimeInterval = 20,
        description: String,
        predicate: (Status) -> Bool
    ) throws -> Status {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let status = try? readStatus() {
                if let error = status.error {
                    throw ControlError.appError(error)
                }
                if predicate(status) {
                    return status
                }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw ControlError.timeout(description)
    }

    public func waitForNextStep(_ expected: Int, timeout: TimeInterval = 20) throws -> Status {
        try waitForStatus(timeout: timeout, description: "next_step == \(expected)") { $0.nextStep == expected }
    }

    public func sendScriptedCommand(step: Int) throws {
        let id = nextAppCommandId
        nextAppCommandId += 1
        let payload: [String: Any] = [
            "id": id,
            "action": "scripted",
            "step": step
        ]
        try writeJSONAtomically(payload, to: commandURL)
    }

    public func sendHostRequest(_ payload: [String: Any]) throws -> [String: Any] {
        let id = nextHostRequestId
        nextHostRequestId += 1
        var request = payload
        request["id"] = id
        try writeJSONAtomically(request, to: hostRequestURL)
        return try waitForHostResponse(id: id)
    }

    public func requestScreenshot(filename: String) throws {
        let response = try sendHostRequest([
            "action": "screenshot",
            "filename": filename
        ])
        if let ok = response["ok"] as? Bool, !ok {
            let message = (response["error"] as? String) ?? "screenshot request was not ok"
            throw ControlError.hostRequestFailed(message)
        }
    }

    public func requestDeepLink(url: String) throws {
        let response = try sendHostRequest([
            "action": "deeplink",
            "url": url
        ])
        if let ok = response["ok"] as? Bool, !ok {
            let message = (response["error"] as? String) ?? "deeplink request was not ok"
            throw ControlError.hostRequestFailed(message)
        }
    }

    public func requestVideoStart() throws {
        let response = try sendHostRequest(["action": "video-start"])
        if let ok = response["ok"] as? Bool, !ok {
            let message = (response["error"] as? String) ?? "video-start request was not ok"
            throw ControlError.hostRequestFailed(message)
        }
    }

    public func requestVideoEnd() throws {
        let response = try sendHostRequest(["action": "video-end"])
        if let ok = response["ok"] as? Bool, !ok {
            let message = (response["error"] as? String) ?? "video-end request was not ok"
            throw ControlError.hostRequestFailed(message)
        }
    }

    public func writeJSONAtomically(_ object: [String: Any], to url: URL) throws {
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            try data.write(to: url, options: [.atomic])
        } catch {
            throw ControlError.writeFailed("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private func waitForHostResponse(id: Int, timeout: TimeInterval = 90) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: hostResponseURL.path),
               let data = try? Data(contentsOf: hostResponseURL),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let responseId = object["id"] as? Int,
               responseId == id {
                if let ok = object["ok"] as? Bool, !ok {
                    let message = (object["error"] as? String) ?? "host request \(id) failed"
                    throw ControlError.hostRequestFailed(message)
                }
                return object
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw ControlError.timeout("host-response.json with id \(id)")
    }
}
#endif
