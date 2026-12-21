import XCTest

final class Stage1LedgerTests: XCTestCase {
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
