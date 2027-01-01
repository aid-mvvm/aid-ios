import SwiftUI
import ItemsSampleApp

@main
struct ItemsSampleApplication: App {
    private let controller: ItemsSampleController?
    private let errorMessage: String?

    init() {
        if ProcessInfo.processInfo.arguments.contains("--demo-tour") {
            do {
                controller = try ItemsSampleController.makeDemoTour()
                errorMessage = nil
            } catch {
                controller = nil
                errorMessage = "Demo tour could not be started: \(error.localizedDescription)"
            }
        } else {
            do {
                controller = try ItemsSampleController()
                errorMessage = nil
            } catch {
                controller = nil
                errorMessage = "The sample app could not be started: \(error.localizedDescription)"
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            if let controller {
                ItemsRootView(controller: controller)
            } else {
                Text(errorMessage ?? "The sample app could not be started.")
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(24)
            }
        }
    }
}
