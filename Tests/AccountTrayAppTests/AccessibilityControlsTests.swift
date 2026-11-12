import XCTest
import AppKit
import SwiftUI
import AccountTrayCore
@testable import AccountTray

/// Inspect and activate real SwiftUI accessibility elements without synthetic mouse input or
/// access to another process. Every model/store is disposable; no credential swap is confirmed.
@MainActor
final class AccessibilityControlsTests: XCTestCase {
    private func host<V: View>(_ view: V) -> NSWindow {
        // Ask SwiftUI to materialize its virtual AX tree in this test process only. This does
        // not enable VoiceOver, request global Accessibility trust, or change user defaults.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: Tray.popWidth, height: 440))
        window.makeKeyAndOrderFront(nil)
        settle()
        return window
    }

    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }

    /// SwiftUI's virtual nodes expose accessibility selectors without declaring full
    /// NSAccessibility protocol conformance. Dynamic dispatch includes those virtual elements.
    @MainActor private struct Node {
        let object: AnyObject
        func accessibilityIdentifier() -> String? { object.accessibilityIdentifier?() }
        func accessibilityLabel() -> String? { object.accessibilityLabel?() }
        func accessibilityValue() -> Any? { object.accessibilityValue?() }
        func accessibilityRole() -> NSAccessibility.Role? { object.accessibilityRole?() }
        func isAccessibilityEnabled() -> Bool { object.isAccessibilityEnabled?() ?? false }
        func accessibilityFrame() -> NSRect { object.accessibilityFrame?() ?? .zero }
        func canPress() -> Bool {
            object.isAccessibilitySelectorAllowed?(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) ?? false
        }
        func accessibilityPerformPress() -> Bool { object.accessibilityPerformPress?() ?? false }
        func setAccessibilityValue(_ value: String) {
            object.setAccessibilityValue?(value)
            // AppKit setters do not emit the field editor's change notification in-process.
            if let cell = object as? NSTextFieldCell, let field = cell.controlView as? NSTextField {
                field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            }
        }
    }

    private func elements(_ root: Any) -> [Node] {
        let node = Node(object: root as AnyObject)
        let children = node.object.accessibilityChildren?() ?? []
        return [node] + children.flatMap { elements($0) }
    }

    private func element(_ id: String, in window: NSWindow) throws -> Node {
        try XCTUnwrap(elements(window).first { $0.accessibilityIdentifier() == id }, "Missing AX element: \(id)")
    }

    private func press(_ id: String, in window: NSWindow) throws {
        let button = try element(id, in: window)
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertTrue(button.isAccessibilityEnabled())
        XCTAssertTrue(button.accessibilityPerformPress())
        settle()
    }

    func testToolbarAndUseExposeButtonsAndDispatchTheirActions() throws {
        let sandbox = TestSandbox()
        let model = sandbox.model()
        let account = Account(provider: .codex, email: "fixture@example.invalid")
        model.config.accounts = [account]
        var panel: StatusModel.WindowMode?
        var statsOpened = false
        let window = host(MenuView(model: model, onOpenPanel: { panel = $0 },
                                   onOpenStats: { statsOpened = true }))
        defer { window.close() }
        for icon in ["arrow.clockwise", "chart.bar", "plus", "gearshape", "power"] {
            let button = try element("toolbar-\(icon)", in: window)
            XCTAssertEqual(button.accessibilityRole(), .button)
            XCTAssertNotNil(button.accessibilityLabel())
            XCTAssertTrue(button.canPress())
        }
        try press("toolbar-chart.bar", in: window)
        XCTAssertTrue(statsOpened)
        try press("toolbar-plus", in: window)
        XCTAssertEqual(panel, .add)
        try press("toolbar-gearshape", in: window)
        XCTAssertEqual(panel, .settings)
        try press("toolbar-arrow.clockwise", in: window)
        XCTAssertNotNil(model.lastRefresh)
        try press("useAccount-\(account.poolKey)", in: window)
        XCTAssertEqual(model.confirmTarget, account)
        model.cancelSwitch()
    }

    func testRemovalOpensConfirmationWithoutDeletingTheAccount() throws {
        let sandbox = TestSandbox()
        let model = sandbox.model()
        let account = Account(provider: .deepseek, email: "fixture")
        model.config.accounts = [account]
        let window = host(SettingsView(model: model))
        defer { window.close() }
        try press("removeAccount-\(account.poolKey)", in: window)
        XCTAssertEqual(model.config.accounts, [account])
        let cancel = try XCTUnwrap(elements(window).first {
            $0.accessibilityRole() == .button && $0.accessibilityLabel() == "Cancel"
        }, "Removal did not open a cancelable confirmation")
        if !cancel.accessibilityPerformPress() {
            cancel.object.accessibilityPerformAction?(.press)
        }
        settle()
        XCTAssertFalse(elements(window).contains { $0.accessibilityLabel() == "Cancel" })
        XCTAssertEqual(model.config.accounts, [account])
    }

    func testPresetProviderIsVisibleAndContinueAvailabilityMatchesInput() throws {
        let sandbox = TestSandbox()
        let model = sandbox.model()
        model.showAddPanel(preset: .openrouter)
        let window = host(WindowPanel(model: model))
        defer { window.close() }
        for provider in [ProviderID.openrouter, .vercelAIGateway, .openrouter, .claude] {
            model.showAddPanel(preset: provider)
            settle()
            let card = try element("providerCard-\(provider.rawValue)", in: window)
            let scrollArea = try XCTUnwrap(elements(window).first { $0.accessibilityRole() == .scrollArea })
            XCTAssertTrue(scrollArea.accessibilityFrame().contains(card.accessibilityFrame()),
                          "Preset card is clipped: \(provider)")
            let name = try element("selectedProviderName", in: window)
            XCTAssertEqual(name.accessibilityValue() as? String, ProviderInfo.of(provider).name)
            let field = try element("emailField", in: window)
            XCTAssertEqual(field.accessibilityLabel(), ProviderCapability.of(provider).supportsOAuth ? "Email" : "Label")
            field.setAccessibilityValue("")
            settle()
            XCTAssertFalse(try element("continueButton", in: window).isAccessibilityEnabled())
            field.setAccessibilityValue("   ")
            settle()
            XCTAssertFalse(try element("continueButton", in: window).isAccessibilityEnabled())
            field.setAccessibilityValue(ProviderCapability.of(provider).supportsOAuth ? "fixture@example.invalid" : "work")
            settle()
            XCTAssertTrue(try element("continueButton", in: window).isAccessibilityEnabled())
        }
    }
}
