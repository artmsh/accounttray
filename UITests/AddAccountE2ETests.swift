import XCTest

/// End-to-end test of the add-account flow in the redesigned ("Compact") panel. Runs against the
/// UI-test host which presents the real WindowPanel (settings ↔ add) in a normal window. Uses
/// DeepSeek because it needs no browser/OAuth — provider card → label → API key → Save.
final class AddAccountE2ETests: XCTestCase {

    func testAddDeepSeekAccountAppearsInList() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launch()
        app.activate()

        // Settings (WindowPanel's default mode) hosts the accounts list + "Add account…".
        let addButton = app.buttons["addAccountButton"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 10), "Settings did not present")
        addButton.click()

        // Add-account panel: pick the DeepSeek provider card.
        let card = app.buttons["providerCard-deepseek"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Add-account panel did not present")
        card.click()

        // Label field + Continue → the API-key step.
        let email = app.textFields["emailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.click()
        email.typeText("uitest")

        app.buttons["continueButton"].click()

        // DeepSeek API-key step (no browser).
        let key = app.secureTextFields["apiKeyField"]
        XCTAssertTrue(key.waitForExistence(timeout: 5), "API-key step did not present")
        key.click()
        key.typeText("sk-fake-uitest")

        app.buttons["saveButton"].click()

        // Back in settings, the account row should appear (proves the flow completed).
        let row = app.staticTexts["accountRow-deepseek-uitest"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "DeepSeek account row did not appear after Save")
    }
}
