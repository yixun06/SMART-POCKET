import XCTest

final class Stage1LedgerTests: XCTestCase {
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
