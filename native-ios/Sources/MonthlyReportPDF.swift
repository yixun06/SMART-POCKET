import Foundation
import UIKit

@MainActor
enum SecondaryMonthlyPDF {
    static func render(_ report: Stage1MonthlyReport) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let margin: CGFloat = 42
        let width = bounds.width - 2 * margin
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            var y: CGFloat = 0
            var page = 0
            let accent = UIColor(red: 0.22, green: 0.32, blue: 0.54, alpha: 1)
            func newPage() {
                context.beginPage()
                page += 1
                y = margin
                let label = "Smart Pocket  •  " + report.monthKey + "  •  " + String(page)
                label.draw(at: CGPoint(x: margin, y: bounds.height - 31), withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray])
            }
            func line(_ value: String, size: CGFloat = 11, bold: Bool = false, color: UIColor = .black) {
                let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byWordWrapping
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
                let text = value as NSString
                let height = ceil(text.boundingRect(with: CGSize(width: width, height: 600),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil).height) + 7
                if y + height > bounds.height - 53 { newPage() }
                text.draw(in: CGRect(x: margin, y: y, width: width, height: height), withAttributes: attrs)
                y += height
            }
            func heading(_ value: String) {
                if y + 70 > bounds.height - 53 { newPage() }
                y += 12
                line(value, size: 14, bold: true, color: accent)
            }
            func amount(_ value: Int64) -> String {
                let sign = value < 0 ? "−" : ""
                let magnitude = value.magnitude
                let cents = String(magnitude % 100)
                return sign + "RM " + String(magnitude / 100) + "." + (cents.count < 2 ? "0" + cents : cents)
            }
            func percent(_ value: Double?) -> String {
                guard let value, value.isFinite else { return "N/A" }
                return String(format: "%.1f%%", value)
            }
            newPage()
            line("Smart Pocket Monthly Report", size: 22, bold: true, color: accent)
            line("Month: " + report.monthKey)
            line("Generated: " + Date.now.formatted(date: .abbreviated, time: .shortened), color: .darkGray)
            heading("1. Monthly summary")
            line("Income: " + amount(report.income))
            line("Expense: " + amount(report.expense))
            line("Net cash flow: " + amount(report.net), bold: true)
            line("Budget: " + (report.budget > 0 ? amount(report.budget) : "Not set"))
            line("Budget used: " + percent(report.budgetUsed))
            line("Investment P/L: " + amount(report.investmentChange))
            line("Current total assets: " + amount(report.totalAssets), bold: true)
            heading("2. Analysis")
            line("Savings rate: " + percent(report.savingsRate))
            line("Expense / income ratio: " + percent(report.expenseIncomeRatio))
            line("Insight: " + report.insight)
            heading("3. Current accounts")
            if report.accounts.isEmpty { line("No account data.") }
            for account in report.accounts {
                line(String(account.name.prefix(120)) + "  |  " + account.type + "  |  " + amount(account.balance))
            }
            heading("4. Largest transactions (max 20)")
            if report.topTransactions.isEmpty { line("No transactions for this month.") }
            for entry in report.topTransactions {
                let label = entry.date.formatted(date: .abbreviated, time: .omitted) + "  |  " + entry.kind.rawValue + "  |  " + amount(entry.minor)
                line(label, bold: true)
                line(String((entry.category ?? entry.title).prefix(100)) + "  •  " + String(entry.title.prefix(140)), size: 10)
            }
        }
    }
}

