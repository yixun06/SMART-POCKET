import XCTest
import Foundation

final class NativeBackupDocumentTests: XCTestCase {
    func testNativeAndFlutterFilesRoundTripThroughActualURLReader() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "FileRoundtrip." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = UUID()
        var original = Stage1Ledger(accounts: [.init(id: account, name: "Cash", liquid: true, openingMinor: 12500)], entries: [])
        try original.initializeCategories(); try original.initializeShortcuts()
        try original.initializeBudgets(); try original.initializeRecurrences()
        let store = Stage1Store(defaults: defaults)
        try store.save(original)
        let native = Stage1NativeBackup(ledger: original)
        let url = directory.appendingPathComponent("native.json")
        try SecondaryNativeBackupDocument(data: native.encoded()).makeFileWrapper().write(to: url, options: .atomic, originalContentsURL: nil)
        let decoded = try SecondaryNativeBackupDocument.readBackup(at: url, flutter: false)
        XCTAssertEqual(decoded, native)
        XCTAssertEqual(try decoded.preview().totalMinor, 12500)
        XCTAssertEqual(try store.restoreNativeBackup(decoded, replacing: original), original)
        XCTAssertEqual(try store.load(), original)
        let json = """
        {"schema_version":2,"exported_at":"2026-12-24T12:00:00Z","uid":"synthetic-test","user":{"settings":{"app_mode":"lazy","lazy_allow_savings_fallback":true}},"collections":{"accounts":[{"id":"cash","data":{"name":"Cash","type":"cash","tag":"DAILY_USE","is_liquid":true,"balance":19.5}},{"id":"saving","data":{"name":"Savings","type":"bank","tag":"SAVINGS","is_liquid":true,"balance":37.5}}],"transactions":[{"id":"expense-1","data":{"type":"expense","amount":5.5,"account_id":"cash","category_id":"food","datetime":{"__ts":1798070400000},"splits":{"cash":3,"saving":2.5},"note":"Fixture Groceries"}},{"id":"transfer-1","data":{"type":"transfer","amount":5,"account_id":"cash","to_account_id":"saving","datetime":{"__ts":1798070400000}}},{"id":"income-1","data":{"type":"income","amount":5,"account_id":"saving","category_id":"salary","datetime":{"__ts":1798070400000}}},{"id":"adjustment-1","data":{"type":"adjustment","amount":-2.5,"account_id":"cash","splits":{"cash":-2.5},"datetime":{"__ts":1798070400000}}}],"categories":[{"id":"food","data":{"name":"Food","type":"expense"}},{"id":"salary","data":{"name":"Salary","type":"income"}}],"budgets":[{"id":"2026-12","data":{"month":"2026-12","amount":200}}],"shortcuts":[{"id":"coffee","data":{"type":"expense","label":"Coffee","amount":3.5,"category_id":"food","use_default_account":false}}],"asset_profiles":[],"investment_pnl_logs":[],"recurring":[],"recurring_plans":[],"recurring_executions":[],"system_notifications":[]}}
        """
        let flutterURL = directory.appendingPathComponent("flutter.json")
        try SecondaryNativeBackupDocument(data: Data(json.utf8)).makeFileWrapper().write(to: flutterURL, options: .atomic, originalContentsURL: nil)
        let migrated = try SecondaryNativeBackupDocument.readBackup(at: flutterURL, flutter: true)
        XCTAssertEqual(try migrated.preview().totalMinor, 5700)
        XCTAssertEqual(try migrated.preview().accountCount, 2)
        XCTAssertEqual(try store.restoreNativeBackup(migrated, replacing: original), migrated.ledger)
        XCTAssertEqual(try store.load(), migrated.ledger)
        let corrupt = directory.appendingPathComponent("corrupt.json")
        try Data("invalid".utf8).write(to: corrupt)
        XCTAssertThrowsError(try SecondaryNativeBackupDocument.readBackup(at: corrupt, flutter: false))
        XCTAssertEqual(try store.load(), migrated.ledger)
    }
}
