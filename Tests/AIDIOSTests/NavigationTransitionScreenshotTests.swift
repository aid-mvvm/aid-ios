import XCTest
import SwiftUI
import Foundation
import ImageIO
import UniformTypeIdentifiers
import AIDIOS

@MainActor
final class NavigationTransitionScreenshotTests: XCTestCase {
    private func renderImage<Content: View>(
        _ content: Content, colorScheme: ColorScheme
    ) -> CGImage? {
        let renderer = ImageRenderer(
            content: content
                .preferredColorScheme(colorScheme)
                .environment(\.colorScheme, colorScheme)
        )
        renderer.scale = 2.0
        return renderer.cgImage
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else {
            XCTFail("Failed to create image destination for \(url.path)")
            return
        }
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func assertFileExistsAndNonEmpty(_ url: URL) {
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        if let attributes = try? FileManager.default.attributesOfItem(
            atPath: url.path
        ), let size = attributes[.size] as? NSNumber {
            XCTAssertGreaterThan(size.intValue, 0)
        } else {
            XCTFail("Missing file size for \(url.path)")
        }
    }

    private func placeholder(
        title: String, color: Color
    ) -> some View {
        ZStack {
            color
            Text(title)
                .font(.largeTitle)
                .foregroundColor(.white)
        }
    }

    private func containerView() -> some View {
        ClientCoreNavigationTransitionContainer<String, AnyView, AnyView>(
            stack: ["root", "detail"],
            root: { _ in
                AnyView(self.placeholder(title: "Root", color: .blue))
            },
            destination: { _ in
                AnyView(self.placeholder(title: "Detail", color: .green))
            },
            resolved: nil,
            shouldAnimate: false,
            viewRegistry: nil,
            popAction: {},
            swipePopAction: {}
        )
        .frame(width: 390, height: 844)
    }

    func testRenderLightAndDarkModeScreenshots() throws {
        let lightImage = renderImage(containerView(), colorScheme: .light)
        let darkImage = renderImage(containerView(), colorScheme: .dark)
        XCTAssertNotNil(lightImage)
        XCTAssertNotNil(darkImage)

        guard let screenshotDirectoryPath = ProcessInfo.processInfo
            .environment["AID_SCREENSHOT_DIR"],
            !screenshotDirectoryPath.isEmpty,
            let lightImage,
            let darkImage else {
            return
        }

        let directoryURL = URL(fileURLWithPath: screenshotDirectoryPath)
        try FileManager.default.createDirectory(
            at: directoryURL, withIntermediateDirectories: true
        )

        let lightURL = directoryURL.appendingPathComponent(
            "navigation-transition-light.png"
        )
        let darkURL = directoryURL.appendingPathComponent(
            "navigation-transition-dark.png"
        )

        try writePNG(lightImage, to: lightURL)
        try writePNG(darkImage, to: darkURL)

        assertFileExistsAndNonEmpty(lightURL)
        assertFileExistsAndNonEmpty(darkURL)
    }
}
