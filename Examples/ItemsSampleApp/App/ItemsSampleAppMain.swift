import SwiftUI
import ItemsSampleApp

@main
struct ItemsSampleApplication: App {
    @StateObject private var controller: ItemsSampleController

    init() {
        _controller = StateObject(wrappedValue: try! ItemsSampleController())
    }

    var body: some Scene {
        WindowGroup {
            ItemsRootView(controller: controller)
        }
    }
}
