import XCTest
@testable import AIDIOS

@MainActor
final class NavigationTransitionDiagnosticsTests: XCTestCase {
    func testDisabledByDefaultAndRecordsNothingWhileDisabled() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        XCTAssertFalse(diagnostics.isEnabled)
        diagnostics.beginTransition(sequenceId: 1, refreshRate: 60)
        diagnostics.recordFrameInterval(100)
        diagnostics.endTransition()
        XCTAssertNil(diagnostics.latestReport)
        XCTAssertEqual(diagnostics.currentReport.frameCount, 0)
        XCTAssertEqual(diagnostics.currentReport.missedFrameCount, 0)
    }

    func testEnableAndDisable() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        XCTAssertTrue(diagnostics.isEnabled)
        diagnostics.disable()
        XCTAssertFalse(diagnostics.isEnabled)
    }

    func testFrameBudgetFor60Hz() {
        XCTAssertEqual(
            ClientCoreTransitionDiagnostics.frameBudgetMs(forRefreshRate: 60),
            1000.0 / 60.0,
            accuracy: 0.0001
        )
    }

    func testFrameBudgetFor120Hz() {
        XCTAssertEqual(
            ClientCoreTransitionDiagnostics.frameBudgetMs(forRefreshRate: 120),
            1000.0 / 120.0,
            accuracy: 0.0001
        )
    }

    func testMissedFrameCountingFromFedIntervals() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 2, refreshRate: 60)
        diagnostics.recordFrameInterval(16.7)
        diagnostics.recordFrameInterval(30)
        diagnostics.recordFrameInterval(8)
        diagnostics.recordFrameInterval(26)
        diagnostics.endTransition()
        let report = diagnostics.latestReport
        XCTAssertEqual(report?.frameCount, 4)
        XCTAssertEqual(report?.missedFrameCount, 2)
        XCTAssertEqual(report?.longestFrameIntervalMs, 30)
        XCTAssertEqual(report?.missedFrameRatio ?? 0, 0.5, accuracy: 0.0001)
    }

    func testStallCountingAt50Ms() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 3, refreshRate: 60)
        diagnostics.recordFrameInterval(49.9)
        diagnostics.recordFrameInterval(50)
        diagnostics.recordFrameInterval(100)
        diagnostics.endTransition()
        XCTAssertEqual(diagnostics.latestReport?.mainThreadStallCount, 2)
    }

    func test99PercentOnTimeCalculationPasses() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 4, refreshRate: 60)
        for _ in 0..<99 {
            diagnostics.recordFrameInterval(16)
        }
        diagnostics.recordFrameInterval(30)
        diagnostics.endTransition()
        XCTAssertEqual(diagnostics.latestReport?.frameCount, 100)
        XCTAssertEqual(diagnostics.latestReport?.missedFrameCount, 1)
        XCTAssertTrue(diagnostics.latestReport?.isAtLeast99PercentOnTime ?? false)
    }

    func test99PercentOnTimeCalculationFails() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 5, refreshRate: 60)
        for _ in 0..<98 {
            diagnostics.recordFrameInterval(16)
        }
        diagnostics.recordFrameInterval(30)
        diagnostics.recordFrameInterval(30)
        diagnostics.endTransition()
        XCTAssertFalse(diagnostics.latestReport?.isAtLeast99PercentOnTime ?? true)
    }

    func testRefreshRateIsRecorded() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 6, refreshRate: 120)
        diagnostics.recordFrameInterval(8.3)
        diagnostics.endTransition()
        XCTAssertEqual(diagnostics.latestReport?.refreshRate, 120)
        XCTAssertEqual(diagnostics.latestReport?.missedFrameCount, 0)
    }

    func testResetClearsLatestReportAndCounters() {
        let diagnostics = ClientCoreTransitionDiagnostics()
        diagnostics.enable()
        diagnostics.beginTransition(sequenceId: 7, refreshRate: 60)
        diagnostics.recordFrameInterval(30)
        diagnostics.endTransition()
        XCTAssertNotNil(diagnostics.latestReport)
        diagnostics.reset()
        XCTAssertNil(diagnostics.latestReport)
        XCTAssertEqual(diagnostics.currentReport.frameCount, 0)
        XCTAssertEqual(diagnostics.currentReport.missedFrameCount, 0)
        XCTAssertEqual(diagnostics.currentReport.longestFrameIntervalMs, 0)
        XCTAssertEqual(diagnostics.currentReport.mainThreadStallCount, 0)
    }
}
