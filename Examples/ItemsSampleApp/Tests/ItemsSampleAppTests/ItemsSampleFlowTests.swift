import XCTest
import SwiftUI
import Foundation
import ImageIO
import UniformTypeIdentifiers
import AIDIOS
import SampleClientCoreBindings
import ItemsSampleApp

@MainActor
final class ItemsSampleFlowTests: XCTestCase {
    private func renderImage<Content: View>(_ content: Content, colorScheme: ColorScheme) -> CGImage? {
        let renderer = ImageRenderer(content: content.preferredColorScheme(colorScheme).environment(\.colorScheme, colorScheme))
        renderer.scale = 2.0
        return renderer.cgImage
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            XCTFail("Failed to create image destination for \(url.path)")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func assertFileExistsAndNonEmpty(_ url: URL) {
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? NSNumber {
            XCTAssertGreaterThan(size.intValue, 0)
        } else {
            XCTFail("Missing file size for \(url.path)")
        }
    }

    func testMainListDetailAndBackFlow() throws {
        let pendingController = try ItemsSampleController(mode: .success)
        try pendingController.loadList(executeEffects: false)
        if case .loading = pendingController.store.state.list {
        } else {
            XCTFail("Expected list state to be .loading, got \(pendingController.store.state.list)")
        }

        let controller = try ItemsSampleController(mode: .success)
        try controller.loadList()
        if case .loaded(let items) = controller.store.state.list {
            XCTAssertEqual(items.count, 3)
            XCTAssertEqual(items.map(\.id), ["item-1", "item-2", "item-3"])
        } else {
            XCTFail("Expected list state to be .loaded, got \(controller.store.state.list)")
        }
        XCTAssertEqual(controller.adapter.rootRoute, .list)
        XCTAssertTrue(controller.adapter.path.isEmpty)

        try controller.openItem("item-1")
        XCTAssertEqual(controller.adapter.path, [.detail(itemId: "item-1")])
        if case .loaded(let item) = controller.store.state.detail {
            XCTAssertEqual(item.id, "item-1")
        } else {
            XCTFail("Expected detail state to be .loaded, got \(controller.store.state.detail)")
        }

        controller.goBack()
        XCTAssertTrue(controller.adapter.path.isEmpty)
        XCTAssertEqual(controller.adapter.navigationState.currentRoute, .list)
    }

    func testEmptyListState() throws {
        let controller = try ItemsSampleController(mode: .empty)
        try controller.loadList()
        if case .empty = controller.store.state.list {
        } else {
            XCTFail("Expected list state to be .empty, got \(controller.store.state.list)")
        }
    }

    func testListAndDetailErrorStates() throws {
        let controller = try ItemsSampleController(mode: .error)
        try controller.loadList()
        if case .error(let message) = controller.store.state.list {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected list state to be .error, got \(controller.store.state.list)")
        }

        try controller.openItem("item-1")
        if case .error(let itemId, let message) = controller.store.state.detail {
            XCTAssertEqual(itemId, "item-1")
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected detail state to be .error, got \(controller.store.state.detail)")
        }
    }

    func testDeepLinkOpensDetailScreen() throws {
        let controller = try ItemsSampleController(mode: .success)
        try controller.openDeepLink(URL(string: "aid://items/detail?id=item-2")!)
        XCTAssertEqual(controller.adapter.navigationState.currentRoute, .detail(itemId: "item-2"))
        XCTAssertEqual(controller.adapter.path, [.detail(itemId: "item-2")])
        if case .loaded(let item) = controller.store.state.detail {
            XCTAssertEqual(item.id, "item-2")
        } else {
            XCTFail("Expected detail state to be .loaded, got \(controller.store.state.detail)")
        }

        controller.goBack()
        XCTAssertTrue(controller.adapter.path.isEmpty)
    }

    func testCloseCancelsOutstandingLoadingEffect() throws {
        let controller = try ItemsSampleController(mode: .success)
        try controller.loadList(executeEffects: false)
        let cancelled = controller.close()
        XCTAssertFalse(cancelled.isEmpty)
        XCTAssertTrue(controller.store.isClosed)
    }

    func testRenderLightAndDarkModeScreenshots() throws {
        let controller = try ItemsSampleController(mode: .success)
        try controller.loadList()

        let listView = ItemsScreenPreviewFrame(title: "Items", showBack: false) {
            ItemsListView(controller: controller, scrollable: false)
        }
        let listLightImage = renderImage(listView, colorScheme: .light)
        let listDarkImage = renderImage(listView, colorScheme: .dark)
        XCTAssertNotNil(listLightImage)
        XCTAssertNotNil(listDarkImage)

        try controller.openItem("item-2")
        let detailView = ItemsScreenPreviewFrame(title: "Item Detail", showBack: true) {
            ItemDetailView(itemId: "item-2", controller: controller, scrollable: false)
        }
        let detailLightImage = renderImage(detailView, colorScheme: .light)
        let detailDarkImage = renderImage(detailView, colorScheme: .dark)
        XCTAssertNotNil(detailLightImage)
        XCTAssertNotNil(detailDarkImage)

        guard let screenshotDirectoryPath = ProcessInfo.processInfo.environment["AID_SCREENSHOT_DIR"],
              !screenshotDirectoryPath.isEmpty,
              let listLightImage,
              let listDarkImage,
              let detailLightImage,
              let detailDarkImage else {
            return
        }

        let directoryURL = URL(fileURLWithPath: screenshotDirectoryPath)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        let listLightURL = directoryURL.appendingPathComponent("items-list-light.png")
        let listDarkURL = directoryURL.appendingPathComponent("items-list-dark.png")
        let detailLightURL = directoryURL.appendingPathComponent("items-detail-light.png")
        let detailDarkURL = directoryURL.appendingPathComponent("items-detail-dark.png")

        try writePNG(listLightImage, to: listLightURL)
        try writePNG(listDarkImage, to: listDarkURL)
        try writePNG(detailLightImage, to: detailLightURL)
        try writePNG(detailDarkImage, to: detailDarkURL)

        assertFileExistsAndNonEmpty(listLightURL)
        assertFileExistsAndNonEmpty(listDarkURL)
        assertFileExistsAndNonEmpty(detailLightURL)
        assertFileExistsAndNonEmpty(detailDarkURL)
    }
}
