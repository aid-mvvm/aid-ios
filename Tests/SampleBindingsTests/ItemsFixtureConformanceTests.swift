import AIDIOS
import Foundation
import XCTest
import SampleClientCoreBindings

// Local binding so fixtures are replayed through the AIDIOS wrapper
// (`ClientCoreStore` / `ClientCoreBinding`) and the generated `ItemsApp`.
extension ItemsSnapshot: ClientCoreSnapshot {}

struct ItemsFixtureBinding: ClientCoreBinding {
    typealias Snapshot = ItemsSnapshot
    typealias Event = ItemsEvent
    typealias DispatchOutcome = ItemsDispatchOutcome
    typealias ObserverToken = ObserverId
    typealias CancelEffect = SampleClientCoreBindings.CancelEffect
    typealias Failure = ItemsError

    let app: ItemsApp

    func snapshot() -> Snapshot { app.snapshot() }
    func dispatch(event: Event) throws -> DispatchOutcome { try app.dispatch(event: event) }
    func addSnapshotObserver(_ onSnapshot: @escaping @Sendable (Snapshot) -> Void) -> ObserverToken {
        let bridge = ItemsFixtureObserverBridge(handler: onSnapshot)
        return app.addObserver(observer: bridge)
    }
    func removeSnapshotObserver(_ token: ObserverToken) -> Bool { app.removeObserver(observerId: token) }
    func close() -> [CancelEffect] { app.close() }
    func submitEffectResult(effectId: EffectId, event: ItemsEvent) throws -> ItemsDispatchOutcome {
        try app.submitEffectResult(effectId: effectId, event: event)
    }
    func submitApiResponse(effectId: EffectId, response: ApiResponse) throws -> ItemsDispatchOutcome {
        try app.submitApiResponse(effectId: effectId, response: response)
    }
    func navigationState() -> ItemsNavigationState { app.navigationState() }
}

final class ItemsFixtureObserverBridge: ItemsStateObserver, @unchecked Sendable {
    private let handler: @Sendable (ItemsSnapshot) -> Void
    init(handler: @escaping @Sendable (ItemsSnapshot) -> Void) { self.handler = handler }
    func onSnapshot(snapshot: ItemsSnapshot) { handler(snapshot) }
}

@MainActor
final class ItemsFixtureConformanceTests: XCTestCase {
    private func fixtureDirectory() -> URL {
        // Tests/SampleBindingsTests/<this file> -> repo root -> fixtures/items
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("fixtures/items", isDirectory: true)
    }

    func testAllItemsFixtures() throws {
        let directory = fixtureDirectory()
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(urls.isEmpty, "No fixtures found under \(directory.path)")
        let contentsBefore = try urls.reduce(into: [URL: Data]()) { $0[$1] = try Data(contentsOf: $1) }
        var failedFixtures: [String] = []
        for url in urls {
            let data = try Data(contentsOf: url)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                XCTFail("\(url.lastPathComponent): fixture root is not a JSON object"); failedFixtures.append(url.lastPathComponent); continue
            }
            let name = (root["name"] as? String) ?? url.lastPathComponent
            if !replay(fixture: root, name: name) { failedFixtures.append(name) }
        }
        for (url, before) in contentsBefore {
            let after = try Data(contentsOf: url)
            if after != before { XCTFail("\(url.lastPathComponent): fixture contents changed during test run") }
        }
        if !failedFixtures.isEmpty {
            XCTFail("Failing fixtures: \(failedFixtures.sorted().joined(separator: ", "))")
        }
    }

    // MARK: - Replay

    private func replay(fixture: [String: Any], name: String) -> Bool {
        guard let app = try? ItemsApp(config: config(from: fixture)) else {
            XCTFail("\(name): failed to create ItemsApp"); return false
        }
        let binding = ItemsFixtureBinding(app: app)
        let store = ClientCoreStore(binding: binding)

        if let initialState = fixture["initial_state"] as? [String: Any],
           !assertJSONEqual(actual: stateJSON(store.snapshot.state), expected: initialState, context: "\(name) initial_state") { return false }
        if let initialNav = fixture["initial_navigation"] as? [String: Any],
           !assertJSONEqual(actual: navigationJSON(app.navigationState()), expected: initialNav, context: "\(name) initial_navigation") { return false }

        guard let steps = fixture["steps"] as? [[String: Any]] else {
            XCTFail("\(name): missing steps array"); return false
        }
        for (index, step) in steps.enumerated() {
            let label = (step["label"] as? String) ?? "unnamed step"
            guard let input = step["input"] as? [String: Any], let expected = step["expected"] as? [String: Any] else {
                XCTFail("\(name) step \(index) [\(label)]: malformed step"); return false
            }
            if !replayStep(input: input, expected: expected, label: label, name: name, stepIndex: index, store: store, binding: binding, app: app) { return false }
        }
        return true
    }

    private func config(from fixture: [String: Any]) -> SampleConfig {
        guard let config = fixture["config"] as? [String: Any] else {
            return SampleConfig(apiBaseUrl: "https://example.test", environment: "test", maxItems: 10)
        }
        func string(_ keys: [String]) -> String {
            for key in keys { if let value = config[key] as? String { return value } }
            return ""
        }
        func uint32(_ keys: [String]) -> UInt32 {
            for key in keys {
                if let value = config[key] as? NSNumber { return value.uint32Value }
                if let value = config[key] as? UInt32 { return value }
                if let value = config[key] as? Int { return UInt32(value) }
            }
            return 10
        }
        return SampleConfig(
            apiBaseUrl: string(["api_base_url", "apiBaseUrl", "base_url", "baseUrl"]),
            environment: string(["environment"]),
            maxItems: uint32(["max_items", "maxItems"])
        )
    }

    private func replayStep(input: [String: Any], expected: [String: Any], label: String, name: String, stepIndex: Int,
                            store: ClientCoreStore<ItemsFixtureBinding>, binding: ItemsFixtureBinding, app: ItemsApp) -> Bool {
        let context = "\(name) step \(stepIndex) [\(label)]"
        switch input["kind"] as? String {
        case "event":
            guard let eventJSON = input["event"] as? [String: Any] else { XCTFail("\(context): missing event"); return false }
            do {
                let outcome = try store.dispatch(parseEvent(eventJSON, context: context))
                return checkOutcome(outcome, expected: expected, context: context, app: app)
            } catch {
                return checkError(error, expected: expected, context: context, store: store, app: app)
            }
        case "effect_result":
            guard let effectId = (input["effect_id"] as? [String: Any])?["value"] as? String,
                  let eventJSON = input["event"] as? [String: Any] else { XCTFail("\(context): malformed effect_result"); return false }
            do {
                let outcome = try binding.submitEffectResult(effectId: EffectId(value: effectId), event: parseEvent(eventJSON, context: context))
                store.refreshSnapshot()
                return checkOutcome(outcome, expected: expected, context: context, app: app)
            } catch {
                return checkError(error, expected: expected, context: context, store: store, app: app)
            }
        case "api_response":
            guard let effectId = (input["effect_id"] as? [String: Any])?["value"] as? String,
                  let responseJSON = input["response"] as? [String: Any] else { XCTFail("\(context): malformed api_response"); return false }
            do {
                let outcome = try binding.submitApiResponse(effectId: EffectId(value: effectId), response: parseApiResponse(responseJSON, effectId: EffectId(value: effectId), context: context))
                store.refreshSnapshot()
                return checkOutcome(outcome, expected: expected, context: context, app: app)
            } catch {
                return checkError(error, expected: expected, context: context, store: store, app: app)
            }
        case "close_screen":
            let cancelled = store.close()
            if let expectedState = expected["state"] as? [String: Any],
               !assertJSONEqual(actual: stateJSON(store.snapshot.state), expected: expectedState, context: "\(context) state") { return false }
            if let expectedNav = expected["navigation"] as? [String: Any],
               !assertJSONEqual(actual: navigationJSON(app.navigationState()), expected: expectedNav, context: "\(context) navigation") { return false }
            if let expectedCancelled = expected["cancelled_effects"] as? [[String: Any]],
               !assertJSONEqual(actual: cancelled.map(cancelJSON), expected: expectedCancelled, context: "\(context) cancelled_effects") { return false }
            if let expectedEffects = expected["effects"] as? [[String: Any]],
               !assertJSONEqual(actual: [], expected: expectedEffects, context: "\(context) effects") { return false }
            if let ignored = expected["ignored"] as? Bool, ignored != false {
                XCTFail("\(context): expected ignored=\(ignored) for close_screen"); return false
            }
            return true
        default:
            XCTFail("\(context): unsupported input kind \(input["kind"] ?? "nil")"); return false
        }
    }

    private func checkOutcome(_ outcome: ItemsDispatchOutcome, expected: [String: Any], context: String, app: ItemsApp) -> Bool {
        if let errorValue = expected["error"], !(errorValue is NSNull) {
            XCTFail("\(context): expected error \(String(describing: errorValue)), but call succeeded"); return false
        }
        if let expectedState = expected["state"] as? [String: Any],
           !assertJSONEqual(actual: stateJSON(outcome.snapshot.state), expected: expectedState, context: "\(context) state") { return false }
        if let expectedEffects = expected["effects"] as? [[String: Any]],
           !assertJSONEqual(actual: outcome.effects.map(effectJSON), expected: expectedEffects, context: "\(context) effects") { return false }
        if let expectedNav = expected["navigation"] as? [String: Any],
           !assertJSONEqual(actual: navigationJSON(outcome.snapshot.state.navigation), expected: expectedNav, context: "\(context) navigation") { return false }
        if let ignored = expected["ignored"] as? Bool, ignored != outcome.ignored {
            XCTFail("\(context): ignored expected \(ignored), got \(outcome.ignored)"); return false
        }
        if let queued = expected["queued"] as? Bool, queued != outcome.queued {
            XCTFail("\(context): queued expected \(queued), got \(outcome.queued)"); return false
        }
        if let expectedCancelled = expected["cancelled_effects"] as? [[String: Any]],
           !assertJSONEqual(actual: outcome.cancelledEffects.map(cancelJSON), expected: expectedCancelled, context: "\(context) cancelled_effects") { return false }
        return true
    }

    private func checkError(_ error: any Error, expected: [String: Any], context: String, store: ClientCoreStore<ItemsFixtureBinding>, app: ItemsApp) -> Bool {
        guard let expectedError = expected["error"] as? [String: Any], let inner = expectedError["error"] as? [String: Any] else {
            XCTFail("\(context): dispatch threw \(error) but no expected error"); return false
        }
        let actual: [String: Any]
        if let clientError = error as? ClientCoreError<ItemsError> {
            guard case .domain(let domain) = clientError else { XCTFail("\(context): unmapped error \(clientError)"); return false }
            actual = errorJSON(domain)
        } else if let domain = error as? ItemsError {
            actual = errorJSON(domain)
        } else { XCTFail("\(context): unexpected error type \(type(of: error))"); return false }
        if !assertJSONEqual(actual: actual, expected: inner, context: "\(context) error") { return false }
        if let expectedState = expected["state"] as? [String: Any],
           !assertJSONEqual(actual: stateJSON(store.snapshot.state), expected: expectedState, context: "\(context) state") { return false }
        if let expectedNav = expected["navigation"] as? [String: Any],
           !assertJSONEqual(actual: navigationJSON(app.navigationState()), expected: expectedNav, context: "\(context) navigation") { return false }
        if let expectedEffects = expected["effects"] as? [[String: Any]],
           !assertJSONEqual(actual: [], expected: expectedEffects, context: "\(context) effects") { return false }
        return true
    }

    // MARK: - JSON comparison (first difference only)

    @discardableResult
    private func assertJSONEqual(actual: Any, expected: Any, context: String) -> Bool {
        if let diff = firstDifference(actual: actual, expected: expected, path: "$") {
            XCTFail("\(context): \(diff)"); return false
        }
        return true
    }

    private func firstDifference(actual: Any, expected: Any, path: String) -> String? {
        if actual is NSNull && expected is NSNull { return nil }
        if actual is NSNull || expected is NSNull {
            return "\(path): expected \(expected), got \(actual)"
        }
        if let a = actual as? [String: Any], let e = expected as? [String: Any] {
            for key in e.keys.sorted() where a[key] == nil { return "\(path).\(key): missing in actual (expected \(e[key]!))" }
            for key in a.keys.sorted() where e[key] == nil { return "\(path).\(key): unexpected in actual (\(a[key]!))" }
            for key in e.keys.sorted() { if let d = firstDifference(actual: a[key]!, expected: e[key]!, path: "\(path).\(key)") { return d } }
            return nil
        }
        if let a = actual as? [Any], let e = expected as? [Any] {
            guard a.count == e.count else { return "\(path): array count expected \(e.count), got \(a.count)" }
            for (i, pair) in zip(a, e).enumerated() { if let d = firstDifference(actual: pair.0, expected: pair.1, path: "\(path)[\(i)]") { return d } }
            return nil
        }
        // JSONSerialization yields NSNumber for numbers and booleans, while
        // generated types yield Swift Int/UInt32/Bool. Bridge both sides
        // through NSNumber (distinguishing Bool by its objCType) so
        // e.g. UInt32(2) matches JSON 2 and true matches JSON true.
        func asNumber(_ value: Any) -> NSNumber? {
            if value is Bool || value is NSNumber { return value as? NSNumber }
            switch value {
            case let intValue as Int: return NSNumber(value: intValue)
            case let uintValue as UInt32: return NSNumber(value: uintValue)
            case let uintValue as UInt: return NSNumber(value: uintValue)
            default: return nil
            }
        }
        if let a = asNumber(actual), let e = asNumber(expected) {
            let aIsBool = String(cString: a.objCType) == "c"
            let eIsBool = String(cString: e.objCType) == "c"
            if aIsBool == eIsBool && a == e { return nil }
            return "\(path): expected \(e), got \(a)"
        }
        if actual is String || expected is String {
            return (actual as? String) == (expected as? String)
                ? nil : "\(path): expected \(expected), got \(actual)"
        }
        return String(describing: actual) == String(describing: expected)
            ? nil : "\(path): expected \(expected), got \(actual)"
    }

    // MARK: - Parsing fixture events

    private func parseEvent(_ json: [String: Any], context: String) -> ItemsEvent {
        func str(_ key: String) -> String { (json[key] as? String) ?? "" }
        func summary(_ json: [String: Any]) -> ItemSummary { ItemSummary(id: json["id"] as? String ?? "", title: json["title"] as? String ?? "", subtitle: json["subtitle"] as? String ?? "") }
        func detail(_ json: [String: Any]) -> ItemDetail { ItemDetail(id: json["id"] as? String ?? "", title: json["title"] as? String ?? "", subtitle: json["subtitle"] as? String ?? "", body: json["body"] as? String ?? "") }
        switch json["kind"] as? String {
        case "load_list": return .loadList
        case "list_loaded": return .listLoaded(items: (json["items"] as? [[String: Any]] ?? []).map(summary))
        case "list_load_failed": return .listLoadFailed(message: str("message"))
        case "open_item": return .openItem(itemId: str("item_id"))
        case "load_detail": return .loadDetail(itemId: str("item_id"))
        case "detail_loaded": return .detailLoaded(item: detail(json["item"] as? [String: Any] ?? [:]))
        case "detail_load_failed": return .detailLoadFailed(itemId: str("item_id"), message: str("message"))
        case "navigate": return .navigate(action: parseNavigationAction(json["action"] as? [String: Any] ?? [:], context: context))
        case "back": return .back
        case "open_deep_link": return .openDeepLink(url: str("url"))
        case "select_tab": return .selectTab(tabId: tabId(json["tab_id"] as? [String: Any] ?? [:]))
        case "close_tab": return .closeTab(tabId: tabId(json["tab_id"] as? [String: Any] ?? [:]))
        case "close_other_tabs": return .closeOtherTabs(tabId: tabId(json["tab_id"] as? [String: Any] ?? [:]))
        case "reorder_tab":
            let toIndex = (json["to_index"] as? NSNumber)?.uint32Value ?? (json["toIndex"] as? NSNumber)?.uint32Value ?? 0
            return .reorderTab(tabId: tabId(json["tab_id"] as? [String: Any] ?? [:]), toIndex: toIndex)
        case "select_next_tab", "next_tab", "select_next": return .selectNextTab
        case "select_previous_tab", "previous_tab", "select_previous": return .selectPreviousTab
        default: XCTFail("\(context): unsupported event kind \(json["kind"] ?? "nil")"); return .loadList
        }
    }

    private func parseApiResponse(_ json: [String: Any], effectId: EffectId, context: String) -> ApiResponse {
        let status: UInt16 = (json["status"] as? NSNumber)?.uint16Value ?? (json["status"] as? Int).map(UInt16.init) ?? 200
        let headers = (json["headers"] as? [[String: Any]] ?? []).map {
            Header(name: $0["name"] as? String ?? "", value: $0["value"] as? String ?? "")
        }
        let body: Data
        if let bytes = json["body"] as? [Any] {
            body = Data(bytes.compactMap { ($0 as? NSNumber)?.uint8Value })
        } else {
            body = Data()
        }
        return ApiResponse(effectId: effectId, status: status, headers: headers, body: body)
    }

    private func tabId(_ json: [String: Any]) -> TabId {
        TabId(value: json["value"] as? String ?? "")
    }

    private func parseNavigationAction(_ json: [String: Any], context: String) -> ItemsNavigationAction {
        func route(_ json: [String: Any]) -> ItemsRoute {
            switch json["kind"] as? String { case "detail": return .detail(itemId: json["item_id"] as? String ?? ""); default: return .list }
        }
        func presentation(_ value: Any?) -> ModalPresentation {
            let kind: String?
            if let string = value as? String { kind = string }
            else if let object = value as? [String: Any] { kind = object["kind"] as? String }
            else { kind = nil }
            return kind == "full_screen" ? .fullScreen : .sheet
        }
        switch json["kind"] as? String {
        case "push": return .push(route: route(json["route"] as? [String: Any] ?? [:]))
        case "pop": return .pop
        case "back": return .back
        case "pop_to_root": return .popToRoot
        case "present_modal": return .presentModal(route: route(json["route"] as? [String: Any] ?? [:]), presentation: presentation(json["presentation"]))
        case "dismiss_modal": return .dismissModal
        case "reset": return .reset(root: route(json["root"] as? [String: Any] ?? [:]))
        default: XCTFail("\(context): unsupported navigation action \(json["kind"] ?? "nil")"); return .popToRoot
        }
    }

    // MARK: - Generated types -> fixture JSON shapes

    private func stateJSON(_ state: ItemsState) -> [String: Any] {
        ["list": listJSON(state.list), "detail": detailStatusJSON(state.detail),
         "active_list_effect_id": state.activeListEffectId.map { ["value": $0.value] as Any } ?? NSNull(),
         "active_detail_effect_id": state.activeDetailEffectId.map { ["value": $0.value] as Any } ?? NSNull(),
         "navigation": navigationJSON(state.navigation),
         "tabs": tabWorkspaceJSON(state.tabs)]
    }
    private func tabWorkspaceJSON(_ workspace: ItemsTabWorkspace) -> [String: Any] {
        ["active_tab": workspace.activeTab.map { ["value": $0.value] as Any } ?? NSNull(),
         "tabs": workspace.tabs.map(documentTabJSON)]
    }
    private func documentTabJSON(_ tab: ItemsDocumentTab) -> [String: Any] {
        ["id": ["value": tab.id.value], "title": tab.title, "pinned": tab.pinned,
         "navigation": navigationJSON(tab.navigation),
         "outstanding_effects": tab.outstandingEffects.map { ["value": $0.value] as [String: Any] },
         "detail": detailStatusJSON(tab.detail)]
    }
    private func listJSON(_ status: ItemsListStatus) -> [String: Any] {
        switch status {
        case .idle: return ["kind": "idle"]
        case .loading: return ["kind": "loading"]
        case .empty: return ["kind": "empty"]
        case .loaded(let items): return ["kind": "loaded", "items": items.map { ["id": $0.id, "title": $0.title, "subtitle": $0.subtitle] as [String: Any] }]
        case .error(let message): return ["kind": "error", "message": message]
        }
    }
    private func detailStatusJSON(_ status: ItemDetailStatus) -> [String: Any] {
        switch status {
        case .idle: return ["kind": "idle"]
        case .loading(let id): return ["kind": "loading", "item_id": id]
        case .loaded(let item): return ["kind": "loaded", "item": ["id": item.id, "title": item.title, "subtitle": item.subtitle, "body": item.body] as [String: Any]]
        case .error(let id, let message): return ["kind": "error", "item_id": id, "message": message]
        }
    }
    private func navigationJSON(_ nav: ItemsNavigationState) -> [String: Any] {
        ["active_tab": nav.activeTab.map { ["value": $0.value] as Any } ?? NSNull(),
         "active_stack": nav.activeStack.map(routeJSON), "modals": nav.modals.map(modalJSON),
         "current_route": routeJSON(nav.currentRoute), "serialized_current": serializedJSON(nav.serializedCurrent)]
    }
    private func routeJSON(_ route: ItemsRoute) -> [String: Any] {
        switch route { case .list: return ["kind": "list"]; case .detail(let id): return ["kind": "detail", "item_id": id] }
    }
    private func modalJSON(_ modal: ItemsModalEntry) -> [String: Any] {
        ["stack": modal.stack.map(routeJSON), "presentation": modal.presentation == .fullScreen ? "full_screen" : "sheet"]
    }
    private func serializedJSON(_ route: SerializedRoute) -> [String: Any] {
        ["path": route.path, "params": route.params.map { ["key": $0.key, "value": $0.value] as [String: Any] }]
    }
    private func effectJSON(_ effect: ItemsEffect) -> [String: Any] {
        switch effect {
        case .fetchList(let id, let request): return ["kind": "fetch_list", "effect_id": ["value": id.value], "request": requestJSON(request)]
        case .fetchDetail(let id, let itemId, let request): return ["kind": "fetch_detail", "effect_id": ["value": id.value], "item_id": itemId, "request": requestJSON(request)]
        }
    }
    private func requestJSON(_ request: ApiRequest) -> [String: Any] {
        ["effect_id": ["value": request.effectId.value],
         "method": ["kind": methodString(request.method)],
         "path": request.path,
         "headers": request.headers.map { ["name": $0.name, "value": $0.value] as [String: Any] },
         "body": request.body.map { $0.base64EncodedString() as Any } ?? NSNull()]
    }
    private func methodString(_ method: ApiMethod) -> String {
        switch method { case .get: return "get"; case .post: return "post"; case .put: return "put"; case .patch: return "patch"; case .delete: return "delete" }
    }
    private func cancelJSON(_ cancel: CancelEffect) -> [String: Any] { ["effect_id": ["value": cancel.effectId.value]] }

    private func errorJSON(_ error: ItemsError) -> [String: Any] {
        switch error {
        case .EmptyItemId: return ["kind": "empty_item_id"]
        case .InvalidConfig(let message): return ["kind": "invalid_config", "message": message]
        case .Core(let source): return ["kind": "core", "source": coreErrorJSON(source)]
        case .Router(let source): return ["kind": "router", "source": routerErrorJSON(source)]
        case .DeepLink(let source): return ["kind": "deep_link", "source": deepLinkErrorJSON(source)]
        }
    }
    private func coreErrorJSON(_ error: CoreError) -> [String: Any] {
        switch error {
        case .EmptyEffectId: return ["kind": "empty_effect_id"]
        case .DuplicateEffectId(let id): return ["kind": "duplicate_effect_id", "effect_id": id]
        case .InvalidApiRequest(let message): return ["kind": "invalid_api_request", "message": message]
        case .ResponseParseFailed(let message): return ["kind": "response_parse_failed", "message": message]
        case .ScreenClosed: return ["kind": "screen_closed"]
        }
    }
    private func routerErrorJSON(_ error: RouterError) -> [String: Any] {
        switch error {
        case .EmptyStack: return ["kind": "empty_stack"]
        case .EmptyTabId: return ["kind": "empty_tab_id"]
        case .DuplicateTabId(let id): return ["kind": "duplicate_tab_id", "tab_id": id]
        case .EmptyTabs: return ["kind": "empty_tabs"]
        case .TabsNotConfigured: return ["kind": "tabs_not_configured"]
        case .UnknownTab(let id): return ["kind": "unknown_tab", "tab_id": id]
        case .CannotPopRoot: return ["kind": "cannot_pop_root"]
        case .InvalidDepth(let depth, let current): return ["kind": "invalid_depth", "depth": depth, "current_depth": current]
        case .NoModalToDismiss: return ["kind": "no_modal_to_dismiss"]
        case .InvalidRoutePath(let path): return ["kind": "invalid_route_path", "path": path]
        case .EmptyRouteParamKey: return ["kind": "empty_route_param_key"]
        case .RouteDeserializationFailed(let message): return ["kind": "route_deserialization_failed", "message": message]
        case .UnknownRoute(let path): return ["kind": "unknown_route", "path": path]
        case .CannotClosePinnedTab: return ["kind": "cannot_close_pinned_tab"]
        case .NoActiveTab: return ["kind": "no_active_tab"]
        case .InvalidTabIndex(let index, let tabCount): return ["kind": "invalid_tab_index", "index": index, "tab_count": tabCount]
        case .DuplicateEffectId(let effectId): return ["kind": "duplicate_effect_id", "effect_id": effectId]
        case .EmptyEffectId: return ["kind": "empty_effect_id"]
        case .CannotReorderPinnedTab: return ["kind": "cannot_reorder_pinned_tab"]
        case .TabWorkspaceJson(let message): return ["kind": "tab_workspace_json", "message": message]
        }
    }
    private func deepLinkErrorJSON(_ error: DeepLinkError) -> [String: Any] {
        switch error {
        case .Malformed(let link, let message): return ["kind": "malformed", "link": link, "message": message]
        case .Unknown(let path): return ["kind": "unknown", "path": path]
        }
    }
}
