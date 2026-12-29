import XCTest

final class PreviewUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testMonthlyPDFReportExportsToFiles() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "Stage2I." + UUID().uuidString]
        app.launch()
        let stats = app.tabBars.buttons["Stats"]
        XCTAssertTrue(stats.waitForExistence(timeout: 20))
        stats.tap()
        let export = app.buttons["report.export"]
        for _ in 0..<10 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.isHittable)
        export.tap()
        try saveJSONToLocalFiles(in: app)
        let notice = app.staticTexts["report.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertEqual(notice.label, "PDF report exported.")
        capture("53-monthly-pdf-exported")
    }

    @MainActor
    func testCloudFixtureOwnerIsolationAndRestore() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "Stage2H." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.Cloud Backup Sandbox"]
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        row.tap()
        let a = app.buttons["Fixture A"], b = app.buttons["Fixture B"]
        XCTAssertTrue(a.waitForExistence(timeout: 15))
        let balance = app.staticTexts["cloud.balance"], msg = app.staticTexts["cloud.message"]
        func tap(_ title: String) {
            let button = app.buttons[title]
            for _ in 0..<4 where !button.isHittable { app.swipeUp() }
            XCTAssertTrue(button.isHittable); button.tap()
        }
        a.tap()
        XCTAssertTrue(balance.waitForExistence(timeout: 10))
        XCTAssertEqual(balance.label, "RM 125.00")
        tap("Save fixture backup")
        XCTAssertEqual(msg.label, "Fixture backup saved: v1")
        tap("Record fixture RM5 expense")
        XCTAssertEqual(balance.label, "RM 120.00")
        for _ in 0..<4 where !b.isHittable { app.swipeDown() }
        b.tap()
        XCTAssertEqual(balance.label, "RM 34.00")
        tap("Review latest fixture backup")
        XCTAssertEqual(msg.label, "No backup for this fixture.")
        capture("48-fixture-owner-isolation")
        for _ in 0..<4 where !a.isHittable { app.swipeDown() }
        a.tap()
        XCTAssertEqual(balance.label, "RM 120.00")
        tap("Review latest fixture backup")
        XCTAssertEqual(msg.label, "Fixture backup ready: v1")
        tap("Restore fixture backup")
        let alert = app.alerts["Restore synthetic backup?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        alert.buttons["Restore"].tap()
        XCTAssertEqual(balance.label, "RM 125.00")
        XCTAssertEqual(msg.label, "Fixture backup restored.")
        capture("49-fixture-restore")
        tap("End fixture session")
        XCTAssertFalse(balance.exists)
        XCTAssertEqual(msg.label, "No fixture session.")
    }

    // Save panel can reopen at Browse/Locations rather than a directory.
    // Explicitly choose the local device before asking for the system Save action.
    @MainActor
    private func saveJSONToLocalFiles(in app: XCUIApplication) throws {
        let save = app.buttons["Save"].firstMatch
        let local = app.cells["DOC.sidebar.item.On My iPhone"].firstMatch
        let deadline = Date().addingTimeInterval(65)
        while Date() < deadline {
            if save.exists && save.isHittable && save.isEnabled { save.tap(); return }
            if local.exists && local.isHittable {
                local.tap()
            } else {
                let label = app.staticTexts["On My iPhone"].firstMatch
                if label.exists && label.isHittable {
                    // Location row, not the navigation title in the local folder.
                    let hierarchy = app.debugDescription
                    if hierarchy.contains("DOC.sidebar.item.On My iPhone") {
                        label.tap()
                    }
                } else {
                    let hierarchy = app.debugDescription
                    if hierarchy.contains("DOC.sidebar.item.On My iPhone") && hierarchy.contains("DOC.sidebar.header.Locations") {
                        // Actual picker AX cell frame (16,298,370,52) within 402x874.
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.371)).tap()
                    }
                }
            }
            if save.waitForExistence(timeout: 5), save.isHittable, save.isEnabled { save.tap(); return }
        }
        capture("files-local-save-not-found")
        XCTFail("The real Files Save action was not available after selecting On My iPhone.")
        throw NSError(domain: "FilesAcceptance", code: 2)
    }

    // iOS 26 Files shows an empty Recents tab even after saving to On My iPhone.
    // Select the real saved document from Browse instead of assuming Recents indexes it.
    @MainActor
    private func openSavedJSON(in app: XCUIApplication, prefix: String, verifyFlutterSelection: Bool = false) throws {
        // iOS Files reports the exact filename/type as the cell identifier;
        // its visible label also contains a time and file size. Match the
        // stable identifier documented in the actual simulator AX attachment.
        let flutterCells = app.cells.matching(NSPredicate(format: "identifier == %@", prefix + ".json, json"))
        let file = verifyFlutterSelection
            ? flutterCells.firstMatch
            : app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        func selectFile() throws {
            guard verifyFlutterSelection else { file.tap(); return }
            guard flutterCells.count == 1 else {
                capture("flutter-picker-file-not-unique")
                XCTFail("Expected exactly one exported Flutter JSON cell.")
                throw NSError(domain: "FilesAcceptance", code: 5)
            }
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: file)
            guard XCTWaiter.wait(for: [hittable], timeout: 12) == .completed else {
                capture("flutter-picker-file-not-hittable")
                XCTFail("The exported Flutter JSON cell is not hittable.")
                throw NSError(domain: "FilesAcceptance", code: 3)
            }
            // The actual recording showed the visible JSON thumbnail but an AX
            // cell tap left Files open. Tap its thumbnail using the live cell's
            // relative frame, not a hard-coded screen coordinate.
            file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
            func selectionCommitted() -> Bool {
                let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: file)
                return XCTWaiter.wait(for: [dismissed], timeout: 12) == .completed
            }
            if selectionCommitted() { return }
            // The same named file is still visible; retry its own control once.
            if file.exists && file.isHittable {
                file.tap()
                if selectionCommitted() { return }
            }
            capture("flutter-picker-selection-not-committed")
            XCTFail("Files did not dismiss after selecting the actual exported Flutter JSON.")
            throw NSError(domain: "FilesAcceptance", code: 4)
        }
        if file.waitForExistence(timeout: 4) { try selectFile(); return }
        let browse = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Browse")).firstMatch
        if browse.waitForExistence(timeout: 10), browse.isHittable {
            browse.tap()
        } else if app.debugDescription.contains("No Recents") && app.debugDescription.contains("Browse") {
            // Verified iPhone 17 Pro picker layout: Browse is the rightmost bottom tab.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.94)).tap()
        }
        if file.waitForExistence(timeout: 8) { try selectFile(); return }
        let local = app.cells["DOC.sidebar.item.On My iPhone"].firstMatch
        if local.waitForExistence(timeout: 12), local.isHittable {
            local.tap()
        } else if app.debugDescription.contains("DOC.sidebar.item.On My iPhone") {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.371)).tap()
        }
        guard file.waitForExistence(timeout: 25) else {
            capture("files-saved-json-not-found")
            XCTFail("Could not locate actual exported document: " + prefix)
            throw NSError(domain: "FilesAcceptance", code: 1)
        }
        try selectFile()
    }

    @MainActor
    func testFlutterFilesMigrationShowsReconciledBalance() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "Stage2G." + UUID().uuidString, "-stage2g-flutter-fixture"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.Import Flutter Backup"]
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        row.tap()
        let fixture = app.buttons["Export synthetic Flutter fixture"]
        XCTAssertTrue(fixture.waitForExistence(timeout: 15))
        fixture.tap()
        try saveJSONToLocalFiles(in: app)
        let notice = app.staticTexts["backup.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 25))
        XCTAssertEqual(notice.label, "Synthetic Flutter fixture exported.")
        let choose = app.buttons["backup.chooseFile"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        choose.tap()
        try openSavedJSON(in: app, prefix: "Smart-Pocket-Flutter-Fixture", verifyFlutterSelection: true)
        XCTAssertTrue(app.staticTexts["Backup preview"].waitForExistence(timeout: 20))
        // Source balances RM19.50 + RM37.50, not an inferred replacement.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "RM 57.00")).firstMatch.exists)
        capture("50-flutter-migration-preview")
        let restore = app.buttons["backup.restore"]
        for _ in 0..<8 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let alert = app.alerts["Replace the local ledger?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        alert.buttons["Replace Ledger"].tap()
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertEqual(notice.label, "Flutter ledger imported. Recurring plans remain paused. Previous ledger retained for recovery.")
        app.navigationBars["Import Flutter Backup"].buttons["Close"].tap()
        app.tabBars.buttons["Home"].tap()
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(total.label, "Total balance, RM 57.00")
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(total.label, "Total balance, RM 57.00")
        let history = app.buttons["View All"]
        for _ in 0..<4 where !history.isHittable { app.swipeUp() }
        history.tap()
        XCTAssertTrue(app.navigationBars["All Transactions"].waitForExistence(timeout: 15))
        let grocery = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Fixture Groceries")).firstMatch
        XCTAssertTrue(grocery.waitForExistence(timeout: 15) || app.staticTexts["Fixture Groceries"].exists)
        capture("51-flutter-migration-history")
    }

    @MainActor
    func testNativeBackupFilesExportCancelAndRestore() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2F." + UUID().uuidString]
        app.launch()
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        let original = total.label
        func goToSettingsRow(_ name: String) {
            app.tabBars.buttons["Settings"].tap()
            let row = app.buttons["settings." + name]
            for _ in 0..<8 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable)
            row.tap()
        }
        func close(_ title: String) {
            let close = app.navigationBars[title].buttons["Close"]
            XCTAssertTrue(close.waitForExistence(timeout: 15))
            close.tap()
        }
        goToSettingsRow("Export JSON Backup")
        let export = app.buttons["backup.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 15))
        export.tap()
        // This is the actual system Files save sheet, not an in-app mock.
        try saveJSONToLocalFiles(in: app)
        let exported = app.staticTexts["backup.notice"]
        XCTAssertTrue(exported.waitForExistence(timeout: 30))
        XCTAssertEqual(exported.label, "Backup exported.")
        capture("45-backup-exported")
        close("Export JSON Backup")
        app.tabBars.buttons["Home"].tap()
        app.tabBars.buttons["Add"].tap()
        let add = app.buttons["Add Expense"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        app.buttons["RM 5"].tap()
        add.tap()
        confirmEditor(app, "Confirm Save")
        let changed = "Total balance, RM 5,545.80"
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", changed), object: total)], timeout: 20), .completed)

        goToSettingsRow("Restore From JSON File")
        let choose = app.buttons["backup.chooseFile"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        choose.tap()
        // Read back the file previously exported through UIDocumentPicker.
        try openSavedJSON(in: app, prefix: "Smart-Pocket-Backup")
        XCTAssertTrue(app.staticTexts["Backup preview"].waitForExistence(timeout: 20))
        capture("46-backup-preview")
        let restore = app.buttons["backup.restore"]
        for _ in 0..<4 where !restore.isHittable { app.swipeUp() }
        XCTAssertTrue(restore.isHittable)
        restore.tap()
        let confirmation = app.alerts["Replace the local ledger?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        confirmation.buttons["Cancel"].tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 15))
        restore.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 15))
        confirmation.buttons["Replace Ledger"].tap()
        let restored = app.staticTexts["backup.notice"]
        XCTAssertTrue(restored.waitForExistence(timeout: 20))
        XCTAssertEqual(restored.label, "Backup restored. The previous ledger was retained for recovery.")
        capture("47-backup-restored")
        close("Restore From JSON File")
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(total.label, original)
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(total.label, original)
    }

    @MainActor
    func testRecurringPlanPostsExactlyOnceAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2E." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 10))
        func balance() throws -> Int64 {
            let text = total.label.replacingOccurrences(of: "Total balance, RM ", with: "").replacingOccurrences(of: ",", with: "")
            return try XCTUnwrap(Stage1Ledger.parseMinor(text))
        }
        let before = try balance()
        app.tabBars.buttons["Settings"].tap()
        let recurring = app.buttons["settings.Recurring Transactions"]
        for _ in 0..<4 where !recurring.isHittable { app.swipeUp() }
        XCTAssertTrue(recurring.isHittable)
        recurring.tap()
        let add = app.buttons["Add Recurring Transaction"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        let name = app.textFields["Name"], amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap(); name.typeText("Recurring Coffee")
        amount.tap(); amount.typeText("3.50")
        XCTAssertEqual(name.value as? String, "Recurring Coffee")
        XCTAssertEqual(amount.value as? String, "3.50")
        dismissVisibleEditorKeyboard(app)
        let account = app.buttons["recurring.account"]
        for _ in 0..<4 where !account.isHittable { app.swipeUp() }
        XCTAssertTrue(account.waitForExistence(timeout: 15))
        XCTAssertTrue(account.isHittable)
        account.tap()
        let cash = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "recurring.account.option.", "Cash")).firstMatch
        XCTAssertTrue(cash.waitForExistence(timeout: 8))
        cash.tap()
        let category = app.buttons["recurring.category"]
        for _ in 0..<4 where !category.isHittable { app.swipeUp() }
        XCTAssertTrue(category.waitForExistence(timeout: 8))
        XCTAssertTrue(category.isHittable)
        category.tap()
        let food = app.buttons["recurring.category.option.Food"]
        XCTAssertTrue(food.waitForExistence(timeout: 8))
        food.tap()
        let save = app.buttons["Save Recurring Plan"]
        for _ in 0..<4 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        confirmEditor(app, "Confirm Save")
        let edit = app.buttons["Edit Recurring Coffee"]
        XCTAssertTrue(edit.waitForExistence(timeout: 30))
        capture("41-recurring-plan")
        let menu = app.buttons["Actions for Recurring Coffee"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15)); menu.tap()
        app.buttons["Pause"].tap(); confirmEditor(app, "Pause")
        XCTAssertFalse(app.buttons["Run Due Now"].isEnabled)
        capture("41b-recurring-paused")
        menu.tap(); app.buttons["Resume"].tap(); confirmEditor(app, "Resume")
        let run = app.buttons["Run Due Now"]
        for _ in 0..<4 where !run.isHittable { app.swipeUp() }
        XCTAssertTrue(run.isHittable)
        run.tap()
        confirmEditor(app, "Cancel")
        XCTAssertTrue(run.isEnabled)
        run.tap(); confirmEditor(app, "Run now")
        let result = app.staticTexts["recurring.result"]
        let postedOne = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Posted: 1 · Failed: 0"), object: result)
        XCTAssertEqual(XCTWaiter.wait(for: [postedOne], timeout: 15), .completed)
        XCTAssertFalse(run.isEnabled, "No more occurrences may be posted for this date")
        capture("42-recurring-deduplication")
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(try balance(), before - 350)
        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.swipeUp() }
        viewAll.tap()
        XCTAssertTrue(app.navigationBars["All Transactions"].waitForExistence(timeout: 15))
        let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Recurring Coffee", "RM 3.50")).firstMatch
        if !entry.waitForExistence(timeout: 8) {
            let separate = app.buttons.containing(.staticText, identifier: "Recurring Coffee").firstMatch
            XCTAssertTrue(separate.waitForExistence(timeout: 15))
            XCTAssertTrue(separate.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "RM 3.50")).firstMatch.exists)
        }
        capture("43-recurring-history")
    }

    @MainActor
    func testMonthlyBudgetPersistsAcrossMonthsAndRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2D." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        func cents() throws -> Int64 {
            try XCTUnwrap(Stage1Ledger.parseMinor(total.label.replacingOccurrences(of: "Total balance, RM ", with: "").replacingOccurrences(of: ",", with: "")))
        }
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let before = try cents()
        app.tabBars.buttons["Settings"].tap()
        let budget = app.buttons["settings.Monthly Budget"]
        for _ in 0..<4 where !budget.isHittable { app.swipeUp() }
        XCTAssertTrue(budget.isHittable)
        budget.tap()
        let alert = app.alerts["Monthly Budget"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.tap()
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "1")
        XCTAssertEqual(field.value as? String, "1")
        alert.buttons["Save"].tap()
        app.tabBars.buttons["Stats"].tap()
        let savedBudget = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "/ RM 1.00")).firstMatch
        XCTAssertTrue(savedBudget.waitForExistence(timeout: 30))
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 15))
        XCTAssertEqual(try cents(), before)
        app.tabBars.buttons["Stats"].tap()
        let budgetAmount = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", "/ RM 1.00")).firstMatch
        XCTAssertTrue(budgetAmount.waitForExistence(timeout: 8))
        app.buttons["Previous month"].tap()
        XCTAssertTrue(app.staticTexts["No monthly budget set"].waitForExistence(timeout: 5))
        app.buttons["Next month"].tap()
        XCTAssertTrue(budgetAmount.waitForExistence(timeout: 5))
    }

    @MainActor
    func testMonthlyBudgetPersistsAndWarningCancelsOrRecordsExactlyOnce() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2D." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        func cents() throws -> Int64 {
            try XCTUnwrap(Stage1Ledger.parseMinor(total.label.replacingOccurrences(of: "Total balance, RM ", with: "").replacingOccurrences(of: ",", with: "")))
        }
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let before = try cents()
        app.tabBars.buttons["Settings"].tap()
        let budget = app.buttons["settings.Monthly Budget"]
        for _ in 0..<4 where !budget.isHittable { app.swipeUp() }
        XCTAssertTrue(budget.isHittable)
        budget.tap()
        let alert = app.alerts["Monthly Budget"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let field = alert.textFields.firstMatch
        field.tap()
        let old = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + "1")
        XCTAssertEqual(field.value as? String, "1")
        alert.buttons["Save"].tap()
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(try cents(), before)

        func openWarning() {
            app.tabBars.buttons["Add"].tap()
            let add = app.buttons["Add Expense"]
            XCTAssertTrue(add.waitForExistence(timeout: 20))
            app.buttons["RM 5"].tap()
            XCTAssertTrue(add.isEnabled)
            add.tap()
            confirmEditor(app, "Confirm Save")
            XCTAssertTrue(app.staticTexts["Monthly budget exceeded"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "RM 43.20")).firstMatch.exists)
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 15))
        }

        openWarning()
        capture("40-budget-warning")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Add Expense"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["New Transaction"].buttons["Cancel"].waitForExistence(timeout: 15))
        app.navigationBars["New Transaction"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(total.waitForExistence(timeout: 15))
        XCTAssertEqual(try cents(), before)

        openWarning()
        app.buttons["Continue"].tap()
        let expected = NSPredicate(format: "label == %@", "Total balance, RM 5,545.80")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: total)], timeout: 20), .completed)
        XCTAssertEqual(try cents(), before - 500)
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 20))
        XCTAssertEqual(try cents(), before - 500)
    }

    @MainActor
    func testShortcutCreationRelaunchAndLazyExpense() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2C2." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        func minorBalance(_ label: String) throws -> Int64 {
            let number = label.replacingOccurrences(of: "Total balance, RM ", with: "").replacingOccurrences(of: ",", with: "")
            return try XCTUnwrap(Stage1Ledger.parseMinor(number))
        }
        let beforeLabel = total.label
        let before = try minorBalance(beforeLabel)
        let manage = app.buttons["Manage"]
        for _ in 0..<4 where !manage.isHittable { app.swipeUp() }
        XCTAssertTrue(manage.isHittable)
        manage.tap()
        let add = app.buttons["shortcut.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let label = app.textFields["Label"], amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        label.tap(); label.typeText("Coffee Habit")
        amount.tap(); amount.typeText("3.50")
        XCTAssertEqual(label.value as? String, "Coffee Habit")
        XCTAssertEqual(amount.value as? String, "3.50")
        dismissVisibleEditorKeyboard(app)
        let saveShortcut = app.buttons["Save Shortcut"]
        for _ in 0..<4 where !saveShortcut.isHittable { app.swipeUp() }
        XCTAssertTrue(saveShortcut.waitForExistence(timeout: 5))
        XCTAssertTrue(saveShortcut.isEnabled)
        XCTAssertTrue(saveShortcut.isHittable)
        saveShortcut.tap()
        confirmEditor(app, "Confirm Save")
        // The prior recorded simulator video showed successful save and the exact new row,
        // but the disappearing navigation-bar query timed out on the slow Intel runner.
        // Require the actual persisted list row and visible manager rather than animation timing.
        let savedEdit = app.buttons["Edit Coffee Habit"]
        XCTAssertTrue(savedEdit.waitForExistence(timeout: 45))
        let savedAmount = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Expense · Food · RM 3.50")).firstMatch
        XCTAssertTrue(savedAmount.waitForExistence(timeout: 30))
        XCTAssertTrue(app.navigationBars["Shortcuts"].waitForExistence(timeout: 30))
        capture("37-shortcut-saved")
        app.navigationBars["Shortcuts"].buttons["Close"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 15))
        XCTAssertEqual(try minorBalance(total.label), before)
        let shortcut = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "shortcut.home.", "Coffee Habit")).firstMatch
        for _ in 0..<4 where !shortcut.isHittable { app.swipeUp() }
        XCTAssertTrue(shortcut.isHittable)
        shortcut.tap()
        XCTAssertTrue(app.navigationBars["Review Shortcut"].waitForExistence(timeout: 5))
        capture("38-shortcut-review")
        let record = app.buttons["Record Expense"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(record.isEnabled && record.isHittable)
        record.tap()
        // The visible updated balance, not a dismissal animation, is the acceptance criterion.
        XCTAssertTrue(total.waitForExistence(timeout: 45))
        let balanceChanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", beforeLabel), object: total)
        XCTAssertEqual(XCTWaiter.wait(for: [balanceChanged], timeout: 45), .completed)
        XCTAssertEqual(try minorBalance(total.label), before - 350)
        app.terminate(); app.launch()
        XCTAssertTrue(total.waitForExistence(timeout: 15))
        XCTAssertEqual(try minorBalance(total.label), before - 350)
        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.swipeUp() }
        viewAll.tap()
        XCTAssertTrue(app.navigationBars["All Transactions"].waitForExistence(timeout: 15))
        // History uses a button containing multiple text children. Find the entire
        // transaction row, not only its title text (verified by the recorded UI).
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Coffee Habit", "RM 3.50")).firstMatch
        if !row.waitForExistence(timeout: 8) {
            let separate = app.buttons.containing(.staticText, identifier: "Coffee Habit").firstMatch
            XCTAssertTrue(separate.waitForExistence(timeout: 15))
            XCTAssertTrue(separate.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "RM 3.50")).firstMatch.exists)
        }
        capture("39-shortcut-history")
    }

    @MainActor
    func testEditorActionsAtAccessibilitySizeInDarkMode() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-AppleInterfaceStyle", "Dark",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL",
                                "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Layout.AX." + UUID().uuidString]
        app.launch()
        let add = app.tabBars.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20)); add.tap()
        let editor = app.navigationBars["New Transaction"]
        XCTAssertTrue(editor.buttons["Cancel"].waitForExistence(timeout: 15))
        XCTAssertTrue(editor.buttons["Save Transaction"].exists)
        XCTAssertFalse(editor.buttons["Save Transaction"].isEnabled)
        let source = app.buttons["transaction.account.Account"]
        for _ in 0..<8 where !source.isHittable { app.swipeUp() }
        XCTAssertTrue(source.isHittable)
        capture("05-large-type-editor-system-dark")
        editor.buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(add.waitForExistence(timeout: 15))
    }

    @MainActor
    private func confirmEditor(_ app: XCUIApplication, _ choice: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.alerts.buttons[choice]
        XCTAssertTrue(button.waitForExistence(timeout: 20), "Missing editor confirmation: " + choice, file: file, line: line)
        button.tap()
    }

    /// All data comes from a new local fixture suite. No Firebase identity or credential.
    @MainActor
    func testCompactEditorsAndSearchablePickers() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Layout." + UUID().uuidString]
        app.launch()
        let add = app.tabBars.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20)); add.tap()
        let editor = app.navigationBars["New Transaction"]
        let save = editor.buttons["Save Transaction"]
        XCTAssertTrue(save.waitForExistence(timeout: 15)); XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(editor.buttons["Cancel"].isHittable)
        app.buttons["Transfer"].tap()
        let target = app.buttons["transaction.account.Destination"]
        for _ in 0..<4 where !target.isHittable { app.swipeUp() }
        XCTAssertTrue(target.isHittable)
        XCTAssertGreaterThanOrEqual(target.frame.minY, editor.frame.maxY - 2)
        XCTAssertTrue(save.isHittable)
        capture("01-transfer-form-no-floating-save")
        target.tap()
        let find = app.searchFields.firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 15)); find.tap(); find.typeText("Cash")
        let cash = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "transaction.account.option.Destination.", "Cash")).firstMatch
        XCTAssertTrue(cash.waitForExistence(timeout: 15)); capture("02-search-destination")
        cash.tap(); XCTAssertTrue(editor.waitForExistence(timeout: 15))
        XCTAssertTrue(target.label.contains("Cash")); XCTAssertTrue(save.isHittable)
        editor.buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")

        app.tabBars.buttons["Accounts"].tap()
        let maybank = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "accounts.row.", "Maybank")).firstMatch
        for _ in 0..<4 where !maybank.isHittable { app.swipeUp() }
        XCTAssertTrue(maybank.isHittable); maybank.tap()
        let account = app.navigationBars["Edit Account"]
        XCTAssertTrue(account.buttons["Save Account"].waitForExistence(timeout: 15))
        let provider = app.buttons["account.provider.choose"]
        for _ in 0..<4 where !provider.isHittable { app.swipeUp() }
        XCTAssertTrue(provider.isHittable); capture("03-account-compact-provider")
        provider.tap()
        let bank = app.buttons["account.provider.option.Maybank"]
        // The full-height Edit Account form behind the picker has its own list.
        // Match the one that actually contains a visible provider option.
        let header = app.navigationBars["Choose Provider"]
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        let firstID = "account.provider.option.Affin Bank"
        let firstRow = app.buttons[firstID]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 15)); XCTAssertTrue(firstRow.isHittable)
        let collection = app.collectionViews.containing(.button, identifier: firstID).firstMatch
        let table = app.tables.containing(.button, identifier: firstID).firstMatch
        let list = collection.exists ? collection : table
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let bounds = app.frame
        let limit = bounds.height * 0.80
        // Independent visible geometry witnesses: full-screen sheets fail
        // even if the provider list happens to be short.
        XCTAssertLessThan(bounds.maxY - header.frame.minY, limit, "Provider must not cover the full editor")
        XCTAssertLessThan(list.frame.height, limit, "Provider list must be bounded")
        let initialHeaderY = header.frame.minY
        let initialFrame = list.frame
        let initialRowY = firstRow.frame.midY
        // Lazy List removes offscreen rows, invalidating the containing()
        // lookup above. Resolve the viewport's independent topology now.
        let containers = collection.exists ? app.collectionViews : app.tables
        let matches = containers.allElementsBoundByIndex.enumerated().filter { $0.element.frame == initialFrame }
        XCTAssertEqual(matches.count, 1, "Identify exactly one provider viewport")
        guard let index = matches.first?.offset else { return XCTFail("Missing provider viewport") }
        let viewport = containers.element(boundBy: index)
        let containerCount = containers.count
        capture("04-provider-initial-bounds")
        viewport.swipeUp()
        XCTAssertEqual(header.frame.minY, initialHeaderY, accuracy: 12)
        XCTAssertEqual(containers.count, containerCount)
        XCTAssertTrue(viewport.exists)
        XCTAssertEqual(viewport.frame.minY, initialFrame.minY, accuracy: 12, "Scroll rows, not the underlying form")
        XCTAssertEqual(viewport.frame.height, initialFrame.height, accuracy: 12, "The selection viewport must not grow while scrolling")
        XCTAssertTrue(!firstRow.exists || !firstRow.isHittable || firstRow.frame.midY < initialRowY - 14,
                      "Scrolling must actually move the options inside the sheet")
        capture("04a-provider-bounded-scrolled")
        viewport.swipeDown()
        XCTAssertTrue(find.waitForExistence(timeout: 15)); find.tap(); find.typeText("Maybank")
        XCTAssertTrue(bank.waitForExistence(timeout: 15)); XCTAssertTrue(bank.isSelected)
        capture("04-filtered-provider-with-checkmark"); bank.tap()
        XCTAssertTrue(account.buttons["Save Account"].waitForExistence(timeout: 15))
        account.buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testCustomCategoryPersistsAndCanBeUsedForExpense() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage2C1." + UUID().uuidString]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let manage = app.buttons["settings.Manage Categories"]
        for _ in 0..<4 where !manage.isHittable { app.swipeUp() }
        XCTAssertTrue(manage.isHittable)
        manage.tap()
        let search = app.textFields["categories.search"]
        let segment = app.segmentedControls["categories.filter"]
        XCTAssertTrue(search.waitForExistence(timeout: 15)); XCTAssertTrue(segment.exists)
        XCTAssertLessThanOrEqual(segment.frame.minY - search.frame.maxY, 32)
        segment.buttons["Income"].tap()
        XCTAssertTrue(app.buttons["Edit Salary"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Edit Bills"].exists)
        capture("00-manage-categories-compact-filter")
        segment.buttons["Expense"].tap()
        search.tap(); search.typeText("Food")
        XCTAssertTrue(app.buttons["Edit Food"].waitForExistence(timeout: 15))
        let filteredOut = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["Edit Bills"])
        XCTAssertEqual(XCTWaiter.wait(for: [filteredOut], timeout: 20), .completed)
        capture("00b-category-filter-with-search")
        app.buttons["Clear search"].tap()
        segment.buttons["All"].tap()
        XCTAssertFalse(app.textFields["Category Name"].exists, "The list should not show a permanent creation form")
        let newCategory = app.buttons["categories.add"]
        XCTAssertTrue(newCategory.waitForExistence(timeout: 8))
        newCategory.tap()
        let name = app.textFields["Category Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Coffee Test")
        // Intel runner can return typeText while the accessibility value is
        // still propagating. Read the actual completed field, not an early value.
        let enteredName = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Coffee Test"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [enteredName], timeout: 60), .completed)
        XCTAssertEqual(name.value as? String, "Coffee Test")
        capture("ui-category-ready-light")
        let saveCategory = app.buttons["categories.save"]
        XCTAssertTrue(saveCategory.waitForExistence(timeout: 10))
        let canSave = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: saveCategory)
        XCTAssertEqual(XCTWaiter.wait(for: [canSave], timeout: 45), .completed)
        saveCategory.tap()
        capture("06-confirm-save-before-any-write")
        confirmEditor(app, "Keep Editing")
        XCTAssertEqual(name.value as? String, "Coffee Test")
        app.navigationBars["New category"].buttons["Cancel"].tap()
        confirmEditor(app, "Keep Editing")
        XCTAssertEqual(name.value as? String, "Coffee Test")
        app.navigationBars["New category"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(app.navigationBars["Manage Categories"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Edit Coffee Test"].exists, "An unconfirmed Save must not persist")
        newCategory.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.tap(); name.typeText("Coffee Test")
        let reentered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Coffee Test"), object: name)
        XCTAssertEqual(XCTWaiter.wait(for: [reentered], timeout: 60), .completed)
        saveCategory.tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(app.buttons["Edit Coffee Test"].waitForExistence(timeout: 20),
                      "The newly saved row must be visible before relaunch.")
        XCTAssertFalse(app.navigationBars["New category"].exists)
        capture("ui-saved-category")
        app.navigationBars["Manage Categories"].buttons["Close"].tap()
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 30))
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Add"].tap()
        let category = app.buttons["transaction.category.manage"]
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        let coffee = app.buttons["transaction.category.option.Coffee Test"]
        for _ in 0..<5 where !coffee.isHittable { app.swipeUp() }
        XCTAssertTrue(coffee.isHittable)
        coffee.tap()
        let amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap(); amount.typeText("3.50")
        let enteredAmount = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "3.50"), object: amount)
        XCTAssertEqual(XCTWaiter.wait(for: [enteredAmount], timeout: 60), .completed)
        XCTAssertEqual(amount.value as? String, "3.50")
        dismissAccountEntryKeyboard(app)
        let save = app.buttons["Save Transaction"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        confirmEditor(app, "Confirm Save")
        app.tabBars.buttons["Home"].tap()
        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.swipeUp() }
        viewAll.tap()
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Coffee Test")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        capture("37-custom-category-transaction")
    }

    @MainActor
    func testOperatingModeSwitchPersistsAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage2B2." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.buttons["Operating mode"].waitForExistence(timeout: 15))
        app.buttons["Operating mode"].tap()
        XCTAssertTrue(app.staticTexts["Current: Detailed Mode"].waitForExistence(timeout: 5))
        let lazyCard = app.buttons["mode.option.lazy"]
        XCTAssertTrue(lazyCard.waitForExistence(timeout: 5))
        lazyCard.tap()
        let confirmLazy = app.buttons["Switch to Lazy Mode"]
        XCTAssertTrue(confirmLazy.waitForExistence(timeout: 5))
        confirmLazy.tap()
        let success = app.alerts["Operating Mode"]
        XCTAssertTrue(success.waitForExistence(timeout: 5))
        XCTAssertTrue(success.staticTexts["Switched to Lazy Mode"].waitForExistence(timeout: 5))
        success.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Current: Lazy Mode"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["Operating mode"].tap()
        XCTAssertTrue(app.staticTexts["Current: Lazy Mode"].waitForExistence(timeout: 5))
        app.navigationBars["Operating Mode"].buttons["Close"].tap()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        let settingsMode = app.buttons["settings.Operating Mode"]
        for _ in 0..<4 where !settingsMode.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(settingsMode.waitForExistence(timeout: 5))
        settingsMode.tap()
        XCTAssertTrue(app.staticTexts["Current: Lazy Mode"].waitForExistence(timeout: 5))
        let detailedCard = app.buttons["mode.option.detailed"]
        XCTAssertTrue(detailedCard.waitForExistence(timeout: 5))
        detailedCard.tap()
        let confirmDetailed = app.buttons["Switch to Detailed Mode"]
        XCTAssertTrue(confirmDetailed.waitForExistence(timeout: 5))
        confirmDetailed.tap()
        XCTAssertTrue(success.waitForExistence(timeout: 5))
        XCTAssertTrue(success.staticTexts["Switched to Detailed Mode"].waitForExistence(timeout: 5))
        success.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Current: Detailed Mode"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Operating mode"].waitForExistence(timeout: 15))
        app.buttons["Operating mode"].tap()
        XCTAssertTrue(app.staticTexts["Current: Detailed Mode"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSavingsFallbackSettingPersistsAfterRelaunch() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-stage1-test-suite", "Stage2B." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Settings"].tap()
        let toggle = app.switches["settings.savingsFallback"]
        for _ in 0..<4 where !toggle.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        XCTAssertEqual(toggle.value as? String, "1")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Settings"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Settings"].tap()
        for _ in 0..<4 where !toggle.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
    }

    @MainActor
    func testLazySaveAndInsufficientFunds() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "YES", "-stage1-test-suite", "Stage2." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let before = total.label
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Add Expense"].waitForExistence(timeout: 8))
        app.buttons["5"].tap()
        app.buttons["Add Expense"].tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        XCTAssertNotEqual(total.label, before)
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Add Expense"].waitForExistence(timeout: 8))
        for _ in 0..<7 { app.buttons["9"].tap() }
        app.buttons["Add Expense"].tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(app.alerts["Unable to save"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Insufficient balance."].exists)
    }

    @MainActor
    func testOriginalNavigationAndSaveExpense() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage2ResidualNavigation." + UUID().uuidString]
        app.launch()
        let home = app.tabBars.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Total balance, ")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let startingBalance = total.label
        XCTAssertTrue(app.staticTexts["Quick Shortcuts"].exists)
        capture("01-dashboard")

        app.tabBars.buttons["Accounts"].tap()
        assertSelected(app.tabBars.buttons["Accounts"])
        capture("02-accounts")
        app.tabBars.buttons["Stats"].tap()
        assertSelected(app.tabBars.buttons["Stats"])
        capture("03-stats")
        app.tabBars.buttons["Settings"].tap()
        assertSelected(app.tabBars.buttons["Settings"])
        capture("04-settings")

        home.tap()
        app.tabBars.buttons["Add"].tap()
        let amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 8))
        capture("05-detailed-expense")
        app.buttons["Income"].tap()
        capture("06-income")
        app.buttons["Transfer"].tap()
        capture("07-transfer")
        app.buttons["Expense"].tap()
        app.buttons["transaction.category.manage"].tap()
        XCTAssertTrue(app.navigationBars["Categories"].waitForExistence(timeout: 5))
        capture("32-transaction-categories")
        app.buttons["transaction.category.option.Bills"].tap()
        let categoriesDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["Categories"])
        XCTAssertEqual(XCTWaiter.wait(for: [categoriesDismissed], timeout: 5), .completed)
        XCTAssertTrue(app.navigationBars["New Transaction"].waitForExistence(timeout: 5))
        XCTAssertTrue(amount.waitForExistence(timeout: 5))

        let unique = "SP" + String(UUID().uuidString.prefix(8))
        amount.tap()
        amount.typeText("10")
        XCTAssertEqual(amount.value as? String, "10")
        XCTAssertTrue(app.toolbars.buttons["Done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["New Transaction"].buttons["Save Transaction"].isHittable)
        capture("11-amount-keyboard")
        app.toolbars.buttons["Done"].tap()
        let description = app.textFields["Description"]
        if !description.isHittable { app.scrollViews.firstMatch.swipeUp() }
        description.tap()
        description.typeText(unique)
        // The preceding recording showed the keyboard still open and only "Si"
        // typed even though XCTest reported success. Verify the actual text and
        // complete only a verified partial prefix, never accept a partial note.
        if let actual = description.value as? String, !actual.isEmpty,
           actual != unique, unique.hasPrefix(actual) {
            description.typeText(String(unique.dropFirst(actual.count)))
        }
        XCTAssertEqual(description.value as? String, unique)
        dismissVisibleEditorKeyboard(app)
        let saveTransaction = app.buttons["Save Transaction"]
        for _ in 0..<4 where !saveTransaction.isHittable { app.swipeUp() }
        XCTAssertTrue(saveTransaction.waitForExistence(timeout: 8))
        XCTAssertTrue(saveTransaction.isEnabled && saveTransaction.isHittable)
        saveTransaction.tap()
        confirmEditor(app, "Confirm Save")
        let balanceChanged = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != %@", startingBalance), object: total)
        XCTAssertEqual(XCTWaiter.wait(for: [balanceChanged], timeout: 15), .completed)

        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.swipeUp() }
        XCTAssertTrue(viewAll.isHittable)
        viewAll.tap()
        XCTAssertTrue(app.navigationBars["All Transactions"].waitForExistence(timeout: 6))
        let combinedRow = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", unique)).firstMatch
        let row = combinedRow.waitForExistence(timeout: 5)
            ? combinedRow
            : app.buttons.containing(.staticText, identifier: unique).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        capture("08-ledger")
        let day = app.buttons["Day"]
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: day)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 8), .completed)
        day.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        capture("09-day-filter")
        row.tap()
        XCTAssertTrue(app.navigationBars["Edit Transaction"].waitForExistence(timeout: 5))
        capture("10-edit-transaction")
        app.navigationBars["Edit Transaction"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(app.navigationBars["All Transactions"].waitForExistence(timeout: 5))
        app.navigationBars["All Transactions"].buttons["Back"].tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.navigationBars["New Transaction"].waitForExistence(timeout: 5))
        XCTAssertTrue(saveTransaction.waitForExistence(timeout: 5))
        XCTAssertFalse(saveTransaction.isEnabled)
        capture("34-transaction-invalid")
        app.navigationBars["New Transaction"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(total.waitForExistence(timeout: 5))
    }

    @MainActor
    func testPersonalAppearanceAndCategoryListPreview() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "UIPolish." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 30))
        func chooseAppearance(_ title: String) {
            app.tabBars.buttons["Settings"].tap()
            let control = app.segmentedControls["settings.appearance"]
            // Keep the test bounded: no repeated presentation/dismissal of
            // nested sheets during a color-scheme transition.
            for _ in 0..<5 where !control.isHittable { app.swipeUp() }
            XCTAssertTrue(control.waitForExistence(timeout: 30))
            XCTAssertTrue(control.buttons[title].waitForExistence(timeout: 20))
            control.buttons[title].tap()
            let selected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "selected == true"),
                object: app.segmentedControls["settings.appearance"].buttons[title]
            )
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 60), .completed)
        }
        chooseAppearance("Light")
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Operating mode"].waitForExistence(timeout: 30))
        capture("ui-home-light")
        chooseAppearance("Dark")
        app.tabBars.buttons["Home"].tap()
        XCTAssertTrue(app.buttons["Operating mode"].waitForExistence(timeout: 30))
        capture("ui-home-dark")
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 30))
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let control = app.segmentedControls["settings.appearance"]
        for _ in 0..<5 where !control.isHittable { app.swipeUp() }
        let dark = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: control.buttons["Dark"])
        XCTAssertEqual(XCTWaiter.wait(for: [dark], timeout: 60), .completed)
        chooseAppearance("System")
    }
    @MainActor
    func testLazyEntryInDarkAppearance() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-smart-pocket-native-parity-lazy", "YES",
                                "-smart-pocket-appearance", "dark"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 15))
        // Allow transient simulator system banners to clear before captures.
        sleep(12)
        capture("12-dashboard-dark")
        app.tabBars.buttons["Accounts"].tap()
        capture("14-accounts-dark")
        app.tabBars.buttons["Stats"].tap()
        capture("15-stats-dark")
        app.tabBars.buttons["Settings"].tap()
        capture("16-settings-dark")
        app.tabBars.buttons["Home"].tap()
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Add Expense"].waitForExistence(timeout: 8))
        app.buttons["5"].tap()
        XCTAssertTrue(app.staticTexts["Amount (MYR)"].exists)
        capture("13-lazy-entry-dark")
        app.navigationBars["New Transaction"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        for name in ["Home", "Accounts", "Stats", "Settings"] {
            let tab = app.tabBars.buttons[name]
            tab.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
            for _ in 0..<2 {
                app.tabBars.buttons["Add"].tap()
                XCTAssertTrue(app.navigationBars["New Transaction"].waitForExistence(timeout: 15), "Add from \(name)")
                app.navigationBars["New Transaction"].buttons["Cancel"].tap()
                confirmEditor(app, "Discard Changes")
                XCTAssertTrue(tab.waitForExistence(timeout: 10))
                XCTAssertTrue(tab.isSelected)
            }
        }
    }

    @MainActor
    func testAccountFiltersAndAllocationGoals() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "Stage1Filters." + UUID().uuidString]
        app.launch()
        let accounts = app.tabBars.buttons["Accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 15))
        accounts.tap()
        assertSelected(accounts)
        sleep(12)
        capture("20-accounts-light")
        let banks = app.buttons["accounts.filter.Bank"]
        if !banks.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(banks.waitForExistence(timeout: 5))
        banks.tap()
        assertSelected(banks)
        XCTAssertTrue(app.staticTexts["Maybank Savings"].exists)
        XCTAssertFalse(app.staticTexts["Touch ’n Go eWallet"].exists)
        app.buttons["accounts.filter.All"].tap()
        app.scrollViews.firstMatch.swipeDown()
        let goals = app.buttons["Set Goals"]
        XCTAssertTrue(goals.waitForExistence(timeout: 5))
        goals.tap()
        XCTAssertTrue(app.navigationBars["Asset Allocation Goals"].waitForExistence(timeout: 5))
        capture("21-goals-light")
        app.buttons["Balanced"].tap()
        let daily = app.textFields["Daily Use percentage"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        XCTAssertEqual(daily.value as? String, "20")
        if !daily.isHittable { app.scrollViews.firstMatch.swipeUp() }
        daily.tap()
        daily.press(forDuration: 1)
        let selectAll = app.menuItems["Select All"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
        selectAll.tap()
        daily.typeText("99")
        XCTAssertEqual(daily.value as? String, "99")
        capture("24-goals-invalid-keyboard")
        app.toolbars.buttons["Done"].tap()
        let total = app.staticTexts["allocation.total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        let updatedTotal = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Total: 179.0%"), object: total)
        XCTAssertEqual(XCTWaiter.wait(for: [updatedTotal], timeout: 5), .completed)
        let invalidSave = app.buttons["Save Goals"]
        if !invalidSave.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(invalidSave.waitForExistence(timeout: 5))
        XCTAssertFalse(invalidSave.isEnabled)
        capture("35-goals-invalid")
        app.navigationBars["Asset Allocation Goals"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        goals.tap()
        XCTAssertTrue(app.navigationBars["Asset Allocation Goals"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["Daily Use percentage"].value as? String, "40")
        app.buttons["Balanced"].tap()
        let save = app.buttons["Save Goals"]
        if !save.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(save.isEnabled)
        save.tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(goals.waitForExistence(timeout: 5))
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Accounts"].tap()
        XCTAssertTrue(goals.waitForExistence(timeout: 15))
        goals.tap()
        XCTAssertTrue(app.textFields["Daily Use percentage"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["Daily Use percentage"].value as? String, "20")
    }

    @MainActor
    func testLocalProfileNamePersistsAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-stage1-test-suite", "Stage2J.Profile." + UUID().uuidString]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        app.buttons["settings.profile"].tap()
        let name = app.textFields["Display Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.tap()
        name.press(forDuration: 1)
        let select = app.menuItems["Select All"]
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        select.tap()
        name.typeText("Fixture Profile")
        app.toolbars.buttons["Done"].tap()
        app.buttons["Save"].tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(app.staticTexts["Fixture Profile"].waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Fixture Profile"].waitForExistence(timeout: 15))
        capture("52-profile-relaunched")
    }

    @MainActor
    func testAccountAndSettingsEditors() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY",
                                "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage2ResidualAccount." + UUID().uuidString]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Accounts"].tap()
        if !app.buttons["Add Account"].isHittable { app.scrollViews.firstMatch.swipeUp() }
        app.buttons["Add Account"].tap()
        XCTAssertTrue(app.navigationBars["Add Account"].waitForExistence(timeout: 8))
        capture("25-add-account")
        let accountName = app.textFields["Account Name"]
        XCTAssertTrue(accountName.waitForExistence(timeout: 5))
        accountName.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        capture("31-account-keyboard")
        let done = app.toolbars.buttons["Done"]
        let doneHittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: done)
        XCTAssertEqual(XCTWaiter.wait(for: [doneHittable], timeout: 5), .completed)
        done.tap()
        let keyboardClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardClosed], timeout: 5), .completed, "Done must dismiss the Account Name keyboard")
        let saveAccount = app.buttons["Save Account"]
        for _ in 0..<4 where !saveAccount.isHittable { app.swipeUp() }
        XCTAssertTrue(saveAccount.waitForExistence(timeout: 5))
        XCTAssertFalse(saveAccount.isEnabled)
        app.navigationBars["Add Account"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        let existing = app.staticTexts["Maybank Savings"]
        if !existing.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(existing.waitForExistence(timeout: 5))
        existing.tap()
        XCTAssertTrue(app.navigationBars["Edit Account"].waitForExistence(timeout: 5))
        capture("29-edit-account")
        app.navigationBars["Edit Account"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        app.tabBars.buttons["Settings"].tap()
        app.buttons["settings.profile"].tap()
        XCTAssertTrue(app.navigationBars["Edit Profile"].waitForExistence(timeout: 5))
        capture("30-profile")
        app.navigationBars["Edit Profile"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        let budget = app.buttons["settings.Monthly Budget"]
        if !budget.isHittable { app.scrollViews.firstMatch.swipeUp() }
        budget.tap()
        XCTAssertTrue(app.alerts["Monthly Budget"].waitForExistence(timeout: 5))
        capture("26-budget")
        app.alerts.buttons["Cancel"].tap()
        let categories = app.buttons["settings.Manage Categories"]
        if !categories.isHittable { app.scrollViews.firstMatch.swipeDown() }
        categories.tap()
        XCTAssertTrue(app.navigationBars["Manage Categories"].waitForExistence(timeout: 5))
        capture("27-categories")
        app.navigationBars["Manage Categories"].buttons["Close"].tap()
        let recurring = app.buttons["settings.Recurring Transactions"]
        if !recurring.isHittable { app.scrollViews.firstMatch.swipeUp() }
        recurring.tap()
        XCTAssertTrue(app.buttons["Add Recurring Transaction"].waitForExistence(timeout: 5))
        app.buttons["Add Recurring Transaction"].tap()
        XCTAssertTrue(app.navigationBars["Add Recurring Transaction"].waitForExistence(timeout: 5))
        capture("28-recurring")
        let saveRecurring = app.buttons["Save Recurring Plan"]
        for _ in 0..<4 where !saveRecurring.exists { app.swipeUp() }
        XCTAssertTrue(saveRecurring.waitForExistence(timeout: 8))
        XCTAssertFalse(saveRecurring.isEnabled)
        app.navigationBars["Add Recurring Transaction"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        app.navigationBars["Recurring Transactions"].buttons["Close"].tap()
        let mode = app.buttons["settings.Operating Mode"]
        if !mode.isHittable { app.scrollViews.firstMatch.swipeUp() }
        mode.tap()
        XCTAssertTrue(app.navigationBars["Operating Mode"].waitForExistence(timeout: 5))
        capture("33-operating-mode")
    }

    @MainActor
    func testAccountsAndGoalsDarkAppearance() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-appearance", "dark", "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage1Dark." + UUID().uuidString]
        app.launch()
        let accounts = app.tabBars.buttons["Accounts"]
        XCTAssertTrue(accounts.waitForExistence(timeout: 15))
        accounts.tap()
        XCTAssertTrue(app.buttons["Add Account"].waitForExistence(timeout: 15))
        assertSelected(app.tabBars.buttons["Accounts"])
        sleep(12)
        capture("22-accounts-dark")
        app.buttons["Set Goals"].tap()
        XCTAssertTrue(app.navigationBars["Asset Allocation Goals"].waitForExistence(timeout: 5))
        capture("23-goals-dark")
    }

    @MainActor
    func testCustomAccountExpenseRenameAndRelaunch() {
        let app = XCUIApplication()
        let suite = "Stage1UI." + UUID().uuidString
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-stage1-test-suite", suite]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Accounts"].tap()
        let add = app.buttons["Add Account"]
        if !add.isHittable { app.scrollViews.firstMatch.swipeUp() }
        add.tap()
        let name = app.textFields["Account Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Test Wallet")
        let balance = app.textFields["Balance"]
        balance.tap(); balance.typeText("20.00")
        app.toolbars.buttons["Done"].tap()
        for _ in 0..<4 where !app.buttons["Save Account"].isHittable { app.swipeUp() }
        app.buttons["Save Account"].tap()
        confirmEditor(app, "Confirm Save")
        let accountSheetClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["Add Account"])
        XCTAssertEqual(XCTWaiter.wait(for: [accountSheetClosed], timeout: 8), .completed)
        let cashRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "accounts.row.", "Cash")).firstMatch
        let walletRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "accounts.row.", "Test Wallet")).firstMatch
        for _ in 0..<4 where !walletRow.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(walletRow.waitForExistence(timeout: 5))
        XCTAssertTrue(cashRow.waitForExistence(timeout: 5))
        let rowID = walletRow.identifier
        let walletID = String(rowID.dropFirst("accounts.row.".count))
        let cashID = String(cashRow.identifier.dropFirst("accounts.row.".count))
        XCTAssertNotNil(UUID(uuidString: walletID))
        XCTAssertNotNil(UUID(uuidString: cashID))
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.navigationBars["New Transaction"].waitForExistence(timeout: 8))
        let amount = app.textFields["Amount (MYR)"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        amount.tap(); amount.typeText("10.01"); app.toolbars.buttons["Done"].tap()
        let source = app.buttons["transaction.account.Account"]
        for _ in 0..<4 where !source.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(source.isHittable)
        source.tap()
        let cash = app.buttons["transaction.account.option.Account." + cashID]
        XCTAssertTrue(cash.waitForExistence(timeout: 5))
        cash.tap()
        let cashSelected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Cash"), object: source)
        XCTAssertEqual(XCTWaiter.wait(for: [cashSelected], timeout: 5), .completed)
        source.tap()
        let walletOption = app.buttons["transaction.account.option.Account." + walletID]
        XCTAssertTrue(walletOption.waitForExistence(timeout: 5))
        walletOption.tap()
        let walletSelected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Test Wallet"), object: source)
        XCTAssertEqual(XCTWaiter.wait(for: [walletSelected], timeout: 5), .completed)
        let saveTransaction = app.buttons["Save Transaction"]
        for _ in 0..<4 where !saveTransaction.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(saveTransaction.isHittable)
        saveTransaction.tap()
        confirmEditor(app, "Confirm Save")
        let transactionClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["New Transaction"])
        XCTAssertEqual(XCTWaiter.wait(for: [transactionClosed], timeout: 8), .completed)
        app.tabBars.buttons["Accounts"].tap()
        let wallet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "accounts.row.", "Test Wallet")).firstMatch
        for _ in 0..<4 where !wallet.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(wallet.isHittable)
        XCTAssertEqual(wallet.identifier, rowID)
        XCTAssertTrue(wallet.label.contains("RM 9.99"))
        wallet.tap()
        XCTAssertTrue(app.navigationBars["Edit Account"].waitForExistence(timeout: 5))
        let edit = app.textFields["Account Name"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap(); edit.press(forDuration: 1)
        app.menuItems["Select All"].tap(); edit.typeText("Renamed Wallet")
        app.toolbars.buttons["Done"].tap()
        for _ in 0..<4 where !app.buttons["Save Account"].isHittable { app.swipeUp() }
        app.buttons["Save Account"].tap()
        confirmEditor(app, "Confirm Save")
        let editClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["Edit Account"])
        XCTAssertEqual(XCTWaiter.wait(for: [editClosed], timeout: 8), .completed)
        let renamedRow = app.buttons[rowID]
        XCTAssertTrue(renamedRow.waitForExistence(timeout: 5))
        XCTAssertTrue(renamedRow.label.contains("Renamed Wallet"))
        XCTAssertTrue(renamedRow.label.contains("RM 9.99"))
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Accounts"].tap()
        let persistedRow = app.buttons[rowID]
        for _ in 0..<4 where !persistedRow.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(persistedRow.waitForExistence(timeout: 8))
        XCTAssertTrue(persistedRow.label.contains("Renamed Wallet"))
        XCTAssertTrue(persistedRow.label.contains("RM 9.99"))
    }

    @MainActor
    func testManualAdjustmentPersistsAndExcludesOrdinaryTotals() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-smart-pocket-native-parity-lazy", "NO", "-stage1-test-suite", "Stage2B3." + UUID().uuidString]
        app.launch()
        // SwiftUI can expose grouped text as StaticText or another AX type.
        // Match the visible monetary label independently of that classification.
        func dashboardMetric(_ name: String) -> String {
            let query = app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH %@", "\(name), RM ")
            )
            let element = query.firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 15), "Missing dashboard metric: \(name)")
            XCTAssertEqual(query.count, 1, "Ambiguous dashboard metric: \(name)")
            let label = element.label
            let amount = String(label.dropFirst("\(name), RM ".count))
            XCTAssertNotNil(amount.range(of: #"^[0-9][0-9,]*\.[0-9]{2}$"#, options: .regularExpression),
                            "Expected a displayed monetary amount for \(name), got: \(label)")
            return label
        }
        let incomeBefore = dashboardMetric("Income")
        let expenseBefore = dashboardMetric("Expense")
        app.tabBars.buttons["Accounts"].tap()
        let add = app.buttons["Add Account"]
        for _ in 0..<4 where !add.isHittable { app.scrollViews.firstMatch.swipeUp() }
        add.tap()
        let name = app.textFields["Account Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Correction Test")
        let balance = app.textFields["Balance"]
        balance.tap(); balance.typeText("20.00"); app.toolbars.buttons["Done"].tap()
        for _ in 0..<4 where !app.buttons["Save Account"].isHittable { app.swipeUp() }
        app.buttons["Save Account"].tap()
        confirmEditor(app, "Confirm Save")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "accounts.row.", "Correction Test")).firstMatch
        for _ in 0..<4 where !row.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let rowID = row.identifier
        row.tap()
        XCTAssertTrue(app.buttons["Adjust Balance"].waitForExistence(timeout: 5))
        app.buttons["Adjust Balance"].tap()
        let target = app.textFields["Target balance"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap(); target.typeText("12.34")
        app.toolbars.buttons["Done"].tap()
        app.buttons["adjustment.save"].tap()
        confirmEditor(app, "Confirm Save")
        XCTAssertTrue(app.navigationBars["Edit Account"].waitForExistence(timeout: 5))
        app.navigationBars["Edit Account"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        let updated = app.buttons[rowID]
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertTrue(updated.label.contains("RM 12.34"))
        app.tabBars.buttons["Home"].tap()
        XCTAssertEqual(dashboardMetric("Income"), incomeBefore)
        XCTAssertEqual(dashboardMetric("Expense"), expenseBefore)
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accounts"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Accounts"].tap()
        for _ in 0..<4 where !app.buttons[rowID].isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(app.buttons[rowID].label.contains("RM 12.34"))
        app.tabBars.buttons["Home"].tap()
        XCTAssertEqual(dashboardMetric("Income"), incomeBefore)
        XCTAssertEqual(dashboardMetric("Expense"), expenseBefore)
        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.scrollViews.firstMatch.swipeUp() }
        viewAll.tap()
        app.buttons["All Type"].tap()
        app.buttons["Adjustment"].tap()
        let correction = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Adjustment", "7.66")).firstMatch
        XCTAssertTrue(correction.waitForExistence(timeout: 5))
        XCTAssertTrue(correction.label.contains("−"))
    }

    @MainActor
    func testInvestmentUpdateShowsBalanceAndHistory() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_MY", "-stage1-test-suite", "Stage2B3Investment." + UUID().uuidString]
        app.launch()
        app.tabBars.buttons["Accounts"].tap()
        let add = app.buttons["Add Account"]
        for _ in 0..<4 where !add.isHittable { app.scrollViews.firstMatch.swipeUp() }
        add.tap()
        app.buttons["Investment"].firstMatch.tap()
        let name = app.textFields["Account Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Fund Test")
        let balance = app.textFields["Balance"]
        XCTAssertEqual(name.value as? String, "Fund Test")
        balance.tap(); balance.typeText("20.00")
        XCTAssertEqual(balance.value as? String, "20.00")
        capture("36-investment-account-input")
        dismissAccountEntryKeyboard(app)
        let save = app.buttons["Save Account"]
        for _ in 0..<4 where !save.isHittable { app.swipeUp() }
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        confirmEditor(app, "Confirm Save")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "accounts.row.", "Fund Test")).firstMatch
        for _ in 0..<4 where !row.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let rowID = row.identifier
        row.tap()
        app.buttons["Update Value"].tap()
        let target = app.textFields["New value"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap(); target.typeText("17.50"); app.toolbars.buttons["Done"].tap()
        app.buttons["investment.review"].tap()
        confirmEditor(app, "Continue to Review")
        app.buttons["Confirm Update"].tap()
        XCTAssertTrue(app.navigationBars["Edit Account"].waitForExistence(timeout: 5))
        app.navigationBars["Edit Account"].buttons["Cancel"].tap()
        confirmEditor(app, "Discard Changes")
        XCTAssertTrue(app.buttons[rowID].label.contains("17.50"))
        app.tabBars.buttons["Home"].tap()
        let viewAll = app.buttons["View All"]
        for _ in 0..<4 where !viewAll.isHittable { app.scrollViews.firstMatch.swipeUp() }
        viewAll.tap()
        app.buttons["All Type"].tap()
        app.buttons["Investment P/L"].tap()
        let loss = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Investment P/L", "2.50")).firstMatch
        XCTAssertTrue(loss.waitForExistence(timeout: 5))
        XCTAssertTrue(loss.label.contains("−"))
    }

    @MainActor
    private func assertSelected(_ tab: XCUIElement) {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: tab)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
    }

    @MainActor
    private func dismissAccountEntryKeyboard(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return } // No dismissal is needed if already closed.
        let done = app.buttons.matching(NSPredicate(format: "label == %@", "Done")).firstMatch
        if done.waitForExistence(timeout: 4), done.isHittable {
            done.tap()
        } else {
            // The account Form supports interactive keyboard dismissal by scrolling.
            app.swipeUp()
        }
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed, "Account keyboard remains visible")
    }

    // The two transaction/shortcut recordings show a real visible Done control,
    // but the Intel runner missed its action. Retain the keyboard-closed
    // requirement and use the live Done control, with one interactive-scroll
    // fallback supported by both editors.
    @MainActor
    private func dismissVisibleEditorKeyboard(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        func keyboardClosed(timeout: TimeInterval) -> Bool {
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
            return XCTWaiter.wait(for: [closed], timeout: timeout) == .completed
        }
        let done = app.buttons.matching(NSPredicate(format: "label == %@", "Done")).firstMatch
        if done.waitForExistence(timeout: 5), done.isHittable {
            done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if keyboardClosed(timeout: 8) { return }
        }
        if keyboard.exists { app.swipeUp() }
        if !keyboardClosed(timeout: 12) {
            capture("editor-keyboard-not-dismissed")
            XCTFail("The editor keyboard remains visible after Done and an interactive scroll.")
        }
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
