import XCTest

final class PreviewUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPreviewScreensAndNewExpense() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY"]
        app.launch()

        let overview = app.tabBars.buttons["Overview"]
        XCTAssertTrue(overview.waitForExistence(timeout: 15))
        let balance = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(balance.waitForExistence(timeout: 5))
        let originalBalance = balance.label
        capture("01-overview")

        app.tabBars.buttons["Activity"].tap()
        XCTAssertTrue(app.navigationBars["Transactions"].waitForExistence(timeout: 5))
        capture("02-activity")

        app.tabBars.buttons["Accounts"].tap()
        XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 5))
        capture("03-accounts")

        app.tabBars.buttons["Budget"].tap()
        XCTAssertTrue(app.navigationBars["Budget"].waitForExistence(timeout: 5))
        capture("04-budget")

        overview.tap()
        app.buttons["New transaction"].tap()
        let title = app.textFields["Description"]
        let amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        capture("05-new-transaction")

        let uniqueTitle = "Simulator coffee " + UUID().uuidString.prefix(8)
        title.tap()
        title.typeText(uniqueTitle)
        amount.tap()
        amount.typeText("10")
        app.buttons["Save"].tap()

        XCTAssertTrue(balance.waitForExistence(timeout: 5))
        XCTAssertNotEqual(balance.label, originalBalance)
        app.tabBars.buttons["Activity"].tap()
        let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", uniqueTitle)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        capture("06-saved-expense")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
