import XCTest

final class Stage1LedgerTests: XCTestCase {
    func testIconSyncKeysStableAcrossIndependentFlutterImportsAndRestoreOnlyMissing() throws {
        let source = try JSONSerialization.data(withJSONObject: flutterSchema2BackupFixture(uid: "icon-sync-fixture"))
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var first = try Stage1FlutterMigration.prepare(source, sourceTimeZone: zone).ledger
        let second = try Stage1FlutterMigration.prepare(source, sourceTimeZone: zone).ledger
        let assets = try first.iconAssets()
        XCTAssertEqual(Set(assets.map(\.stableKey)), Set(try second.iconAssets().map(\.stableKey)))
        XCTAssertEqual(assets.count, 4)
        let account = try XCTUnwrap(assets.first(where: { $0.kind == .account }))
        let category = try XCTUnwrap(assets.first(where: { $0.kind == .category }))
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jD2sAAAAASUVORK5CYII="))
        let before = try first.balances()
        let entries = first.entries
        XCTAssertEqual(try first.restoreMissingIcons([account.stableKey: png, category.stableKey: png]), 2)
        XCTAssertEqual(try first.balances(), before)
        XCTAssertEqual(first.entries, entries)
        XCTAssertEqual(try first.restoreMissingIcons([account.stableKey: png]), 0)
        let unchanged = first
        XCTAssertThrowsError(try first.restoreMissingIcons(["wrong-key": png]))
        XCTAssertEqual(first, unchanged)
        let missing = try XCTUnwrap(first.iconAssets().first(where: { $0.png == nil }))
        XCTAssertThrowsError(try first.restoreMissingIcons([missing.stableKey: Data("invalid".utf8)]))
        XCTAssertEqual(first, unchanged)
    }

    func testCustomIconBoundsRoundTripAndLedgerInvariant() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jD2sAAAAASUVORK5CYII="))
        XCTAssertTrue(Stage1CustomIcon.valid(png))
        XCTAssertFalse(Stage1CustomIcon.valid(Data(repeating: 0, count: 64 * 1024 + 1)))
        var oversized = png
        oversized[16] = 1
        XCTAssertFalse(Stage1CustomIcon.valid(oversized))
        XCTAssertFalse(Stage1CustomIcon.valid(Data("not an image".utf8)))
        var fixture = flutterSchema2BackupFixture(uid: "icon-fixture")
        var collections = try XCTUnwrap(fixture["collections"] as? [String: [[String: Any]]])
        var cats = try XCTUnwrap(collections["categories"])
        var categoryData = try XCTUnwrap(cats[0]["data"] as? [String: Any])
        categoryData["icon"] = "shopee"
        cats[0]["data"] = categoryData
        collections["categories"] = cats
        fixture["collections"] = collections
        let backup = try Stage1FlutterMigration.prepare(JSONSerialization.data(withJSONObject: fixture),
            sourceTimeZone: XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        XCTAssertEqual(backup.ledger.categories?.first?.icon, "shopee")
        var candidate = backup.ledger
        let previous = try candidate.balances()
        var category = try XCTUnwrap(candidate.categories?.first)
        category.customIconPNG = png
        try candidate.saveCategory(category)
        candidate.accounts[0].providerLogoPNG = png
        let roundTrip = try Stage1NativeBackup.decode(Stage1NativeBackup(ledger: candidate).encoded())
        XCTAssertEqual(try roundTrip.ledger.balances(), previous)
        XCTAssertEqual(roundTrip.ledger.accounts[0].providerLogoPNG, png)
        XCTAssertEqual(roundTrip.ledger.categories?.first?.customIconPNG, png)
        candidate.accounts[0].providerLogoPNG = oversized
        XCTAssertThrowsError(try Stage1NativeBackup(ledger: candidate).validated())
    }

    func testPersonalStoreNeverSeedsAndRejectsWrongOwnerOrReplay() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("personal.json")
        let owner = "fixture-owner-a"
        let store = Stage1PersonalStore(fileURL: file, expectedOwnerUID: owner)
        XCTAssertNil(try store.load(verifiedUID: owner))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertThrowsError(try store.load(verifiedUID: nil))
        XCTAssertThrowsError(try store.load(verifiedUID: "fixture-owner-b"))
        let source = try JSONSerialization.data(withJSONObject: flutterSchema2BackupFixture(uid: owner))
        let foreign = try JSONSerialization.data(withJSONObject: flutterSchema2BackupFixture(uid: "fixture-owner-b"))
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let backup = try Stage1FlutterMigration.prepare(source, sourceTimeZone: tz)
        XCTAssertThrowsError(try store.initializeFromFlutter(
            Stage1FlutterMigration.prepare(foreign, sourceTimeZone: tz), verifiedUID: owner))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let initial = try store.initializeFromFlutter(backup, verifiedUID: owner)
        XCTAssertEqual(initial.revision, 1)
        XCTAssertEqual(initial.ledger.accounts.count, 2)
        XCTAssertEqual(initial.ledger.entries.count, 4)
        XCTAssertEqual(try initial.ledger.balances().values.reduce(0, +), 5700)
        XCTAssertEqual(try store.load(verifiedUID: owner), initial)
        XCTAssertThrowsError(try store.initializeFromFlutter(backup, verifiedUID: owner))
        let another = Stage1PersonalStore(fileURL: file, expectedOwnerUID: "fixture-owner-b")
        XCTAssertThrowsError(try another.load(verifiedUID: "fixture-owner-b"))
        XCTAssertEqual(try store.load(verifiedUID: owner), initial)
    }

    func testPersonalStorePersistsAndRejectsStaleOrCorruptWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("personal.json")
        let owner = "fixture-owner"
        let store = Stage1PersonalStore(fileURL: file, expectedOwnerUID: owner)
        let source = try JSONSerialization.data(withJSONObject: flutterSchema2BackupFixture(uid: owner))
        let backup = try Stage1FlutterMigration.prepare(source, sourceTimeZone: XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        let initial = try store.initializeFromFlutter(backup, verifiedUID: owner)
        var update = initial.ledger
        update.profileName = "Personal fixture"
        let saved = try store.save(update, replacing: initial, verifiedUID: owner)
        XCTAssertEqual(saved.revision, 2)
        XCTAssertEqual(try Stage1PersonalStore(fileURL: file, expectedOwnerUID: owner).load(verifiedUID: owner), saved)
        XCTAssertThrowsError(try store.save(update, replacing: initial, verifiedUID: owner))
        XCTAssertThrowsError(try store.save(update, replacing: saved, verifiedUID: nil))
        var invalid = update
        invalid.profileName = ""
        XCTAssertThrowsError(try store.save(invalid, replacing: saved, verifiedUID: owner))
        XCTAssertEqual(try store.load(verifiedUID: owner), saved)
        var missingOrigin = update
        missingOrigin.flutterMigrationArchive = nil
        XCTAssertThrowsError(try store.save(missingOrigin, replacing: saved, verifiedUID: owner))
        XCTAssertEqual(try store.load(verifiedUID: owner), saved)
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: file)
        XCTAssertThrowsError(try store.load(verifiedUID: owner))
        XCTAssertThrowsError(try store.initializeFromFlutter(backup, verifiedUID: owner))
        XCTAssertThrowsError(try store.save(update, replacing: saved, verifiedUID: owner))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }

    func testMonthlyReportUsesExactSelectedMonthAndExcludesNonCashflow() throws {
        let a = UUID(), b = UUID()
        let date = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-24"))
        let prev = try XCTUnwrap(Stage1Ledger.recurringDate("2026-11-24"))
        var ledger = Stage1Ledger(accounts: [
            .init(id: a, name: "Cash", liquid: true, openingMinor: 10000),
            .init(id: b, name: "Investment", liquid: false, openingMinor: 20000, type: "Investment")], entries: [
                .init(id: UUID(), title: "Income", minor: 2000, kind: .income, accountID: a, targetID: nil, category: "Salary", date: date),
                .init(id: UUID(), title: "Expense", minor: 350, kind: .expense, accountID: a, targetID: nil, category: "Food", date: date),
                .init(id: UUID(), title: "Transfer", minor: 1000, kind: .transfer, accountID: a, targetID: b, category: nil, date: date),
                .init(id: UUID(), title: "Correction", minor: -100, kind: .adjustment, accountID: a, targetID: nil, category: nil, date: date),
                .init(id: UUID(), title: "Market loss", minor: -500, kind: .investment, accountID: b, targetID: nil, category: nil, date: date),
                .init(id: UUID(), title: "Prior month", minor: 200, kind: .expense, accountID: a, targetID: nil, category: "Food", date: prev)
            ])
        try ledger.initializeBudgets()
        try ledger.setBudget(300, month: date)
        let report = try ledger.monthlyReport(for: date)
        XCTAssertEqual(report.monthKey, "2026-12")
        XCTAssertEqual(report.income, 2000); XCTAssertEqual(report.expense, 350)
        XCTAssertEqual(report.net, 1650); XCTAssertEqual(report.budget, 300)
        XCTAssertEqual(report.investmentChange, -500)
        XCTAssertEqual(report.totalAssets, 30850)
        XCTAssertEqual(report.topTransactions.count, 5)
        XCTAssertTrue(report.insight.contains("exceeded"))
        XCTAssertEqual(try ledger.monthlyReport(for: prev).expense, 200)
        XCTAssertEqual(try ledger.monthlyReport(for: prev).budget, 0)
    }


    func testIsolatedFixtureCloudBackupOwnerIsolationRetryConflictAndRevocation() throws {
        let id = UUID()
        var ledger = Stage1Ledger(accounts: [.init(id: id, name: "Synthetic cash", liquid: true, openingMinor: 1000)], entries: [])
        try ledger.initializeCategories(); try ledger.initializeShortcuts()
        try ledger.initializeBudgets(); try ledger.initializeRecurrences()
        let backup = Stage1NativeBackup(ledger: ledger)
        var service = Stage1FixtureCloudBackupService()
        let a = try service.openFixtureSession(ownerID: "fixture-a")
        let b = try service.openFixtureSession(ownerID: "fixture-b")
        let op = UUID()
        let first = try service.upload(backup, session: a, operationID: op, expectedVersion: nil)
        XCTAssertEqual(first.version, 1)
        XCTAssertEqual(try service.upload(backup, session: a, operationID: op, expectedVersion: nil), first)
        XCTAssertEqual(try service.latest(session: a), first)
        XCTAssertThrowsError(try service.latest(session: b)) { XCTAssertEqual($0 as? Stage1CloudBackupError, .missing) }
        let forged = Stage1CloudSession(ownerID: "fixture-a", sessionID: b.sessionID)
        XCTAssertThrowsError(try service.latest(session: forged)) { XCTAssertEqual($0 as? Stage1CloudBackupError, .ownerMismatch) }
        var edited = backup
        edited.ledger.accounts[0].openingMinor = 500
        XCTAssertThrowsError(try service.upload(edited, session: a, operationID: op, expectedVersion: 1))
        XCTAssertThrowsError(try service.upload(edited, session: a, operationID: UUID(), expectedVersion: nil))
        service.online = false
        XCTAssertThrowsError(try service.upload(edited, session: a, operationID: UUID(), expectedVersion: 1))
        service.online = true
        XCTAssertEqual(try service.latest(session: a), first)
        let saved = try service.upload(edited, session: a, operationID: UUID(), expectedVersion: 1)
        XCTAssertEqual(saved.version, 2)
        XCTAssertEqual(try saved.backup.ledger.balances()[id], 500)
        service.revoke(session: a)
        XCTAssertThrowsError(try service.latest(session: a)) { XCTAssertEqual($0 as? Stage1CloudBackupError, .invalidSession) }
        XCTAssertThrowsError(try service.openFixtureSession(ownerID: "actual-user"))
        XCTAssertThrowsError(try service.latest(session: b))
    }



    func testFlutterMigrationClassifiesInvestmentOnceAndPausesImportedRecurring() throws {
        let stamp: [String: Any] = ["__ts": 1798070400000]
        func row(_ id: String, _ data: [String: Any]) -> [String: Any] { ["id": id, "data": data] }
        var collections: [String: [[String: Any]]] = [:]
        for name in ["accounts", "transactions", "categories", "budgets", "shortcuts", "asset_profiles",
                     "investment_pnl_logs", "recurring", "recurring_plans", "recurring_executions", "system_notifications"] {
            collections[name] = []
        }
        collections["accounts"] = [
            row("cash", ["name": "Cash", "type": "cash", "tag": "daily_use", "is_liquid": true, "balance": 16.50]),
            row("fund", ["name": "Investment", "type": "investment", "tag": "investment", "is_liquid": false, "balance": 110])
        ]
        collections["categories"] = [row("food", ["name": "Food", "type": "expense"])]
        collections["transactions"] = [
            row("pnl-adjustment", ["type": "adjustment", "amount": 10, "account_id": "fund", "splits": ["fund": 10], "datetime": stamp]),
            row("rtx_1798070400000_planA", ["type": "expense", "amount": 3.50, "account_id": "cash", "category_id": "food",
                                          "source": "recurring", "datetime": stamp])
        ]
        collections["investment_pnl_logs"] = [row("logA", ["account_id": "fund", "old_balance": 100, "new_balance": 110,
            "diff": 10, "pnl_type": "profit", "created_at": stamp])]
        collections["recurring_plans"] = [row("planA", ["type": "expense", "label": "Coffee", "amount": 3.50,
            "accountId": "cash", "categoryId": "food", "intervalDays": 1, "startDate": stamp,
            "endDate": ["__ts": 1798329600000], "nextRunAt": ["__ts": 1798156800000], "active": true, "version": 1])]
        collections["recurring_executions"] = [row("planA_2026-12-24_v1", ["planId": "planA", "date": stamp, "status": "success"])]
        let source: [String: Any] = ["schema_version": 2, "exported_at": "2026-12-24T12:00:00Z",
            "uid": "synthetic", "user": ["settings": ["app_mode": "detailed"]], "collections": collections]
        let bytes = try JSONSerialization.data(withJSONObject: source)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var ledger = try Stage1FlutterMigration.prepare(bytes, sourceTimeZone: utc).ledger
        let ids = try XCTUnwrap(ledger.flutterMigrationArchive?.sourceIDs)
        let cash = try XCTUnwrap(ids["accounts"]?["cash"])
        let fund = try XCTUnwrap(ids["accounts"]?["fund"])
        XCTAssertEqual(try ledger.balances(), [cash: 1650, fund: 11000])
        XCTAssertEqual(ledger.accounts.first(where: { $0.id == fund })?.openingMinor, 10000)
        XCTAssertEqual(ledger.entries.filter { $0.kind == .investment }.map(\.minor), [1000])
        XCTAssertEqual(ledger.entries.count, 2) // no extra event for mirrored P/L log
        XCTAssertEqual(ledger.recurringPlans?.first?.active, false)
        XCTAssertEqual(ledger.recurringReceipts?.first?.succeeded, true)
        XCTAssertEqual(try ledger.runDueRecurrences(now: Date(timeIntervalSince1970: 1798156800)).posted, 0)
        XCTAssertEqual(try ledger.balances(), [cash: 1650, fund: 11000])

        // Lost-response or duplicate history cannot be silently repaired.
        var bad = source, changed = collections
        changed["recurring_executions"] = []
        bad["collections"] = changed
        XCTAssertThrowsError(try Stage1FlutterMigration.prepare(JSONSerialization.data(withJSONObject: bad), sourceTimeZone: utc))
        changed = collections
        changed["investment_pnl_logs"]?[0]["data"] = ["account_id": "fund", "old_balance": 100, "new_balance": 111,
            "diff": 11, "pnl_type": "profit", "created_at": stamp]
        bad["collections"] = changed
        XCTAssertThrowsError(try Stage1FlutterMigration.prepare(JSONSerialization.data(withJSONObject: bad), sourceTimeZone: utc))
    }

    @MainActor
    func testFlutterSchemaV2CoreMigrationReconcilesCurrentBalancesExactly() async throws {
        let source = flutterSchema2BackupFixture(uid: "synthetic-test")
        let collections = try XCTUnwrap(source["collections"] as? [String: [[String: Any]]])
        let bytes = try JSONSerialization.data(withJSONObject: source, options: [.sortedKeys])
        let migrated = try Stage1FlutterMigration.prepare(bytes)
        let archive = try XCTUnwrap(migrated.ledger.flutterMigrationArchive)
        let cash = try XCTUnwrap(archive.sourceIDs["accounts"]?["cash"])
        let saving = try XCTUnwrap(archive.sourceIDs["accounts"]?["saving"])
        XCTAssertEqual(archive.sourceJSON, bytes)
        XCTAssertEqual(archive.counts["transactions"], 4)
        XCTAssertEqual(migrated.ledger.accounts.first(where: { $0.id == cash })?.openingMinor, 3000)
        XCTAssertEqual(migrated.ledger.accounts.first(where: { $0.id == saving })?.openingMinor, 3000)
        XCTAssertEqual(try migrated.ledger.balances(), [cash: 1950, saving: 3750])
        XCTAssertEqual(migrated.ledger.monthlyBudgets?["2026-12"], 20000)
        XCTAssertEqual(migrated.ledger.allocationGoal, try Stage1AllocationGoal.make(enabled: false, percentages: [20, 40, 40], tolerance: 1.25))
        XCTAssertNil(migrated.ledger.profileName) // original v2 does not export auth display name

        XCTAssertEqual(migrated.ledger.shortcuts?.first?.minor, 350)
        XCTAssertEqual(try Stage1NativeBackup.decode(migrated.encoded()), migrated)

        let cloud = MockFlutterCloudBackupSource(uid: "synthetic-test")
        let document = FlutterCloudBackupDocument(id: "fixture", fields: [
            "_id": "fixture", "user_id": "synthetic-test", "schema_version": 2, "payload": source
        ])
        cloud.document = document
        let loaded = try await FlutterCloudBackupPreview.load(from: cloud, for: "synthetic-test", sourceTimeZone: .current)
        let preview = try XCTUnwrap(loaded)
        XCTAssertEqual(preview.summary.accountCount, 2)
        XCTAssertEqual(preview.summary.transactionCount, 4)
        XCTAssertEqual(preview.summary.totalMinor, 5700)
        XCTAssertEqual(preview.backup.ledger.flutterMigrationArchive?.sourceJSON, bytes)

        var didRestore = false
        let result = try preview.confirm(using: cloud, replacing: migrated.ledger) { backup, expected in
            didRestore = true
            XCTAssertEqual(backup.ledger, preview.backup.ledger)
            XCTAssertEqual(expected, migrated.ledger)
            return "Local ledger changed"
        }
        XCTAssertTrue(didRestore)
        XCTAssertEqual(result, "Local ledger changed")
        try cloud.signOut()
        XCTAssertThrowsError(try preview.confirm(using: cloud, replacing: migrated.ledger) { _, _ in
            XCTFail("Signed-out preview reached the local restore callback")
            return nil
        })

        cloud.currentUID = "different-user"
        do {
            _ = try await FlutterCloudBackupPreview.load(from: cloud, for: "different-user", sourceTimeZone: .current)
            XCTFail("A backup owned by another UID was accepted")
        } catch FlutterCloudBackupError.invalidBackup {}

        cloud.currentUID = "synthetic-test"
        var wrongPayload = source
        wrongPayload["uid"] = "different-user"
        cloud.document = FlutterCloudBackupDocument(id: "fixture", fields: [
            "_id": "fixture", "user_id": "synthetic-test", "schema_version": 2, "payload": wrongPayload
        ])
        do {
            _ = try await FlutterCloudBackupPreview.load(from: cloud, for: "synthetic-test", sourceTimeZone: .current)
            XCTFail("A payload for another UID was accepted")
        } catch FlutterCloudBackupError.invalidBackup {}

        cloud.document = nil
        let missing = try await FlutterCloudBackupPreview.load(from: cloud, for: "synthetic-test", sourceTimeZone: .current)
        XCTAssertNil(missing)

        cloud.document = document
        cloud.sessionChangesDuringRead = true
        do {
            _ = try await FlutterCloudBackupPreview.load(from: cloud, for: "synthetic-test", sourceTimeZone: .current)
            XCTFail("A stale response survived a session change")
        } catch FlutterCloudBackupError.sessionChanged {}

        // Never silently discard ambiguous financial histories.
        var bad = source
        var altered = collections
        altered["recurring_executions"] = [["id": "unknown", "data": ["status": "success"]]]
        bad["collections"] = altered
        XCTAssertThrowsError(try Stage1FlutterMigration.prepare(JSONSerialization.data(withJSONObject: bad)))
        altered = collections
        altered["accounts"]?[0]["data"] = ["name": "Cash", "type": "cash", "tag": "DAILY_USE", "is_liquid": true, "balance": 19.503]
        bad["collections"] = altered
        XCTAssertThrowsError(try Stage1FlutterMigration.prepare(JSONSerialization.data(withJSONObject: bad)))
    }


    func testAllocationAndLocalProfilePersistWithoutChangingBalanceAndRoundTripBackup() throws {
        let suite = "Preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Stage1Store(defaults: defaults)
        var state = Stage1Ledger(accounts: [
            .init(id: UUID(), name: "Cash", liquid: true, openingMinor: 5000)], entries: [])
        try state.initializeCategories(); try state.initializeShortcuts()
        try state.initializeBudgets(); try state.initializeRecurrences()
        let oldBytes = try JSONEncoder().encode(state)
        XCTAssertNil(try JSONDecoder().decode(Stage1Ledger.self, from: oldBytes).allocationGoal)
        let initial = try state.balances()
        state.profileName = "Fixture Profile"
        state.allocationGoal = try .make(enabled: false, percentages: [20, 40, 40], tolerance: 1.25)
        try store.save(state)
        XCTAssertEqual(try store.load(), state)
        XCTAssertEqual(try store.load().balances(), initial)
        let backup = Stage1NativeBackup(ledger: state)
        XCTAssertEqual(try Stage1NativeBackup.decode(backup.encoded()), backup)
        XCTAssertThrowsError(try Stage1AllocationGoal.make(enabled: true, percentages: [99, 40, 40], tolerance: 1))
        var invalid = state
        invalid.allocationGoal?.targetHundredths = [10000, 10000, 0]
        XCTAssertThrowsError(try store.save(invalid))
        XCTAssertEqual(try store.load(), state)
    }

    func testNativeBackupRoundTripAndRestoreRecoveryBytes() throws {
        let suite = "NativeBackup." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = UUID(), b = UUID()
        var state = Stage1Ledger(accounts: [
            .init(id: a, name: "Cash", liquid: true, openingMinor: 2000),
            .init(id: b, name: "Savings", liquid: true, openingMinor: 3000)], entries: [])
        try state.initializeCategories(); try state.initializeShortcuts()
        try state.initializeBudgets(); try state.initializeRecurrences()
        let food = try XCTUnwrap(state.categories?.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let date = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-24"))
        try state.setBudget(1200, month: date)
        try state.upsert(.init(id: UUID(), title: "Groceries", minor: 350, kind: .expense,
                               accountID: a, targetID: nil, category: food.name, date: date, categoryID: food.id))
        let plan = Stage1RecurringPlan(id: UUID(), label: "Recurring Transfer", minor: 200, kind: .transfer,
            accountID: a, targetID: b, intervalDays: 1, startDay: "2026-12-24", endDay: "2026-12-24", nextDay: "2026-12-24")
        try state.saveRecurringPlan(plan, now: date)
        XCTAssertEqual(try state.runDueRecurrences(now: date).posted, 1)
        let backup = Stage1NativeBackup(ledger: state, exportedAt: date)
        let decoded = try Stage1NativeBackup.decode(backup.encoded())
        XCTAssertEqual(decoded, backup)
        XCTAssertEqual(try decoded.preview().accountCount, 2)
        XCTAssertEqual(try decoded.preview().transactionCount, 2)
        XCTAssertEqual(try decoded.preview().totalMinor, 4650)
        var changed = state
        try changed.upsert(.init(id: UUID(), title: "Another expense", minor: 100, kind: .expense,
                                  accountID: a, targetID: nil, category: food.name, date: date, categoryID: food.id))
        let store = Stage1Store(defaults: defaults)
        try store.save(changed)
        let previousBytes = try XCTUnwrap(defaults.data(forKey: Stage1Store.key))
        XCTAssertThrowsError(try store.restoreNativeBackup(decoded, replacing: state))
        XCTAssertEqual(defaults.data(forKey: Stage1Store.key), previousBytes)
        XCTAssertNil(defaults.data(forKey: Stage1Store.preRestoreRecoveryKey))
        XCTAssertEqual(try store.restoreNativeBackup(decoded, replacing: changed), state)
        XCTAssertEqual(try store.load(), state)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.preRestoreRecoveryKey), previousBytes)
        var reopened = try store.load()
        XCTAssertEqual(try reopened.runDueRecurrences(now: date).posted, 0)
        XCTAssertEqual(try reopened.balances(), try state.balances())
    }

    func testNativeBackupRejectsInvalidFormatDuplicateIDsAndDanglingReferences() throws {
        let account = UUID()
        var state = Stage1Ledger(accounts: [.init(id: account, name: "Cash", liquid: true, openingMinor: 1000)], entries: [])
        try state.initializeCategories(); try state.initializeShortcuts()
        try state.initializeBudgets(); try state.initializeRecurrences()
        let cat = try XCTUnwrap(state.categories?.first(where: { $0.kind == .expense }))
        let entry = Stage1Entry(id: UUID(), title: "Expense", minor: 100, kind: .expense,
                               accountID: account, targetID: nil, category: cat.name, date: .now, categoryID: cat.id)
        try state.upsert(entry)
        var backup = Stage1NativeBackup(ledger: state)
        backup.schemaVersion = 999
        XCTAssertThrowsError(try Stage1NativeBackup.decode(JSONEncoder().encode(backup)))
        backup.schemaVersion = Stage1NativeBackup.version
        backup.ledger.entries.append(entry)
        XCTAssertThrowsError(try backup.encoded())
        backup.ledger = state
        backup.ledger.entries[0].accountID = UUID()
        XCTAssertThrowsError(try Stage1NativeBackup.decode(JSONEncoder().encode(backup)))
        XCTAssertThrowsError(try Stage1NativeBackup.decode(Data("not JSON".utf8)))
        XCTAssertThrowsError(try Stage1NativeBackup.decode(Data()))
    }


    func testRecurringV7MigrationPostingRelaunchAndFutureEdit() throws {
        let suite = "Stage2E." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = UUID()
        var state = Stage1Ledger(accounts: [.init(id: account, name: "Cash", liquid: true, openingMinor: 2000)], entries: [])
        try state.initializeCategories()
        try state.initializeShortcuts()
        try state.initializeBudgets()
        let bytes = try JSONEncoder().encode(state)
        defaults.set(bytes, forKey: Stage1Store.stage2DKey)
        let store = Stage1Store(defaults: defaults)
        state = try store.load()
        try state.initializeRecurrences()
        let food = try XCTUnwrap(state.categories?.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let today = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-24"))
        let tomorrow = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-25"))
        var plan = Stage1RecurringPlan(id: UUID(), label: "Recurring lunch", minor: 350, kind: .expense, accountID: account, categoryID: food.id, intervalDays: 1, startDay: "2026-12-24", endDay: "2026-12-26", nextDay: "2026-12-24")
        try state.saveRecurringPlan(plan, now: today)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 1)
        XCTAssertEqual(try state.balances()[account], 1650)
        XCTAssertEqual(state.entries.first?.source, "recurring")
        try store.save(state)
        state = try store.load()
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 0)
        XCTAssertEqual(try state.balances()[account], 1650)
        plan.minor = 500
        try state.saveRecurringPlan(plan, now: today)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 0)
        XCTAssertEqual(try state.runDueRecurrences(now: tomorrow).posted, 1)
        XCTAssertEqual(try state.balances()[account], 1150)
        XCTAssertEqual(state.entries.map(\.minor), [350, 500])
        try state.deleteRecurringPlan(plan.id)
        XCTAssertEqual(state.recurringReceipts?.count, 2)
        XCTAssertEqual(try state.balances()[account], 1150)
        try store.save(state)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2DKey), bytes)
    }

    func testRecurringInsufficientFundsRetryAndPause() throws {
        let account = UUID()
        var state = Stage1Ledger(accounts: [.init(id: account, name: "Cash", liquid: true, openingMinor: 100)], entries: [])
        try state.initializeCategories(); try state.initializeRecurrences()
        let food = try XCTUnwrap(state.categories?.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let today = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-24"))
        let plan = Stage1RecurringPlan(id: UUID(), label: "Recurring expense", minor: 350, kind: .expense, accountID: account, categoryID: food.id, intervalDays: 1, startDay: "2026-12-24", endDay: "2026-12-24", nextDay: "2026-12-24")
        try state.saveRecurringPlan(plan, now: today)
        XCTAssertEqual(try state.runDueRecurrences(now: today).failed, 1)
        XCTAssertEqual(try state.balances()[account], 100)
        XCTAssertTrue(state.entries.isEmpty)
        XCTAssertEqual(state.recurringPlans?.first?.nextDay, "2026-12-24")
        XCTAssertEqual(state.recurringReceipts?.first?.failure, "Insufficient balance.")
        try state.setRecurringActive(plan.id, active: false)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 0)
        let salary = try XCTUnwrap(state.categories?.first(where: { $0.kind == .income }))
        try state.upsert(.init(id: UUID(), title: "Fund", minor: 500, kind: .income, accountID: account, targetID: nil, category: salary.name, date: today, categoryID: salary.id))
        try state.setRecurringActive(plan.id, active: true)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 1)
        XCTAssertEqual(try state.balances()[account], 250)
        XCTAssertEqual(state.recurringReceipts?.count, 1)
        XCTAssertEqual(state.recurringReceipts?.first?.attempts, 2)
        XCTAssertEqual(state.recurringPlans?.first?.active, false)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 0)
    }

    func testRecurringBoundedCatchupAndCategoryReassignment() throws {
        let a = UUID(), b = UUID()
        var state = Stage1Ledger(accounts: [.init(id: a, name: "Cash", liquid: true, openingMinor: 1000), .init(id: b, name: "Savings", liquid: true, openingMinor: 100)], entries: [])
        try state.initializeCategories(); try state.initializeRecurrences()
        let today = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-24"))
        let food = try XCTUnwrap(state.categories?.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let other = try XCTUnwrap(state.categories?.first(where: { $0.name != food.name && $0.kind == food.kind }))
        let plan = Stage1RecurringPlan(id: UUID(), label: "Recurring", minor: 50, kind: .expense, accountID: a, categoryID: food.id, intervalDays: 1, startDay: "2026-12-21", endDay: "2026-12-24", nextDay: "2026-12-21")
        try state.saveRecurringPlan(plan, now: today)
        XCTAssertThrowsError(try state.deleteCategory(food.id, reassignTo: nil))
        try state.deleteCategory(food.id, reassignTo: other.id)
        XCTAssertEqual(state.recurringPlans?.first?.categoryID, other.id)
        let first = try state.runDueRecurrences(now: today, limit: 2)
        XCTAssertEqual(first.posted, 2); XCTAssertTrue(first.moreDue)
        XCTAssertEqual(try state.runDueRecurrences(now: today, limit: 2).posted, 2)
        XCTAssertEqual(try state.balances()[a], 800)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 0)
        let transfer = Stage1RecurringPlan(id: UUID(), label: "Transfer", minor: 200, kind: .transfer, accountID: a, targetID: b, intervalDays: 1, startDay: "2026-12-24", endDay: "2026-12-24", nextDay: "2026-12-24")
        try state.saveRecurringPlan(transfer, now: today)
        XCTAssertEqual(try state.runDueRecurrences(now: today).posted, 1)
        XCTAssertEqual(try state.balances()[a], 600); XCTAssertEqual(try state.balances()[b], 300)
    }

    func testMonthlyBudgetsMigrateAndPersistIndependently() throws {
        let suite = "Stage2D." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        var state = Stage1Ledger(accounts: [.init(id: id, name: "Cash", liquid: true, openingMinor: 12000)], entries: [])
        try state.initializeCategories()
        try state.initializeShortcuts()
        let old = try JSONEncoder().encode(state)
        defaults.set(old, forKey: Stage1Store.stage2C2Key)
        let store = Stage1Store(defaults: defaults)
        state = try store.load()
        let month = Date(), next = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: month))
        try state.initializeBudgets(legacyMinor: 25000, date: month)
        XCTAssertEqual(state.budgetMinor(for: month), 25000)
        XCTAssertEqual(state.budgetMinor(for: next), 0)
        try state.setBudget(4200, month: next)
        try store.save(state)
        var loaded = try store.load()
        XCTAssertEqual(loaded.budgetMinor(for: month), 25000)
        XCTAssertEqual(loaded.budgetMinor(for: next), 4200)
        XCTAssertEqual(try loaded.balances(), [id: 12000])
        XCTAssertThrowsError(try loaded.setBudget(-1, month: month))
        try loaded.setBudget(0, month: month)
        try store.save(loaded)
        XCTAssertEqual(try store.load().budgetMinor(for: month), 0)
        XCTAssertEqual(try store.load().budgetMinor(for: next), 4200)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2C2Key), old)
    }

    func testBudgetProjectionCountsExactExpenseAndExcludesEditedEntry() throws {
        let a = UUID(), b = UUID(), entryID = UUID(), month = Date()
        var state = Stage1Ledger(accounts: [
            .init(id: a, name: "Daily", liquid: true, openingMinor: 10000),
            .init(id: b, name: "Savings", liquid: true, openingMinor: 10000)
        ], entries: [.init(id: entryID, title: "Split", minor: 750, kind: .expense, accountID: a, targetID: nil, category: "Food", date: month, splits: [.init(accountID: a, minor: 500), .init(accountID: b, minor: 250)])])
        try state.initializeBudgets()
        try state.setBudget(1000, month: month)
        let snapshot = state
        XCTAssertEqual(try state.budgetExcess(for: .expense, minor: 250, date: month), 0)
        XCTAssertEqual(try state.budgetExcess(for: .expense, minor: 251, date: month), 1)
        XCTAssertEqual(try state.budgetExcess(for: .expense, minor: 1100, date: month, replacing: entryID), 100)
        XCTAssertEqual(try state.budgetExcess(for: .income, minor: 50000, date: month), 0)
        let next = try XCTUnwrap(Calendar.current.date(byAdding: .month, value: 1, to: month))
        XCTAssertEqual(try state.budgetExcess(for: .expense, minor: 50000, date: next), 0)
        XCTAssertEqual(state, snapshot)
    }

    func testShortcutMigrationPersistedIDsAndModeReconfirmation() throws {
        let suite = "Stage2C2." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let daily = UUID(), savings = UUID(), id = UUID()
        var ledger = Stage1Ledger(accounts: [
            .init(id: daily, name: "Daily", liquid: true, openingMinor: 100, bucket: "Daily Use"),
            .init(id: savings, name: "Savings", liquid: true, openingMinor: 200, bucket: "Savings")
        ], entries: [])
        try ledger.initializeCategories()
        let saved = try JSONEncoder().encode(ledger)
        defaults.set(saved, forKey: Stage1Store.stage2C1Key)
        let store = Stage1Store(defaults: defaults)
        ledger = try store.load()
        try ledger.initializeShortcuts()
        let food = try XCTUnwrap(ledger.categories?.first(where: { $0.name == "Food" }))
        let shortcut = Stage1Shortcut(id: id, label: " Lunch ", minor: 30, kind: .expense, categoryID: food.id, useDefaultAccount: true, detailedDefaultID: daily)
        try ledger.saveShortcut(shortcut)
        let originalBalances = try ledger.balances(), originalAccounts = ledger.accounts
        try ledger.switchMode(lazy: true)
        XCTAssertEqual(ledger.shortcuts?.first?.id, id)
        XCTAssertEqual(ledger.shortcuts?.first?.detailedDefaultID, daily)
        XCTAssertEqual(ledger.shortcuts?.first?.lazyPoolTag, "daily_use")
        try ledger.switchMode(lazy: false)
        XCTAssertEqual(ledger.shortcuts?.first?.requiresDetailedReconfirmation, true)
        XCTAssertEqual(ledger.accounts, originalAccounts)
        XCTAssertEqual(try ledger.balances(), originalBalances)
        let before = ledger
        XCTAssertThrowsError(try ledger.executeShortcut(id, entryID: UUID(), date: Date())) { XCTAssertEqual($0 as? Stage1Error, .shortcutNeedsReconfirmation) }
        XCTAssertEqual(ledger, before)
        var confirmed = try XCTUnwrap(ledger.shortcuts?.first)
        confirmed.detailedDefaultID = savings
        try ledger.saveShortcut(confirmed)
        XCTAssertEqual(ledger.shortcuts?.first?.requiresDetailedReconfirmation, false)
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2C1Key), saved)
    }

    func testShortcutExactExecutionAndCategoryReassignment() throws {
        let daily = UUID(), savings = UUID(), shortcutID = UUID(), entryID = UUID(), date = Date()
        var ledger = Stage1Ledger(accounts: [
            .init(id: daily, name: "Daily", liquid: true, openingMinor: 100, bucket: "Daily Use"),
            .init(id: savings, name: "Savings", liquid: true, openingMinor: 300, bucket: "Savings")
        ], entries: [])
        try ledger.initializeCategories()
        try ledger.initializeShortcuts()
        let food = try XCTUnwrap(ledger.categories?.first(where: { $0.name == "Food" }))
        let bills = try XCTUnwrap(ledger.categories?.first(where: { $0.name == "Bills" }))
        try ledger.saveShortcut(.init(id: shortcutID, label: "Lunch", minor: 150, kind: .expense, categoryID: food.id))
        let before = ledger
        XCTAssertThrowsError(try ledger.executeShortcut(shortcutID, entryID: entryID, date: date, manualAccountID: daily))
        XCTAssertEqual(ledger, before)
        try ledger.switchMode(lazy: true)
        let noFallback = ledger
        XCTAssertThrowsError(try ledger.executeShortcut(shortcutID, entryID: entryID, date: date))
        XCTAssertEqual(ledger, noFallback)
        ledger.allowSavingsFallback = true
        try ledger.executeShortcut(shortcutID, entryID: entryID, date: date)
        XCTAssertEqual(ledger.entries.last?.splits, [.init(accountID: daily, minor: 100), .init(accountID: savings, minor: 50)])
        XCTAssertEqual(ledger.entries.last?.source, "shortcut")
        XCTAssertEqual(ledger.entries.last?.id, entryID)
        let total = try ledger.balances()
        let after = ledger
        XCTAssertThrowsError(try ledger.executeShortcut(shortcutID, entryID: entryID, date: date))
        XCTAssertThrowsError(try ledger.deleteCategory(food.id, reassignTo: nil))
        XCTAssertEqual(ledger, after)
        try ledger.deleteCategory(food.id, reassignTo: bills.id)
        XCTAssertEqual(ledger.shortcuts?.first?.categoryID, bills.id)
        XCTAssertEqual(ledger.entries.last?.categoryID, bills.id)
        XCTAssertEqual(try ledger.balances(), total)
        try ledger.deleteShortcut(shortcutID)
        XCTAssertEqual(ledger.shortcuts, [])
        XCTAssertEqual(ledger.entries.last?.id, entryID)
        XCTAssertEqual(try ledger.balances(), total)
    }

    func testInvalidatedDefaultNeverSilentlyReroutes() throws {
        let account = UUID(), income = UUID()
        var ledger = Stage1Ledger(accounts: [
            .init(id: account, name: "Cash", liquid: true, openingMinor: 200),
            .init(id: income, name: "Savings", liquid: true, openingMinor: 100, bucket: "Savings")
        ], entries: [])
        try ledger.initializeCategories()
        try ledger.initializeShortcuts()
        let food = try XCTUnwrap(ledger.categories?.first(where: { $0.name == "Food" }))
        let shortcutID = UUID()
        try ledger.saveShortcut(.init(id: shortcutID, label: "Coffee", minor: 50, kind: .expense, categoryID: food.id, useDefaultAccount: true, detailedDefaultID: account))
        ledger.accounts[0].type = "Investment"
        ledger.reconcileShortcutAccounts()
        XCTAssertEqual(ledger.shortcuts?.first?.detailedDefaultID, account)
        XCTAssertEqual(ledger.shortcuts?.first?.requiresDetailedReconfirmation, true)
        let before = ledger
        XCTAssertThrowsError(try ledger.executeShortcut(shortcutID, entryID: UUID(), date: Date()))
        XCTAssertEqual(ledger, before)
        var draft = try XCTUnwrap(ledger.shortcuts?.first)
        draft.detailedDefaultID = income
        try ledger.saveShortcut(draft)
        try ledger.executeShortcut(shortcutID, entryID: UUID(), date: Date())
        XCTAssertEqual(try ledger.balances()[account], 200)
        XCTAssertEqual(try ledger.balances()[income], 50)
    }

    func testCategoryMigrationPreservesV4HistoryAndReassignment() throws {
        let suite = "Stage2C1." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let accountID = UUID(), oldID = UUID(), adjustmentID = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var state = Stage1Ledger(accounts: [.init(id: accountID, name: "Cash", liquid: true, openingMinor: 1000)], entries: [
            .init(id: oldID, title: "Lunch", minor: 100, kind: .expense, accountID: accountID, targetID: nil, category: "Food", date: date)
        ])
        try state.adjustBalance(id: adjustmentID, accountID: accountID, targetMinor: 910, note: "Counted", date: date)
        let before = try state.balances(), history = state.entries
        let oldBytes = try JSONEncoder().encode(state)
        defaults.set(oldBytes, forKey: Stage1Store.stage2BKey)
        let store = Stage1Store(defaults: defaults)
        state = try store.load()
        try state.initializeCategories()
        let categories = try XCTUnwrap(state.categories)
        let food = try XCTUnwrap(categories.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let bills = try XCTUnwrap(categories.first(where: { $0.name == "Bills" && $0.kind == .expense }))
        let salary = try XCTUnwrap(categories.first(where: { $0.name == "Salary" && $0.kind == .income }))
        XCTAssertEqual(state.entries[0].categoryID, food.id)
        XCTAssertNil(state.entries[1].categoryID)
        XCTAssertEqual(state.entries.map(\.id), history.map(\.id))
        XCTAssertEqual(state.entries.map(\.minor), history.map(\.minor))
        XCTAssertEqual(state.entries.map(\.category), history.map(\.category))
        XCTAssertEqual(try state.balances(), before)
        try state.saveCategory(.init(id: food.id, name: "Meals", kind: .expense, icon: food.icon))
        XCTAssertEqual(state.categories?.first(where: { $0.id == food.id })?.name, "Meals")
        let unchanged = state
        XCTAssertThrowsError(try state.deleteCategory(food.id, reassignTo: nil))
        XCTAssertThrowsError(try state.deleteCategory(food.id, reassignTo: salary.id))
        XCTAssertThrowsError(try state.saveCategory(.init(id: food.id, name: "Meals", kind: .income, icon: food.icon)))
        XCTAssertThrowsError(try state.saveCategory(.init(id: UUID(), name: "  bills ", kind: .expense, icon: "tag")))
        XCTAssertEqual(state, unchanged)
        try state.deleteCategory(food.id, reassignTo: bills.id)
        XCTAssertEqual(state.entries[0].categoryID, bills.id)
        XCTAssertEqual(state.entries[0].id, oldID)
        XCTAssertEqual(state.entries[0].category, "Food")
        XCTAssertEqual(try state.balances(), before)
        try store.save(state)
        let restored = try store.load()
        XCTAssertEqual(restored, state)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2BKey), oldBytes)
        XCTAssertNotNil(defaults.data(forKey: Stage1Store.key))
    }

    func testCategoryValidatesLazyAndDetailedEntriesWithoutChangingAllocation() throws {
        let daily = UUID(), savings = UUID(), date = Date()
        var state = Stage1Ledger(accounts: [
            .init(id: daily, name: "Daily", liquid: true, openingMinor: 100),
            .init(id: savings, name: "Savings", liquid: true, openingMinor: 300, bucket: "Savings")
        ], entries: [])
        try state.initializeCategories()
        let food = try XCTUnwrap(state.categories?.first(where: { $0.name == "Food" && $0.kind == .expense }))
        let salary = try XCTUnwrap(state.categories?.first(where: { $0.name == "Salary" && $0.kind == .income }))
        state.allowSavingsFallback = true
        try state.addLazy(id: UUID(), minor: 150, kind: .expense, date: date, categoryID: food.id, title: "Lunch")
        XCTAssertEqual(state.entries.last?.splits, [.init(accountID: daily, minor: 100), .init(accountID: savings, minor: 50)])
        XCTAssertEqual(state.entries.last?.categoryID, food.id)
        XCTAssertEqual(state.entries.last?.title, "Lunch")
        let before = state
        XCTAssertThrowsError(try state.addLazy(id: UUID(), minor: 5, kind: .expense, date: date, categoryID: salary.id))
        XCTAssertEqual(state, before)
        let id = UUID()
        var entry = Stage1Entry(id: id, title: "Pay", minor: 50, kind: .income, accountID: savings, targetID: nil, category: "Salary", date: date)
        entry.categoryID = salary.id
        try state.upsert(entry)
        XCTAssertEqual(try state.balances()[savings], 300)
        XCTAssertEqual(state.entries.last?.id, id)
        try state.validateCategories()
    }

    func testCorruptV4CannotBeReplacedByCategoryMigration() throws {
        let suite = "Stage2C1Corrupt." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let invalid = Data("invalid-v4".utf8)
        defaults.set(invalid, forKey: Stage1Store.stage2BKey)
        let store = Stage1Store(defaults: defaults)
        var candidate = Stage1Ledger(accounts: [], entries: [])
        try candidate.initializeCategories()
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(candidate))
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2BKey), invalid)
        XCTAssertNil(defaults.data(forKey: Stage1Store.key))
    }

    func testInvestmentUpdatesAreSignedAtomicAndPersisted() throws {
        let suite = "Stage2B3Investment." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let investment = UUID(), cash = UUID(), historic = UUID(), gain = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var ledger = Stage1Ledger(accounts: [
            .init(id: investment, name: "Fund", liquid: false, openingMinor: 1000, type: "Investment"),
            .init(id: cash, name: "Cash", liquid: true, openingMinor: 500)
        ], entries: [.init(id: historic, title: "Old income", minor: 100, kind: .income, accountID: cash, targetID: nil, category: nil, date: date)])
        try ledger.updateInvestment(id: gain, accountID: investment, targetMinor: 1251, note: "", date: date)
        XCTAssertEqual(ledger.entries.last?.minor, 251)
        XCTAssertEqual(ledger.entries.last?.kind, .investment)
        XCTAssertEqual(try ledger.balances()[cash], 600)
        try ledger.adjustBalance(id: UUID(), accountID: investment, targetMinor: 1300, note: "correction", date: date)
        try ledger.updateInvestment(id: UUID(), accountID: investment, targetMinor: 999, note: "loss", date: date)
        XCTAssertEqual(ledger.entries.last?.minor, -301)
        XCTAssertEqual(try ledger.balances()[investment], 999)
        let performance = ledger.entries.filter { $0.kind == .investment }.reduce(Int64(0)) { $0 + $1.minor }
        XCTAssertEqual(performance, -50)
        let before = ledger
        try ledger.updateInvestment(id: UUID(), accountID: investment, targetMinor: 999, note: "", date: date)
        XCTAssertEqual(ledger, before)
        XCTAssertThrowsError(try ledger.updateInvestment(id: gain, accountID: investment, targetMinor: 1, note: "", date: date))
        XCTAssertThrowsError(try ledger.updateInvestment(id: UUID(), accountID: investment, targetMinor: -1, note: "", date: date))
        XCTAssertThrowsError(try ledger.updateInvestment(id: UUID(), accountID: cash, targetMinor: 1, note: "", date: date))
        XCTAssertThrowsError(try ledger.updateInvestment(id: UUID(), accountID: UUID(), targetMinor: 1, note: "", date: date))
        XCTAssertEqual(ledger, before)
        XCTAssertEqual(ledger.accounts[0].openingMinor, 1000)
        XCTAssertEqual(ledger.entries.first?.id, historic)
        let store = Stage1Store(defaults: defaults)
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
        XCTAssertEqual(try store.load().balances()[investment], 999)
    }

    func testInvestmentUpdateOverflowDoesNotMutate() throws {
        let account = UUID(), date = Date()
        var ledger = Stage1Ledger(accounts: [.init(id: account, name: "Fund", liquid: false, openingMinor: 0, type: "Investment")], entries: [
            .init(id: UUID(), title: "old correction", minor: Int64.min, kind: .adjustment, accountID: account, targetID: nil, category: nil, date: date)
        ])
        let before = ledger
        XCTAssertThrowsError(try ledger.updateInvestment(id: UUID(), accountID: account, targetMinor: 1, note: "", date: date))
        XCTAssertEqual(ledger, before)
    }

    func testSignedCorrectionsPreserveHistoryAndPersist() throws {
        let suite = "Stage2B3." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = UUID(), old = UUID(), correction = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var ledger = Stage1Ledger(accounts: [.init(id: account, name: "Cash", liquid: true, openingMinor: 1000)], entries: [
            .init(id: old, title: "Expense", minor: 100, kind: .expense, accountID: account, targetID: nil, category: "Food", date: date)
        ])
        try ledger.adjustBalance(id: correction, accountID: account, targetMinor: 901, note: "counted", date: date)
        XCTAssertEqual(try ledger.balances()[account], 901)
        XCTAssertEqual(ledger.entries.last?.minor, 1)
        XCTAssertEqual(ledger.entries.last?.date, date)
        try ledger.adjustBalance(id: UUID(), accountID: account, targetMinor: 500, note: "", date: date)
        XCTAssertEqual(ledger.entries.last?.minor, -401)
        let before = ledger
        try ledger.adjustBalance(id: UUID(), accountID: account, targetMinor: 500, note: "", date: date)
        XCTAssertEqual(ledger, before)
        XCTAssertThrowsError(try ledger.adjustBalance(id: correction, accountID: account, targetMinor: 1, note: "", date: date))
        XCTAssertThrowsError(try ledger.adjustBalance(id: UUID(), accountID: account, targetMinor: -1, note: "", date: date))
        XCTAssertThrowsError(try ledger.adjustBalance(id: UUID(), accountID: UUID(), targetMinor: 1, note: "", date: date))
        XCTAssertEqual(ledger, before)
        let store = Stage1Store(defaults: defaults)
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
        XCTAssertEqual(ledger.accounts[0].openingMinor, 1000)
        XCTAssertEqual(ledger.entries[0].id, old)
    }

    func testStandalonePoolsIncludingInvestmentSurviveModeRoundTrip() throws {
        let suite = "Stage2B2Pools." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let daily = UUID(), savings = UUID(), investment = UUID()
        let history = [Stage1Entry(id: UUID(), title: "Investment history", minor: 100, kind: .income, accountID: investment, targetID: nil, category: nil, date: Date())]
        var ledger = Stage1Ledger(accounts: [
            .init(id: daily, name: "Daily pool", liquid: true, openingMinor: 500),
            .init(id: savings, name: "Savings pool", liquid: true, openingMinor: 200, bucket: "Savings"),
            .init(id: investment, name: "Investment pool", liquid: false, openingMinor: 900, type: "Investment", bucket: "Investment")
        ], entries: history, lazyMode: true)
        let accounts = ledger.accounts, balances = try ledger.balances()
        let store = Stage1Store(defaults: defaults)
        for mode in [false, true] {
            try ledger.switchMode(lazy: mode)
            try store.save(ledger)
            ledger = try store.load()
            XCTAssertEqual(ledger.lazyMode, mode)
            XCTAssertEqual(ledger.accounts, accounts)
            XCTAssertEqual(ledger.entries, history)
            XCTAssertEqual(try ledger.balances(), balances)
            XCTAssertEqual(try ledger.balances()[investment], 1000)
        }
    }

    func testModeTransitionPreservesHistoryAndPersists() throws {
        let suite = "Stage2B2." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let daily = UUID(), savings = UUID(), transaction = UUID()
        var ledger = Stage1Ledger(accounts: [
            .init(id: daily, name: "Daily", liquid: true, openingMinor: 500),
            .init(id: savings, name: "Savings", liquid: true, openingMinor: 200, bucket: "Savings")], entries: [])
        try ledger.addLazy(id: transaction, minor: 101, kind: .expense, date: Date())
        ledger.allowSavingsFallback = true
        let history = ledger.entries, accounts = ledger.accounts, balances = try ledger.balances()
        let oldBytes = try JSONEncoder().encode(ledger)
        defaults.set(oldBytes, forKey: Stage1Store.stage2Key)
        let store = Stage1Store(defaults: defaults)
        ledger = try store.load()
        try ledger.switchMode(lazy: false)
        try store.save(ledger)
        var restored = try store.load()
        XCTAssertEqual(restored.lazyMode, false)
        XCTAssertEqual(restored.entries, history)
        XCTAssertEqual(restored.accounts, accounts)
        XCTAssertEqual(try restored.balances(), balances)
        XCTAssertEqual(restored.allowSavingsFallback, true)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2Key), oldBytes)
        try restored.switchMode(lazy: true)
        try restored.addLazy(id: UUID(), minor: 1, kind: .income, date: Date())
        try store.save(restored)
        XCTAssertEqual(try store.load(), restored)
        XCTAssertEqual(try restored.balances()[savings], 201)
    }

    func testModeTransitionRejectsInvalidHistoryAtomically() throws {
        var ledger = Stage1Ledger(accounts: [], entries: [Stage1Entry(id: UUID(), title: "Old", minor: 1, kind: .expense, accountID: UUID(), targetID: nil, category: nil, date: Date())])
        let before = ledger
        XCTAssertThrowsError(try ledger.switchMode(lazy: true))
        XCTAssertEqual(ledger, before)
    }

    func testStage2BConfigurationOrderingAndV3Preservation() throws {
        let suite = "Stage2B." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = UUID(), b = UUID(), savings = UUID()
        var state = Stage1Ledger(accounts: [
            .init(id: a, name: "Old A", liquid: true, openingMinor: 100),
            .init(id: b, name: "Old B", liquid: true, openingMinor: 100),
            .init(id: savings, name: "Savings", liquid: true, openingMinor: 500, bucket: "Savings")], entries: [])
        let bytes = try JSONEncoder().encode(state)
        defaults.set(bytes, forKey: Stage1Store.stage2Key)
        let store = Stage1Store(defaults: defaults)
        state = try store.load()
        XCTAssertEqual(state.orderedAccounts(bucket: "daily_use").map(\.id), [a, b])
        let before = state
        XCTAssertThrowsError(try state.addLazy(id: UUID(), minor: 201, kind: .expense, date: Date()))
        XCTAssertEqual(state, before)
        try state.selectPrimary(b)
        XCTAssertEqual(state.orderedAccounts(bucket: "Daily Use").map(\.id), [b, a])
        state.allowSavingsFallback = true
        try store.save(state)
        state = try store.load()
        XCTAssertEqual(state.allowSavingsFallback, true)
        try state.addLazy(id: UUID(), minor: 201, kind: .expense, date: Date())
        XCTAssertEqual(state.entries.last?.splits?.map(\.accountID), [b, a, savings])
        try store.save(state)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage2Key), bytes)
        XCTAssertEqual(try store.load(), state)
        try state.selectPrimary(a)
        XCTAssertEqual(state.accounts.filter { $0.isPrimary == true }.map(\.id), [a])
        try store.save(state)
        XCTAssertEqual(try store.load(), state)
    }

    func testStage2BNewAccountTimestampOrderAndCorruptWrite() throws {
        let suite = "Stage2B." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var first = Stage1Account(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "First", liquid: true, openingMinor: 1)
        var second = Stage1Account(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "Second", liquid: true, openingMinor: 1)
        first.createdAt = Date(timeIntervalSince1970: 10)
        second.createdAt = first.createdAt
        let old = Stage1Account(id: UUID(), name: "Legacy", liquid: true, openingMinor: 1)
        let state = Stage1Ledger(accounts: [second, old, first], entries: [])
        XCTAssertEqual(state.orderedAccounts(bucket: "daily_use").map(\.id), [old.id, first.id, second.id])
        let invalid = Data("invalid".utf8)
        defaults.set(invalid, forKey: Stage1Store.key)
        let store = Stage1Store(defaults: defaults)
        XCTAssertThrowsError(try store.load())
        XCTAssertThrowsError(try store.save(state))
        XCTAssertEqual(defaults.data(forKey: Stage1Store.key), invalid)
        XCTAssertNil(defaults.data(forKey: Stage1Store.stage2Key))
    }

    func testLazyAllocationAndAtomicFailure() throws {
        let a = UUID(), b = UUID(), s = UUID(), inv = UUID()
        var primary = Stage1Account(id: b, name: "Primary", liquid: true, openingMinor: 200, bucket: "Daily Use")
        primary.isPrimary = true
        var ledger = Stage1Ledger(accounts: [
            .init(id: a, name: "Daily", liquid: true, openingMinor: 300), primary,
            .init(id: s, name: "Savings", liquid: true, openingMinor: 400, bucket: "Savings"),
            .init(id: inv, name: "Investment", liquid: false, openingMinor: 900, type: "Investment", bucket: "Daily Use")], entries: [])
        try ledger.addLazy(id: UUID(), minor: 350, kind: .expense, date: Date())
        XCTAssertEqual(ledger.entries[0].splits, [.init(accountID: b, minor: 200), .init(accountID: a, minor: 150)])
        XCTAssertEqual(ledger.entries[0].category, "daily_use")
        let before = ledger
        XCTAssertThrowsError(try ledger.addLazy(id: UUID(), minor: 151, kind: .expense, date: Date()))
        XCTAssertEqual(ledger, before)
        try ledger.addLazy(id: UUID(), minor: 151, kind: .expense, date: Date(), allowSavingsFallback: true)
        XCTAssertEqual(try ledger.balances()[s], 399)
        try ledger.addLazy(id: UUID(), minor: 101, kind: .income, date: Date())
        XCTAssertEqual(try ledger.balances()[s], 500)
        XCTAssertEqual(ledger.entries.last?.category, "savings")
        XCTAssertEqual(try ledger.balances()[inv], 900)
    }

    func testStage1StateMigrationPreservesBytesAndIDs() throws {
        let suite = "Stage2Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let original = Stage1Ledger(accounts: [.init(id: id, name: "Savings", liquid: true, openingMinor: 500, bucket: "Savings")], entries: [])
        let data = try JSONEncoder().encode(original)
        defaults.set(data, forKey: Stage1Store.stage1Key)
        let store = Stage1Store(defaults: defaults)
        var migrated = try store.load()
        XCTAssertEqual(migrated, original)
        try migrated.addLazy(id: UUID(), minor: 1, kind: .income, date: Date())
        try store.save(migrated)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.stage1Key), data)
        XCTAssertEqual(try store.load(), migrated)
        XCTAssertEqual(try store.load().balances()[id], 501)
    }

    func testLazySplitLimitAndMissingIncomePool() throws {
        let accounts = (0..<11).map { _ in Stage1Account(id: UUID(), name: "Daily", liquid: true, openingMinor: 1) }
        var ledger = Stage1Ledger(accounts: accounts, entries: [])
        let before = ledger
        XCTAssertThrowsError(try ledger.addLazy(id: UUID(), minor: 11, kind: .expense, date: Date()))
        XCTAssertEqual(ledger, before)
        XCTAssertThrowsError(try ledger.addLazy(id: UUID(), minor: 1, kind: .income, date: Date()))
        XCTAssertEqual(ledger, before)
        try ledger.addLazy(id: UUID(), minor: 10, kind: .expense, date: Date())
        XCTAssertEqual(ledger.entries.first?.splits?.count, 10)
    }
    func testAtomicTransferAndEdit() throws {
        let a = UUID(), b = UUID(), id = UUID()
        var ledger = Stage1Ledger(accounts: [.init(id: a, name: "A", liquid: true, openingMinor: 1001), .init(id: b, name: "B", liquid: true, openingMinor: 0)], entries: [])
        var entry = Stage1Entry(id: id, title: "Transfer", minor: 1000, kind: .transfer, accountID: a, targetID: b, category: nil, date: Date())
        try ledger.upsert(entry)
        XCTAssertEqual(try ledger.balances()[a], 1)
        XCTAssertEqual(try ledger.balances()[b], 1000)
        let before = ledger
        entry.minor = 1002
        XCTAssertThrowsError(try ledger.upsert(entry))
        XCTAssertEqual(ledger, before)
        entry.minor = 999
        try ledger.upsert(entry)
        XCTAssertEqual(try ledger.balances()[a], 2)
        XCTAssertEqual(ledger.entries.count, 1)
        ledger.accounts[0].name = "Renamed"
        XCTAssertEqual(try ledger.balances()[a], 2)
    }

    func testExactParsingAndEligibility() {
        XCTAssertNil(Stage1Ledger.parseMinor(""))
        XCTAssertNil(Stage1Ledger.parseMinor("."))
        XCTAssertEqual(Stage1Ledger.parseMinor("10.01"), 1001)
        XCTAssertEqual(Stage1Ledger.parseMinor("0.1"), 10)
        XCTAssertNil(Stage1Ledger.parseMinor("1.001"))
        XCTAssertNil(Stage1Ledger.parseMinor("99999999999999999999999"))
        let account = Stage1Account(id: UUID(), name: "New account", liquid: true, openingMinor: 0)
        let investment = Stage1Account(id: UUID(), name: "Investment", liquid: false, openingMinor: 0)
        XCTAssertEqual(Stage1Ledger(accounts: [account, investment], entries: []).eligibleAccounts, [account])
    }

    func testMigrationAndCorruptDataPreserved() throws {
        let suite = "Stage1Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Stage1Store(defaults: defaults)
        let bad = Data("broken".utf8)
        defaults.set(bad, forKey: Stage1Store.legacyKey)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(defaults.data(forKey: Stage1Store.legacyKey), bad)
        XCTAssertNil(defaults.data(forKey: Stage1Store.key))
        let legacy = """
        [{"id":"00000000-0000-0000-0000-000000000001","title":"Coffee","minorUnits":101,"kind":"Expense","account":"Cash","date":0}]
        """
        defaults.set(Data(legacy.utf8), forKey: Stage1Store.legacyKey)
        let state = try store.load()
        XCTAssertEqual(state.entries.first?.minor, 101)
        XCTAssertEqual(try store.load(), state)
        XCTAssertNotNil(defaults.data(forKey: Stage1Store.legacyKey))
    }
    func testInvestmentTransfersAndExistingNegativeBalance() throws {
        let a = UUID(), b = UUID()
        var ledger = Stage1Ledger(accounts: [.init(id: a, name: "Investment", liquid: false, openingMinor: 1000), .init(id: b, name: "Cash", liquid: true, openingMinor: 0)], entries: [])
        let transfer = Stage1Entry(id: UUID(), title: "Transfer", minor: 100, kind: .transfer, accountID: a, targetID: b, category: nil, date: Date())
        try ledger.upsert(transfer)
        XCTAssertEqual(try ledger.balances()[a], 900)
        var edit = transfer
        edit.minor = 1001
        XCTAssertThrowsError(try ledger.upsert(edit))
        XCTAssertEqual(ledger.entries.first?.minor, 100)
        ledger.entries.append(Stage1Entry(id: UUID(), title: "Legacy", minor: 200, kind: .expense, accountID: b, targetID: nil, category: nil, date: Date()))
        XCTAssertEqual(try ledger.balances()[b], -100)
        try ledger.upsert(Stage1Entry(id: UUID(), title: "Income", minor: 1, kind: .income, accountID: a, targetID: nil, category: nil, date: Date()))
        XCTAssertEqual(try ledger.balances()[b], -100)
    }

}

@MainActor
private final class MockFlutterCloudBackupSource: FlutterCloudBackupSource {
    var currentUID: String?
    var document: FlutterCloudBackupDocument?
    var sessionChangesDuringRead = false

    init(uid: String) { currentUID = uid }
    func signIn(email: String, password: String) async throws -> String {
        throw FlutterCloudBackupError.unavailable
    }
    func signOut() throws { currentUID = nil }
    func latestBackup() async throws -> FlutterCloudBackupDocument? {
        if sessionChangesDuringRead { currentUID = nil }
        return document
    }
}
