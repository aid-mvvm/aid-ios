// Demo tour JSON parsing and conversion helpers.
import Foundation
import SampleClientCoreBindings

internal enum DemoTourError: Error, CustomStringConvertible, LocalizedError {
    case invalid(String)
    case unknownKind(String)
    case missingField(String)
    case failure(String)

    var description: String {
        switch self {
        case .invalid(let message): return message
        case .unknownKind(let kind): return "Unknown kind: \(kind)"
        case .missingField(let field): return "Missing field: \(field)"
        case .failure(let message): return message
        }
    }

    var errorDescription: String? { description }
}

internal enum DemoTourJSON {
    static func parseEvent(_ value: Any) throws -> ItemsEvent {
        guard let dict = value as? [String: Any] else {
            throw DemoTourError.invalid("Event must be an object")
        }
        guard let kind = dict["kind"] as? String else {
            throw DemoTourError.missingField("kind")
        }
        switch kind {
        case "load_list":
            return .loadList
        case "open_item":
            return .openItem(itemId: try stringField(dict, "item_id"))
        case "load_detail":
            return .loadDetail(itemId: try stringField(dict, "item_id"))
        case "back":
            return .back
        case "select_tab":
            return .selectTab(tabId: TabId(value: try stringField(dict, "tab_id")))
        case "close_tab":
            return .closeTab(tabId: TabId(value: try stringField(dict, "tab_id")))
        case "close_other_tabs":
            return .closeOtherTabs(tabId: TabId(value: try stringField(dict, "tab_id")))
        case "open_deep_link":
            return .openDeepLink(url: try stringField(dict, "url"))
        case "navigate":
            guard let actionValue = dict["action"] else {
                throw DemoTourError.missingField("action")
            }
            return .navigate(action: try parseNavigationAction(actionValue))
        case "list_load_failed":
            return .listLoadFailed(message: try stringField(dict, "message"))
        case "detail_load_failed":
            return .detailLoadFailed(itemId: try stringField(dict, "item_id"), message: try stringField(dict, "message"))
        case "restore_tabs":
            return .restoreTabs(json: try stringField(dict, "json"))
        case "select_next_tab":
            return .selectNextTab
        case "select_previous_tab":
            return .selectPreviousTab
        default:
            throw DemoTourError.unknownKind(kind)
        }
    }

    static func parseNavigationAction(_ value: Any) throws -> ItemsNavigationAction {
        guard let dict = value as? [String: Any] else {
            throw DemoTourError.invalid("Navigation action must be an object")
        }
        guard let kind = dict["kind"] as? String else {
            throw DemoTourError.missingField("kind")
        }
        switch kind {
        case "push":
            return .push(route: try parseRoute(dict["route"]))
        case "pop":
            return .pop
        case "back":
            return .back
        case "pop_to_root", "popToRoot":
            return .popToRoot
        case "present_modal":
            return .presentModal(route: try parseRoute(dict["route"]), presentation: try parsePresentation(dict["presentation"]))
        case "dismiss_modal":
            return .dismissModal
        case "reset":
            return .reset(root: try parseRoute(dict["root"] ?? dict["route"]))
        default:
            throw DemoTourError.unknownKind(kind)
        }
    }

    static func parseRoute(_ value: Any?) throws -> ItemsRoute {
        guard let value else { throw DemoTourError.missingField("route") }
        guard let dict = value as? [String: Any], let kind = dict["kind"] as? String else {
            throw DemoTourError.invalid("Route must be an object with kind")
        }
        switch kind {
        case "list":
            return .list
        case "detail":
            return .detail(itemId: try stringField(dict, "item_id"))
        default:
            throw DemoTourError.unknownKind(kind)
        }
    }

    static func parsePresentation(_ value: Any?) throws -> ModalPresentation {
        guard let value else { throw DemoTourError.missingField("presentation") }
        if let string = value as? String {
            switch string {
            case "sheet": return .sheet
            case "full_screen", "fullScreen", "full-screen": return .fullScreen
            default: throw DemoTourError.unknownKind(string)
            }
        }
        if let dict = value as? [String: Any], let kind = dict["kind"] as? String {
            switch kind {
            case "sheet": return .sheet
            case "full_screen", "fullScreen", "full-screen": return .fullScreen
            default: throw DemoTourError.unknownKind(kind)
            }
        }
        throw DemoTourError.invalid("Invalid presentation")
    }

    static func parseTabId(_ value: Any?) throws -> TabId {
        if let string = value as? String { return TabId(value: string) }
        if let dict = value as? [String: Any], let v = dict["value"] as? String { return TabId(value: v) }
        throw DemoTourError.invalid("Invalid tab id")
    }

    static func parseEffectId(_ value: Any?) throws -> EffectId {
        if let string = value as? String { return EffectId(value: string) }
        if let dict = value as? [String: Any], let v = dict["value"] as? String { return EffectId(value: v) }
        throw DemoTourError.invalid("Invalid effect id")
    }

    static func stringField(_ dict: [String: Any], _ key: String) throws -> String {
        if let value = dict[key] as? String { return value }
        if let value = dict[key] as? [String: Any], let v = value["value"] as? String { return v }
        throw DemoTourError.missingField(key)
    }

    static func normalizeDeepLink(_ url: String) -> String {
        guard let components = URLComponents(string: url), components.scheme == "aid", components.host == "items" else {
            return url
        }
        var built = "https://example.com/items" + components.path
        if let query = components.query, !query.isEmpty {
            built += "?" + query
        }
        return built
    }

    static func eventsEqual(_ lhs: ItemsEvent, _ rhs: ItemsEvent) -> Bool {
        if case .openDeepLink(let a) = lhs, case .openDeepLink(let b) = rhs {
            return normalizeDeepLink(a) == normalizeDeepLink(b)
        }
        return lhs == rhs
    }

    static func stateJSON(_ state: ItemsState) -> [String: Any] {
        return [
            "list": listJSON(state.list),
            "detail": detailJSON(state.detail),
            "active_list_effect_id": optionalEffectIdJSON(state.activeListEffectId),
            "active_detail_effect_id": optionalEffectIdJSON(state.activeDetailEffectId),
            "navigation": navigationJSON(state.navigation),
            "tabs": tabsJSON(state.tabs)
        ]
    }

    static func listJSON(_ status: ItemsListStatus) -> [String: Any] {
        switch status {
        case .idle: return ["kind": "idle"]
        case .loading: return ["kind": "loading"]
        case .empty: return ["kind": "empty"]
        case .loaded(let items):
            return ["kind": "loaded", "items": items.map { item -> [String: Any] in ["id": item.id, "title": item.title, "subtitle": item.subtitle] }]
        case .error(let message): return ["kind": "error", "message": message]
        }
    }

    static func detailJSON(_ status: ItemDetailStatus) -> [String: Any] {
        switch status {
        case .idle: return ["kind": "idle"]
        case .loading(let itemId): return ["kind": "loading", "item_id": itemId]
        case .loaded(let item):
            return ["kind": "loaded", "item": ["id": item.id, "title": item.title, "subtitle": item.subtitle, "body": item.body] as [String: Any]]
        case .error(let itemId, let message): return ["kind": "error", "item_id": itemId, "message": message]
        }
    }

    static func navigationJSON(_ navigation: ItemsNavigationState) -> [String: Any] {
        return [
            "active_tab": optionalTabIdJSON(navigation.activeTab),
            "active_stack": navigation.activeStack.map { routeJSON($0) },
            "modals": navigation.modals.map { modal -> [String: Any] in ["stack": modal.stack.map { routeJSON($0) }, "presentation": ["kind": presentationString(modal.presentation)] as [String: Any]] },
            "current_route": routeJSON(navigation.currentRoute),
            "serialized_current": ["path": navigation.serializedCurrent.path, "params": navigation.serializedCurrent.params.map { param -> [String: Any] in ["key": param.key, "value": param.value] }] as [String: Any]
        ]
    }

    static func tabsJSON(_ workspace: ItemsTabWorkspace) -> [String: Any] {
        return [
            "active_tab": optionalTabIdJSON(workspace.activeTab),
            "tabs": workspace.tabs.map { tab -> [String: Any] in
                [
                    "id": ["value": tab.id.value] as [String: Any],
                    "title": tab.title,
                    "pinned": tab.pinned,
                    "navigation": navigationJSON(tab.navigation),
                    "outstanding_effects": tab.outstandingEffects.map { effectId -> [String: Any] in ["value": effectId.value] },
                    "detail": detailJSON(tab.detail)
                ]
            }
        ]
    }

    static func routeJSON(_ route: ItemsRoute) -> [String: Any] {
        switch route {
        case .list: return ["kind": "list"]
        case .detail(let itemId): return ["kind": "detail", "item_id": itemId]
        }
    }

    static func effectJSON(_ effect: ItemsEffect) -> [String: Any] {
        switch effect {
        case .fetchList(let effectId, let request):
            return ["kind": "fetch_list", "effect_id": ["value": effectId.value] as [String: Any], "request": requestJSON(request)]
        case .fetchDetail(let effectId, let itemId, let request):
            return ["kind": "fetch_detail", "effect_id": ["value": effectId.value] as [String: Any], "item_id": itemId, "request": requestJSON(request)]
        }
    }

    static func requestJSON(_ request: ApiRequest) -> [String: Any] {
        return [
            "body": request.body.map { Array($0) } as Any? ?? NSNull(),
            "effect_id": ["value": request.effectId.value] as [String: Any],
            "headers": request.headers.map { header -> [String: Any] in ["name": header.name, "value": header.value] },
            "method": ["kind": methodString(request.method)] as [String: Any],
            "path": request.path
        ]
    }

    static func cancelledEffectJSON(_ effect: CancelEffect) -> [String: Any] {
        return ["effect_id": ["value": effect.effectId.value] as [String: Any]]
    }

    static func optionalEffectIdJSON(_ id: EffectId?) -> Any {
        guard let id else { return NSNull() }
        return ["value": id.value]
    }

    static func optionalTabIdJSON(_ id: TabId?) -> Any {
        guard let id else { return NSNull() }
        return ["value": id.value]
    }

    static func presentationString(_ presentation: ModalPresentation) -> String {
        switch presentation {
        case .sheet: return "sheet"
        case .fullScreen: return "full_screen"
        }
    }

    static func methodString(_ method: ApiMethod) -> String {
        switch method {
        case .get: return "get"
        case .post: return "post"
        case .put: return "put"
        case .patch: return "patch"
        case .delete: return "delete"
        }
    }

    static func jsonEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        if let lhsData = canonicalData(lhs), let rhsData = canonicalData(rhs) {
            return lhsData == rhsData
        }
        if let lhsDict = lhs as? NSDictionary, let rhsDict = rhs as? NSDictionary {
            return lhsDict.isEqual(rhsDict)
        }
        if let lhsArray = lhs as? NSArray, let rhsArray = rhs as? NSArray {
            return lhsArray.isEqual(rhsArray)
        }
        return false
    }

    static func canonicalData(_ value: Any) -> Data? {
        let normalized = normalizeForCanonical(value)
        return try? JSONSerialization.data(withJSONObject: normalized, options: [.sortedKeys, .fragmentsAllowed])
    }

    static func normalizeForCanonical(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            return dict.mapValues { normalizeForCanonical($0) }
        }
        if let array = value as? [Any] {
            return array.map { normalizeForCanonical($0) }
        }
        if let number = value as? NSNumber {
            if number.doubleValue.truncatingRemainder(dividingBy: 1) == 0 {
                return Int(number.intValue)
            }
            return number.doubleValue
        }
        return value
    }
}
