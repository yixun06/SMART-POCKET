import XCTest
import PDFKit

final class MonthlyReportPDFTests: XCTestCase {
    @MainActor
    func testRenderedPDFContainsExactTotalsAndLastTransactionAcrossPages() throws {
        let date = try XCTUnwrap(Stage1Ledger.recurringDate("2026-12-15"))
        let account = UUID()
        let entries = (1...20).map { number in
            Stage1Entry(id: UUID(), title: String(format: "Fixture transaction %02d", number) + " " + String(repeating: "Long description ", count: 6),
                        minor: Int64(number * 100), kind: .expense, accountID: account, targetID: nil,
                        category: "Food", date: date)
        }
        let report = Stage1MonthlyReport(monthKey: "2026-12", income: 100000, expense: 21000, net: 79000,
            budget: 30000, totalAssets: 154000, investmentChange: -1250,
            accounts: [.init(name: "Fixture Savings", type: "Bank", balance: 154000)],
            topTransactions: entries)
        let bytes = SecondaryMonthlyPDF.render(report)
        XCTAssertTrue(bytes.starts(with: Data("%PDF-".utf8)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-report-" + UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try bytes.write(to: file, options: .atomic)
        let document = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertGreaterThan(document.pageCount, 1)
        let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        for expected in ["Smart Pocket Monthly Report", "2026-12", "Income: RM 1000.00",
                         "Expense: RM 210.00", "Net cash flow: RM 790.00",
                         "Investment P/L: −RM 12.50", "Fixture Savings", "Fixture transaction 20"] {
            XCTAssertTrue(text.contains(expected), "Missing PDF text: " + expected)
        }
    }
}
