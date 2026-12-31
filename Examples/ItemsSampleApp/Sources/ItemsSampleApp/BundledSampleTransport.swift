import Foundation
import SampleClientCoreBindings

public enum SampleTransportMode: String, CaseIterable, Sendable, Equatable {
    case success
    case empty
    case error
}

public struct BundledSampleTransport: Sendable {
    public init() {}

    private static let listJSON = """
    [{"id":"item-1","title":"Sample Item 1","subtitle":"First sample item"},{"id":"item-2","title":"Sample Item 2","subtitle":"Second sample item"},{"id":"item-3","title":"Sample Item 3","subtitle":"Third sample item"}]
    """

    private static let detailJSONById: [String: String] = [
        "item-1": "{\"id\":\"item-1\",\"title\":\"Sample Item 1\",\"subtitle\":\"First sample item\",\"body\":\"This is the detailed body for sample item 1.\"}",
        "item-2": "{\"id\":\"item-2\",\"title\":\"Sample Item 2\",\"subtitle\":\"Second sample item\",\"body\":\"This is the detailed body for sample item 2.\"}",
        "item-3": "{\"id\":\"item-3\",\"title\":\"Sample Item 3\",\"subtitle\":\"Third sample item\",\"body\":\"This is the detailed body for sample item 3.\"}"
    ]

    public func execute(_ request: ApiRequest, mode: SampleTransportMode) -> ApiResponse {
        if mode == .error {
            return ApiResponse(
                effectId: request.effectId,
                status: 503,
                headers: [Header(name: "content-type", value: "application/json")],
                body: Data("{\"error\":\"Service unavailable\"}".utf8)
            )
        }

        let path = request.path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? request.path

        if path == "/items" {
            if mode == .empty {
                return ApiResponse(
                    effectId: request.effectId,
                    status: 200,
                    headers: [Header(name: "content-type", value: "application/json")],
                    body: Data("[]".utf8)
                )
            }
            return ApiResponse(
                effectId: request.effectId,
                status: 200,
                headers: [Header(name: "content-type", value: "application/json")],
                body: Data(Self.listJSON.utf8)
            )
        }

        if path.hasPrefix("/items/") {
            let itemId = String(path.dropFirst("/items/".count))
            if let detailJSON = Self.detailJSONById[itemId] {
                return ApiResponse(
                    effectId: request.effectId,
                    status: 200,
                    headers: [Header(name: "content-type", value: "application/json")],
                    body: Data(detailJSON.utf8)
                )
            }
            return ApiResponse(
                effectId: request.effectId,
                status: 404,
                headers: [Header(name: "content-type", value: "application/json")],
                body: Data("{\"error\":\"Not found\"}".utf8)
            )
        }

        return ApiResponse(
            effectId: request.effectId,
            status: 404,
            headers: [Header(name: "content-type", value: "application/json")],
            body: Data("{\"error\":\"Not found\"}".utf8)
        )
    }
}
