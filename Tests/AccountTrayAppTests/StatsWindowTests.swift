import XCTest
import AppKit
import SwiftUI
import AccountTrayCore
@testable import AccountTray

/// The usage window is the app's only *resizable* window, which is exactly the surface where
/// NSHostingController's automatic content-driven resize previously recursed and crashed
/// ("more Update Constraints in Window passes than there are views"). These drive the real
/// AppDelegate entry point through resize → close → reopen in-process, with no synthetic input.
@MainActor
final class StatsWindowTests: XCTestCase {
    private func launched() -> AppDelegate {
        let delegate = AppDelegate()
        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification))
        // These tests are about the window, not the scanner: point the model at no roots and
        // no cache file so `swift test` never reads ~/.claude or rewrites the user's real cache.
        delegate.statsModel = StatsModel(
            roots: .init(claudeProjects: nil, codexSessions: nil, geminiTmp: nil),
            cacheURL: nil, pricingURL: nil)
        return delegate
    }

    private func window(_ delegate: AppDelegate, _ label: String) throws -> NSWindow {
        let controller = Mirror(reflecting: delegate).children
            .first { $0.label == label }?.value as? NSWindowController
        return try XCTUnwrap(controller?.window)
    }

    func testStatsWindowResizesAndReopensWithoutCrashing() throws {
        let delegate = launched()
        delegate.openStats()
        let w = try window(delegate, "statsController")
        XCTAssertTrue(w.styleMask.contains(.resizable), "usage window must be resizable")
        // A min == max pin (as the settings window uses) would make it unresizable.
        XCTAssertLessThan(w.contentMinSize.width, w.frame.width)

        for size in [NSSize(width: 900, height: 500), NSSize(width: 520, height: 420),
                     NSSize(width: 760, height: 900)] {
            w.setContentSize(size)
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        XCTAssertGreaterThan(w.frame.width, 100)

        w.performClose(nil)                       // windowWillClose drops the controller
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        delegate.openStats()                       // rebuilt from scratch
        let reopened = try window(delegate, "statsController")
        XCTAssertGreaterThan(reopened.frame.width, 100)
        reopened.performClose(nil)
    }

    /// Closing one window must not tear down the other one's controller.
    func testClosingStatsLeavesSettingsWindowAlone() throws {
        let delegate = launched()
        delegate.openSettings(mode: .settings)
        delegate.openStats()

        try window(delegate, "statsController").performClose(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let settings = try window(delegate, "settingsController")
        XCTAssertTrue(settings.isVisible, "closing the usage window dropped the settings window")
        settings.performClose(nil)
    }
}
