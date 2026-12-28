import Foundation
import CoreFoundation

// Stage 1 domain core. Balances are opening balances plus ledger effects, never both
// a mutable current balance and the same transaction effects.
struct Stage1Account: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var liquid: Bool
    var openingMinor: Int64
    var provider: String = ""
    var type: String = "Bank"
    var bucket: String = "Daily Use"
    var isPrimary: Bool? = nil
    var createdAt: Date? = nil
    var providerLogoPNG: Data? = nil

    init(id: UUID, name: String, liquid: Bool, openingMinor: Int64, provider: String = "", type: String = "Bank", bucket: String = "Daily Use") {
        self.id = id; self.name = name; self.liquid = liquid; self.openingMinor = openingMinor
        self.provider = provider; self.type = type; self.bucket = bucket
    }
    enum CodingKeys: String, CodingKey { case id, name, liquid, openingMinor, provider, type, bucket, isPrimary, createdAt, providerLogoPNG }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        liquid = try c.decode(Bool.self, forKey: .liquid)
        openingMinor = try c.decode(Int64.self, forKey: .openingMinor)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? (liquid ? "Bank" : "Investment")
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket) ?? "Daily Use"
        isPrimary = try c.decodeIfPresent(Bool.self, forKey: .isPrimary)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt)
        providerLogoPNG = try c.decodeIfPresent(Data.self, forKey: .providerLogoPNG)
    }
}

enum Stage1Kind: String, Codable { case expense = "Expense", income = "Income", transfer = "Transfer", adjustment = "Adjustment", investment = "Investment P/L" }

struct Stage1Split: Codable, Equatable {
    var accountID: UUID
    var minor: Int64
}

struct Stage1Entry: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var minor: Int64
    var kind: Stage1Kind
    var accountID: UUID
    var targetID: UUID?
    var category: String?
    var date: Date
    var splits: [Stage1Split]? = nil
    var categoryID: UUID? = nil
    var source: String? = nil
}

struct Stage1Category: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var kind: Stage1Kind
    var icon: String
    var customIconPNG: Data? = nil
}

// Small metadata-only thumbnails. The image parser strips metadata on
// import; the persistent ledger additionally checks PNG bounds and payload size.
enum Stage1CustomIcon {
    static let maximumBytes = 64 * 1024
    static let maximumDimension = 256
    static let maximumTotalBytes = 1024 * 1024
    static func valid(_ data: Data?) -> Bool {
        guard let data else { return true }
        guard data.count >= 45, data.count <= maximumBytes else { return false }
        let bytes = Array(data)
        guard Array(bytes.prefix(8)) == [137,80,78,71,13,10,26,10],
              Array(bytes[8..<16]) == [0,0,0,13,73,72,68,82],
              Array(bytes.suffix(12)) == [0,0,0,0,73,69,78,68,174,66,96,130] else { return false }
        func number(_ offset: Int) -> Int {
            bytes[offset..<offset+4].reduce(0) { ($0 << 8) | Int($1) }
        }
        return (1...maximumDimension).contains(number(16)) && (1...maximumDimension).contains(number(20))
    }
}

struct Stage1IconAsset: Equatable {
    enum Kind: String { case account, category }
    let kind: Kind
    let entityID: UUID
    let stableKey: String
    let png: Data?
}

extension Stage1Ledger {
    func iconAssets() throws -> [Stage1IconAsset] {
        try validatePreferences()
        func stable(_ kind: Stage1IconAsset.Kind, id: UUID) throws -> String {
            let collection = kind == .account ? "accounts" : "categories"
            let aliases = (flutterMigrationArchive?.sourceIDs[collection] ?? [:]).filter { $0.value == id }.map(\.key)
            guard aliases.count <= 1 else { throw Stage1Error.corruptData }
            // The adapter hashes this opaque key before using it as a document ID.
            if let rawID = aliases.first { return "v1|" + kind.rawValue + "|flutter|" + rawID }
            return "v1|" + kind.rawValue + "|native|" + id.uuidString.lowercased()
        }
        let accountAssets = try accounts.map { a in
            Stage1IconAsset(kind: .account, entityID: a.id, stableKey: try stable(.account, id: a.id), png: a.providerLogoPNG)
        }
        let categoryAssets = try (categories ?? []).map { c in
            Stage1IconAsset(kind: .category, entityID: c.id, stableKey: try stable(.category, id: c.id), png: c.customIconPNG)
        }
        let all = accountAssets + categoryAssets
        guard Set(all.map(\.stableKey)).count == all.count else { throw Stage1Error.corruptData }
        return all
    }

    /// Apply only image bytes to existing entities without a local custom icon.
    /// Unknown keys are not allowed, and all changes commit atomically.
    mutating func restoreMissingIcons(_ downloaded: [String: Data]) throws -> Int {
        let targets = try iconAssets()
        guard downloaded.keys.allSatisfy({ key in targets.contains(where: { $0.stableKey == key }) }) else { throw Stage1Error.corruptData }
        var next = self
        var count = 0
        for item in targets where item.png == nil {
            guard let data = downloaded[item.stableKey] else { continue }
            guard Stage1CustomIcon.valid(data) else { throw Stage1Error.corruptData }
            if item.kind == .account, let i = next.accounts.firstIndex(where: { $0.id == item.entityID }) {
                next.accounts[i].providerLogoPNG = data
                count += 1
            } else if item.kind == .category, let i = next.categories?.firstIndex(where: { $0.id == item.entityID }) {
                next.categories?[i].customIconPNG = data
                count += 1
            } else { throw Stage1Error.corruptData }
        }
        try next.validatePreferences()
        guard try next.balances() == balances(), next.entries == entries else { throw Stage1Error.corruptData }
        self = next
        return count
    }
}

struct Stage1Shortcut: Codable, Equatable, Identifiable {
    var id: UUID
    var label: String
    var minor: Int64
    var kind: Stage1Kind
    var categoryID: UUID
    var useDefaultAccount: Bool = false
    var detailedDefaultID: UUID? = nil
    var lazyPoolTag: String? = nil
    var requiresDetailedReconfirmation: Bool = false
}

// Civil day keys, rather than elapsed seconds, keep recurring dates independent
// of daylight-saving transitions and preserve the scheduled calendar day.
struct Stage1RecurringPlan: Codable, Equatable, Identifiable {
    var id: UUID
    var label: String
    var minor: Int64
    var kind: Stage1Kind
    var accountID: UUID
    var targetID: UUID? = nil
    var categoryID: UUID? = nil
    var note: String? = nil
    var intervalDays: Int
    var startDay: String
    var endDay: String
    var nextDay: String
    var active: Bool = true
    var version: Int = 1
}

struct Stage1RecurringReceipt: Codable, Equatable {
    var planID: UUID
    var day: String
    var version: Int
    var entryID: UUID?
    var failure: String?
    var attempts: Int
    var succeeded: Bool { entryID != nil && failure == nil }
}

struct Stage1RecurringSummary: Equatable {
    var posted = 0
    var failed = 0
    var moreDue = false
}

enum Stage1Error: Error, Equatable {
    case corruptData, invalidAmount, missingAccount, ineligibleAccount, sameAccount, insufficientFunds, overflow
    case invalidCategory, duplicateCategory, categoryInUse
    case invalidShortcut, shortcutNeedsReconfirmation
    case invalidRecurringPlan
}

// Local presentation preferences are part of the same durable snapshot as
// the ledger. Percentages use hundredths of one percent, never money units.
struct Stage1AllocationGoal: Codable, Equatable {
    var enabled: Bool
    var targetHundredths: [Int]
    var toleranceHundredths: Int
    static let standard = Self(enabled: true, targetHundredths: [4000, 3000, 3000], toleranceHundredths: 100)
    var percentages: [Double] { targetHundredths.map { Double($0) / 100 } }
    var tolerance: Double { Double(toleranceHundredths) / 100 }

    static func hundredths(_ value: Double) throws -> Int {
        guard value.isFinite, (0...100).contains(value) else { throw Stage1Error.corruptData }
        let scaled = value * 100
        guard abs(scaled - scaled.rounded()) < 0.000001 else { throw Stage1Error.corruptData }
        return Int(scaled.rounded())
    }

    func validate() throws {
        guard targetHundredths.count == 3,
              targetHundredths.allSatisfy({ (0...10000).contains($0) }),
              targetHundredths.reduce(0, +) == 10000,
              (0...10000).contains(toleranceHundredths) else { throw Stage1Error.corruptData }
    }

    static func make(enabled: Bool, percentages: [Double], tolerance: Double) throws -> Self {
        let result = Self(enabled: enabled, targetHundredths: try percentages.map(hundredths), toleranceHundredths: try hundredths(tolerance))
        try result.validate()
        return result
    }
}

struct Stage1Ledger: Codable, Equatable {
    var accounts: [Stage1Account]
    var entries: [Stage1Entry]
    var allowSavingsFallback: Bool? = nil
    var lazyMode: Bool? = nil
    // nil denotes a pre-category snapshot; an initialized empty array is distinct.
    var categories: [Stage1Category]? = nil
    // nil is a pre-shortcut snapshot; [] means intentionally no shortcuts.
    var shortcuts: [Stage1Shortcut]? = nil
    // nil marks pre-budget snapshots. Zero removes a month, not a zero limit.
    var monthlyBudgets: [String: Int64]? = nil
    // nil is a pre-recurring snapshot; empty arrays mean explicitly initialized.
    var recurringPlans: [Stage1RecurringPlan]? = nil
    var recurringReceipts: [Stage1RecurringReceipt]? = nil
    // Original source and identity map, retained for audited local migration.
    var flutterMigrationArchive: Stage1FlutterMigrationArchive? = nil

    // Optional fields preserve decoding of older native V8 files.
    var profileName: String? = nil
    var allocationGoal: Stage1AllocationGoal? = nil

    func validatePreferences() throws {
        if let name = profileName {
            guard !name.isEmpty, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  name.count <= 100 else { throw Stage1Error.corruptData }
        }
        try allocationGoal?.validate()
        let customImages = accounts.compactMap(\.providerLogoPNG) + (categories ?? []).compactMap(\.customIconPNG)
        guard customImages.allSatisfy({ Stage1CustomIcon.valid($0) }),
              customImages.reduce(0, { $0 + $1.count }) <= Stage1CustomIcon.maximumTotalBytes else {
            throw Stage1Error.corruptData
        }
    }


    static func recurringDay(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func recurringDate(_ day: String, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...9999).contains(y), (1...12).contains(m), (1...31).contains(d),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              recurringDay(date, calendar: calendar) == day else { return nil }
        return date
    }

    private static var recurrenceCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private static func recurrenceAdvance(_ day: String, by days: Int) throws -> String {
        let calendar = recurrenceCalendar
        guard let date = recurringDate(day, calendar: calendar),
              let next = calendar.date(byAdding: .day, value: days, to: date) else { throw Stage1Error.invalidRecurringPlan }
        let key = recurringDay(next, calendar: calendar)
        guard recurringDate(key, calendar: calendar) != nil, key > day else { throw Stage1Error.invalidRecurringPlan }
        return key
    }

    private static func firstRecurringDay(start: String, interval: Int, anchor: String) throws -> String {
        if start >= anchor { return start }
        let cal = recurrenceCalendar
        guard let first = recurringDate(start, calendar: cal), let target = recurringDate(anchor, calendar: cal),
              let distance = cal.dateComponents([.day], from: first, to: target).day,
              interval > 0 else { throw Stage1Error.invalidRecurringPlan }
        let jumps = distance / interval + (distance % interval == 0 ? 0 : 1)
        let (days, overflow) = jumps.multipliedReportingOverflow(by: interval)
        guard !overflow, days > 0 else { throw Stage1Error.invalidRecurringPlan }
        return try recurrenceAdvance(start, by: days)
    }

    private func validateRecurringPlan(_ plan: Stage1RecurringPlan) throws {
        let cal = Self.recurrenceCalendar
        guard !plan.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, plan.minor > 0,
              (1...36500).contains(plan.intervalDays), plan.version > 0,
              Self.recurringDate(plan.startDay, calendar: cal) != nil,
              Self.recurringDate(plan.endDay, calendar: cal) != nil,
              Self.recurringDate(plan.nextDay, calendar: cal) != nil,
              plan.startDay <= plan.endDay, plan.nextDay >= plan.startDay,
              !plan.active || plan.nextDay <= plan.endDay,
              (plan.kind == .expense || plan.kind == .income || plan.kind == .transfer),
              accounts.contains(where: { $0.id == plan.accountID }) else { throw Stage1Error.invalidRecurringPlan }
        if plan.kind == .transfer {
            guard let target = plan.targetID, target != plan.accountID, plan.categoryID == nil,
                  accounts.contains(where: { $0.id == target }) else { throw Stage1Error.invalidRecurringPlan }
        } else {
            guard let id = plan.categoryID, plan.targetID == nil,
                  categories?.contains(where: { $0.id == id && $0.kind == plan.kind }) == true else { throw Stage1Error.invalidRecurringPlan }
        }
    }

    func validateRecurrences() throws {
        guard let plans = recurringPlans, let receipts = recurringReceipts else {
            guard recurringPlans == nil, recurringReceipts == nil else { throw Stage1Error.corruptData }
            return
        }
        guard Set(plans.map(\.id)).count == plans.count else { throw Stage1Error.corruptData }
        for plan in plans { try validateRecurringPlan(plan) }
        var days = Set<String>()
        var entryIDs = Set<UUID>()
        for receipt in receipts {
            guard Self.recurringDate(receipt.day, calendar: Self.recurrenceCalendar) != nil,
                  days.insert(receipt.planID.uuidString + "|" + receipt.day).inserted,
                  receipt.attempts > 0, receipt.version > 0,
                  (receipt.entryID != nil) != (receipt.failure != nil) else { throw Stage1Error.corruptData }
            if let id = receipt.entryID {
                guard entryIDs.insert(id).inserted else { throw Stage1Error.corruptData }
            }
        }
    }

    mutating func initializeRecurrences() throws {
        if recurringPlans == nil && recurringReceipts == nil {
            recurringPlans = []
            recurringReceipts = []
        }
        try validateRecurrences()
    }

    // Editing recomputes the first occurrence on/after today's civil day,
    // never rewrites prior ledger events or successful receipts.
    mutating func saveRecurringPlan(_ input: Stage1RecurringPlan, now: Date = .now) throws {
        guard var plans = recurringPlans, recurringReceipts != nil else { throw Stage1Error.invalidRecurringPlan }
        var next = input
        next.label = next.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard next.intervalDays > 0, next.intervalDays <= 36500,
              Self.recurringDate(next.startDay, calendar: Self.recurrenceCalendar) != nil,
              Self.recurringDate(next.endDay, calendar: Self.recurrenceCalendar) != nil,
              next.startDay <= next.endDay else { throw Stage1Error.invalidRecurringPlan }
        if let index = plans.firstIndex(where: { $0.id == input.id }) {
            let old = plans[index]
            let (version, overflow) = old.version.addingReportingOverflow(1)
            guard !overflow else { throw Stage1Error.invalidRecurringPlan }
            next.version = version
            next.active = old.active
            next.nextDay = try Self.firstRecurringDay(start: next.startDay, interval: next.intervalDays, anchor: Self.recurringDay(now))
            if next.nextDay > next.endDay { next.active = false }
            plans[index] = next
        } else {
            // A deleted plan's ID is not reusable: receipts still reserve it.
            guard recurringReceipts?.contains(where: { $0.planID == next.id }) != true else { throw Stage1Error.invalidRecurringPlan }
            next.version = 1
            next.nextDay = next.startDay
            next.active = true
            plans.append(next)
        }
        var candidate = self
        candidate.recurringPlans = plans
        try candidate.validateRecurrences()
        self = candidate
    }

    mutating func setRecurringActive(_ id: UUID, active: Bool) throws {
        guard var plans = recurringPlans, let index = plans.firstIndex(where: { $0.id == id }) else { throw Stage1Error.invalidRecurringPlan }
        guard !active || plans[index].nextDay <= plans[index].endDay else { throw Stage1Error.invalidRecurringPlan }
        plans[index].active = active
        var candidate = self
        candidate.recurringPlans = plans
        try candidate.validateRecurrences()
        self = candidate
    }

    mutating func deleteRecurringPlan(_ id: UUID) throws {
        guard var plans = recurringPlans, plans.contains(where: { $0.id == id }) else { throw Stage1Error.invalidRecurringPlan }
        plans.removeAll { $0.id == id }
        recurringPlans = plans
    }

    // Every completed posting and its receipt/cursor are held in the same
    // candidate snapshot. Caller persists once, or keeps the original snapshot.
    // A failed occurrence retains the cursor and records only the failure.
    mutating func runDueRecurrences(now: Date = .now, limit: Int = 200) throws -> Stage1RecurringSummary {
        try validateRecurrences()
        guard recurringPlans != nil, recurringReceipts != nil, (1...200).contains(limit) else { throw Stage1Error.invalidRecurringPlan }
        var candidate = self
        let today = Self.recurringDay(now)
        var summary = Stage1RecurringSummary()
        var considered = 0
        var blocked = Set<UUID>()
        while considered < limit {
            guard let plan = candidate.recurringPlans?.filter({ $0.active && $0.nextDay <= today && $0.nextDay <= $0.endDay && !blocked.contains($0.id) }).sorted(by: {
                $0.nextDay == $1.nextDay ? $0.id.uuidString < $1.id.uuidString : $0.nextDay < $1.nextDay
            }).first else { break }
            guard let index = candidate.recurringPlans?.firstIndex(where: { $0.id == plan.id }) else { throw Stage1Error.corruptData }
            considered += 1
            let day = plan.nextDay
            let following = try Self.recurrenceAdvance(day, by: plan.intervalDays)
            let existing = candidate.recurringReceipts?.first(where: { $0.planID == plan.id && $0.day == day })
            // A successful occurrence is immutable across edits, retries, and versions.
            if existing?.succeeded != true {
                var posting = candidate
                do {
                    guard let date = Self.recurringDate(day) else { throw Stage1Error.invalidRecurringPlan }
                    let label = plan.note?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = label.flatMap { $0.isEmpty ? nil : $0 } ?? plan.label
                    let category = posting.categories?.first(where: { $0.id == plan.categoryID })
                    let entryID = UUID()
                    try posting.upsert(Stage1Entry(id: entryID, title: title, minor: plan.minor, kind: plan.kind, accountID: plan.accountID, targetID: plan.targetID, category: category?.name, date: date, categoryID: category?.id, source: "recurring"))
                    let previous = existing?.attempts ?? 0
                    let (attempts, overflow) = previous.addingReportingOverflow(1)
                    guard !overflow else { throw Stage1Error.overflow }
                    posting.recurringReceipts?.removeAll { $0.planID == plan.id && $0.day == day }
                    posting.recurringReceipts?.append(.init(planID: plan.id, day: day, version: plan.version, entryID: entryID, failure: nil, attempts: attempts))
                    candidate = posting
                    summary.posted += 1
                } catch {
                    let previous = existing?.attempts ?? 0
                    let (attempts, overflow) = previous.addingReportingOverflow(1)
                    guard !overflow else { throw Stage1Error.overflow }
                    let failure = (error as? Stage1Error) == .insufficientFunds ? "Insufficient balance." : "Check account or recurring plan."
                    candidate.recurringReceipts?.removeAll { $0.planID == plan.id && $0.day == day }
                    candidate.recurringReceipts?.append(.init(planID: plan.id, day: day, version: plan.version, entryID: nil, failure: failure, attempts: attempts))
                    blocked.insert(plan.id)
                    summary.failed += 1
                    continue
                }
            }
            candidate.recurringPlans?[index].nextDay = following
            if following > plan.endDay { candidate.recurringPlans?[index].active = false }
        }
        summary.moreDue = candidate.recurringPlans?.contains(where: { $0.active && $0.nextDay <= today && !blocked.contains($0.id) }) ?? false
        try candidate.validateRecurrences()
        _ = try candidate.balances()
        self = candidate
        return summary
    }

    static func budgetMonth(_ date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    func validateBudgets() throws {
        for (key, minor) in monthlyBudgets ?? [:] {
            let pieces = key.split(separator: "-", omittingEmptySubsequences: false)
            guard pieces.count == 2, pieces[0].count == 4, pieces[1].count == 2,
                  let year = Int(pieces[0]), year > 0, let month = Int(pieces[1]), (1...12).contains(month),
                  key == String(format: "%04d-%02d", year, month), minor > 0 else { throw Stage1Error.corruptData }
        }
    }

    mutating func initializeBudgets(legacyMinor: Int64? = nil, date: Date = .now) throws {
        if monthlyBudgets != nil { try validateBudgets(); return }
        var candidate = self
        candidate.monthlyBudgets = [:]
        if let legacyMinor, legacyMinor > 0 { candidate.monthlyBudgets?[Self.budgetMonth(date)] = legacyMinor }
        try candidate.validateBudgets()
        self = candidate
    }

    mutating func setBudget(_ minor: Int64, month: Date) throws {
        guard minor >= 0, var budgets = monthlyBudgets else { throw Stage1Error.invalidAmount }
        let key = Self.budgetMonth(month)
        if minor == 0 { budgets.removeValue(forKey: key) } else { budgets[key] = minor }
        var candidate = self
        candidate.monthlyBudgets = budgets
        try candidate.validateBudgets()
        self = candidate
    }

    func budgetMinor(for month: Date) -> Int64 { monthlyBudgets?[Self.budgetMonth(month)] ?? 0 }

    func budgetExcess(for kind: Stage1Kind, minor: Int64, date: Date, replacing: UUID? = nil) throws -> Int64 {
        guard kind == .expense, minor > 0 else { return 0 }
        let limit = budgetMinor(for: date)
        guard limit > 0 else { return 0 }
        var total = minor
        let key = Self.budgetMonth(date)
        for entry in entries where entry.kind == .expense && entry.id != replacing && Self.budgetMonth(entry.date) == key {
            let (sum, overflow) = total.addingReportingOverflow(entry.minor)
            guard !overflow else { throw Stage1Error.overflow }
            total = sum
        }
        return max(0, total - limit)
    }

    private static func isOrdinary(_ kind: Stage1Kind) -> Bool { kind == .expense || kind == .income }
    private static func normalizedCategoryName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func validateCategories() throws {
        guard let categories else {
            guard entries.allSatisfy({ $0.categoryID == nil }) else { throw Stage1Error.corruptData }
            return
        }
        var ids = Set<UUID>()
        var names = Set<String>()
        for category in categories {
            let name = Self.normalizedCategoryName(category.name)
            guard Self.isOrdinary(category.kind), !name.isEmpty, !category.icon.isEmpty, Stage1CustomIcon.valid(category.customIconPNG),
                  ids.insert(category.id).inserted, names.insert(category.kind.rawValue + ":" + name).inserted else {
                throw Stage1Error.corruptData
            }
        }
        for entry in entries {
            if Self.isOrdinary(entry.kind) {
                guard let id = entry.categoryID, let category = categories.first(where: { $0.id == id }), category.kind == entry.kind else { throw Stage1Error.corruptData }
            } else if entry.categoryID != nil { throw Stage1Error.corruptData }
        }
    }

    private func shortcutAccountIsEligible(_ id: UUID?) -> Bool {
        guard let id, let account = accounts.first(where: { $0.id == id }) else { return false }
        return account.type.lowercased() != "investment"
    }

    func validateShortcuts() throws {
        guard let shortcuts else { return }
        guard let categories else { throw Stage1Error.corruptData }
        var ids = Set<UUID>()
        for shortcut in shortcuts {
            guard ids.insert(shortcut.id).inserted, !shortcut.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  shortcut.minor > 0, Self.isOrdinary(shortcut.kind),
                  categories.contains(where: { $0.id == shortcut.categoryID && $0.kind == shortcut.kind }) else { throw Stage1Error.corruptData }
            if shortcut.useDefaultAccount {
                if let pool = shortcut.lazyPoolTag, !["daily_use", "savings", "investment"].contains(pool) { throw Stage1Error.corruptData }
                if lazyMode == true && shortcut.lazyPoolTag == nil { throw Stage1Error.corruptData }
                if lazyMode != true && !shortcut.requiresDetailedReconfirmation && !shortcutAccountIsEligible(shortcut.detailedDefaultID) { throw Stage1Error.corruptData }
            } else if shortcut.detailedDefaultID != nil || shortcut.lazyPoolTag != nil || shortcut.requiresDetailedReconfirmation {
                throw Stage1Error.corruptData
            }
        }
    }

    mutating func initializeShortcuts(seedPreviewExamples: Bool = false) throws {
        if shortcuts != nil { try validateShortcuts(); return }
        guard let categories else { throw Stage1Error.invalidCategory }
        var candidate = self
        candidate.shortcuts = []
        if seedPreviewExamples {
            let fixtures: [(String, String, Int64, Stage1Kind)] = [
                ("Allowance", "Other", 100000, .income), ("Salary", "Salary", 170000, .income),
                ("Lunch", "Food", 1400, .expense), ("Train", "Transport", 200, .expense)
            ]
            // Existing preview-only cards become editable local records. Do not
            // recreate a category the user intentionally deleted at a previous stage.
            for fixture in fixtures {
                if let category = categories.first(where: { $0.name == fixture.1 && $0.kind == fixture.3 }) {
                    candidate.shortcuts?.append(.init(id: UUID(), label: fixture.0, minor: fixture.2, kind: fixture.3, categoryID: category.id))
                }
            }
        }
        try candidate.validateShortcuts()
        try candidate.validateRecurrences()
        guard try candidate.balances() == balances() else { throw Stage1Error.corruptData }
        self = candidate
    }

    mutating func saveShortcut(_ shortcut: Stage1Shortcut, effectiveLazy: Bool? = nil) throws {
        try validateShortcuts()
        guard var list = shortcuts, let categories else { throw Stage1Error.invalidShortcut }
        var next = shortcut
        next.label = next.label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.label.isEmpty, next.minor > 0, Self.isOrdinary(next.kind),
              categories.contains(where: { $0.id == next.categoryID && $0.kind == next.kind }) else { throw Stage1Error.invalidShortcut }
        if !next.useDefaultAccount {
            next.detailedDefaultID = nil
            next.lazyPoolTag = nil
            next.requiresDetailedReconfirmation = false
        } else if (lazyMode ?? effectiveLazy ?? false) {
            let pool = next.lazyPoolTag ?? (next.kind == .income ? "savings" : "daily_use")
            guard ["daily_use", "savings", "investment"].contains(pool) else { throw Stage1Error.invalidShortcut }
            next.lazyPoolTag = pool
            // A Lazy edit must not confirm a Detailed account.
            next.requiresDetailedReconfirmation = !shortcutAccountIsEligible(next.detailedDefaultID)
        } else {
            guard shortcutAccountIsEligible(next.detailedDefaultID) else { throw Stage1Error.ineligibleAccount }
            let tag = next.detailedDefaultID.flatMap { id in accounts.first(where: { $0.id == id }) }.map { Self.tag($0.bucket) }
            next.lazyPoolTag = tag.flatMap { ["daily_use", "savings", "investment"].contains($0) ? $0 : nil } ?? (next.kind == .income ? "savings" : "daily_use")
            next.requiresDetailedReconfirmation = false
        }
        if let index = list.firstIndex(where: { $0.id == next.id }) { list[index] = next } else { list.append(next) }
        var candidate = self
        candidate.shortcuts = list
        if candidate.lazyMode == nil { candidate.lazyMode = effectiveLazy }
        try candidate.validateShortcuts()
        try candidate.validateRecurrences()
        guard try candidate.balances() == balances() else { throw Stage1Error.corruptData }
        self = candidate
    }

    mutating func deleteShortcut(_ id: UUID) throws {
        try validateShortcuts()
        guard let list = shortcuts, list.contains(where: { $0.id == id }) else { throw Stage1Error.invalidShortcut }
        var candidate = self
        candidate.shortcuts = list.filter { $0.id != id }
        try candidate.validateShortcuts()
        try candidate.validateRecurrences()
        guard try candidate.balances() == balances() else { throw Stage1Error.corruptData }
        self = candidate
    }

    // Keep a formerly selected detailed ID as history, but block the default
    // if a later account edit makes it ineligible. No automatic rerouting.
    mutating func reconcileShortcutAccounts() {
        guard var list = shortcuts else { return }
        for i in list.indices where list[i].useDefaultAccount && !shortcutAccountIsEligible(list[i].detailedDefaultID) {
            list[i].requiresDetailedReconfirmation = true
        }
        shortcuts = list
    }

    mutating func executeShortcut(_ shortcutID: UUID, entryID: UUID, date: Date, manualAccountID: UUID? = nil, effectiveLazy: Bool? = nil) throws {
        try validateCategories()
        try validateShortcuts()
        guard let shortcut = shortcuts?.first(where: { $0.id == shortcutID }),
              let category = categories?.first(where: { $0.id == shortcut.categoryID }),
              !entries.contains(where: { $0.id == entryID }) else { throw Stage1Error.invalidShortcut }
        var candidate = self
        if lazyMode ?? effectiveLazy ?? false {
            try candidate.addLazy(id: entryID, minor: shortcut.minor, kind: shortcut.kind, date: date, categoryID: category.id, title: shortcut.label, source: "shortcut")
        } else {
            let chosen: UUID?
            if shortcut.useDefaultAccount {
                guard !shortcut.requiresDetailedReconfirmation else { throw Stage1Error.shortcutNeedsReconfirmation }
                chosen = shortcut.detailedDefaultID
            } else { chosen = manualAccountID }
            guard let chosen, shortcutAccountIsEligible(chosen) else { throw Stage1Error.ineligibleAccount }
            let entry = Stage1Entry(id: entryID, title: shortcut.label, minor: shortcut.minor, kind: shortcut.kind, accountID: chosen, targetID: nil, category: category.name, date: date, categoryID: category.id, source: "shortcut")
            try candidate.upsert(entry)
        }
        try candidate.validateShortcuts()
        self = candidate
    }

    // Explicit preview migration: preserve source category text, every existing
    // ledger ID, opening amount, split, date and signed event. Only add identity.
    mutating func initializeCategories() throws {
        if categories != nil { try validateCategories(); return }
        try validateCategories()
        let originalBalances = try balances()
        var candidate = self
        let seeds: [(String, Stage1Kind, String)] = [
            ("Food", .expense, "fork.knife"), ("Transport", .expense, "tram.fill"),
            ("Shopping", .expense, "cart.fill"), ("Bills", .expense, "doc.text"),
            ("Health", .expense, "cross.case.fill"), ("Education", .expense, "graduationcap.fill"),
            ("Home", .expense, "house.fill"), ("Salary", .income, "banknote.fill"),
            ("Investment", .income, "chart.line.uptrend.xyaxis"), ("Business", .income, "briefcase.fill"),
            ("Other", .expense, "tag"), ("Other", .income, "tag")
        ]
        var catalog = seeds.map { Stage1Category(id: UUID(), name: $0.0, kind: $0.1, icon: $0.2) }
        for i in candidate.entries.indices where Self.isOrdinary(candidate.entries[i].kind) {
            let entry = candidate.entries[i]
            let raw = entry.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Old native Lazy entries stored an allocation pool, not a real category.
            let name = raw.isEmpty || ["daily_use", "savings"].contains(raw.lowercased()) ? "Other" : raw
            let key = Self.normalizedCategoryName(name)
            if let existing = catalog.first(where: { $0.kind == entry.kind && Self.normalizedCategoryName($0.name) == key }) {
                candidate.entries[i].categoryID = existing.id
            } else {
                let legacy = Stage1Category(id: UUID(), name: name, kind: entry.kind, icon: "tag")
                catalog.append(legacy)
                candidate.entries[i].categoryID = legacy.id
            }
        }
        candidate.categories = catalog
        try candidate.validateCategories()
        guard try candidate.balances() == originalBalances else { throw Stage1Error.corruptData }
        self = candidate
    }

    mutating func saveCategory(_ category: Stage1Category) throws {
        try validateCategories()
        guard var catalog = categories else { throw Stage1Error.invalidCategory }
        var next = category
        next.name = next.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isOrdinary(next.kind), !next.name.isEmpty, !next.icon.isEmpty else { throw Stage1Error.invalidCategory }
        guard !catalog.contains(where: { $0.id != next.id && $0.kind == next.kind && Self.normalizedCategoryName($0.name) == Self.normalizedCategoryName(next.name) }) else { throw Stage1Error.duplicateCategory }
        if let index = catalog.firstIndex(where: { $0.id == next.id }) {
            let usedByEntry = entries.contains { $0.categoryID == next.id }
            let usedByShortcut = shortcuts?.contains { $0.categoryID == next.id } ?? false
            let usedByPlan = recurringPlans?.contains { $0.categoryID == next.id } ?? false
            if catalog[index].kind != next.kind && (usedByEntry || usedByShortcut || usedByPlan) { throw Stage1Error.categoryInUse }
            catalog[index] = next
        } else { catalog.append(next) }
        var candidate = self
        candidate.categories = catalog
        try candidate.validateCategories()
        try candidate.validateShortcuts()
        try candidate.validateRecurrences()
        guard try candidate.balances() == balances() else { throw Stage1Error.corruptData }
        self = candidate
    }

    // Reassign rather than deleting financial records; the replacement must have
    // the same type. The raw historical category text and all other fields survive.
    mutating func deleteCategory(_ id: UUID, reassignTo replacement: UUID?) throws {
        try validateCategories()
        guard let catalog = categories, let old = catalog.first(where: { $0.id == id }) else { throw Stage1Error.invalidCategory }
        let usedByEntry = entries.contains { $0.categoryID == id }
        let usedByShortcut = shortcuts?.contains { $0.categoryID == id } ?? false
        let usedByPlan = recurringPlans?.contains { $0.categoryID == id } ?? false
        let referenced = usedByEntry || usedByShortcut || usedByPlan
        if referenced && replacement == nil { throw Stage1Error.categoryInUse }
        if let replacement {
            guard replacement != id, catalog.contains(where: { $0.id == replacement && $0.kind == old.kind }) else { throw Stage1Error.invalidCategory }
        }
        var candidate = self
        for i in candidate.entries.indices where candidate.entries[i].categoryID == id { candidate.entries[i].categoryID = replacement }
        if let replacement, var list = candidate.shortcuts {
            for i in list.indices where list[i].categoryID == id { list[i].categoryID = replacement }
            candidate.shortcuts = list
        }
        if let replacement, var plans = candidate.recurringPlans {
            for i in plans.indices where plans[i].categoryID == id { plans[i].categoryID = replacement }
            candidate.recurringPlans = plans
        }
        candidate.categories = catalog.filter { $0.id != id }
        try candidate.validateCategories()
        try candidate.validateShortcuts()
        try candidate.validateRecurrences()
        guard try candidate.balances() == balances() else { throw Stage1Error.corruptData }
        self = candidate
    }

    mutating func switchMode(lazy: Bool, previousLazy: Bool? = nil) throws {
        let previous = try balances()
        try validateShortcuts()
        var candidate = self
        let wasLazy = lazyMode ?? previousLazy ?? false
        if wasLazy != lazy, var list = candidate.shortcuts {
            for i in list.indices where list[i].useDefaultAccount {
                if lazy {
                    let tag = list[i].detailedDefaultID.flatMap { id in accounts.first(where: { $0.id == id }) }.map { Self.tag($0.bucket) }
                    list[i].lazyPoolTag = tag.flatMap { ["daily_use", "savings", "investment"].contains($0) ? $0 : nil } ?? (list[i].kind == .income ? "savings" : "daily_use")
                } else { list[i].requiresDetailedReconfirmation = true }
            }
            candidate.shortcuts = list
        }
        candidate.lazyMode = lazy
        try candidate.validateShortcuts()
        guard try candidate.balances() == previous else { throw Stage1Error.corruptData }
        self = candidate
    }

    static func tag(_ value: String) -> String { value.lowercased().replacingOccurrences(of: " ", with: "_") }

    func orderedAccounts(bucket: String) -> [Stage1Account] {
        let target = Self.tag(bucket)
        let matching: [(offset: Int, element: Stage1Account)] = accounts.enumerated().filter { item in
            Self.tag(item.element.bucket) == target && item.element.type.lowercased() != "investment"
        }
        let sorted = matching.sorted(by: Self.accountComesFirst)
        return sorted.map { $0.element }
    }

    private static func accountComesFirst(_ a: (offset: Int, element: Stage1Account), _ b: (offset: Int, element: Stage1Account)) -> Bool {
        let aPrimary = a.element.isPrimary == true
        let bPrimary = b.element.isPrimary == true
        if aPrimary != bPrimary { return aPrimary }
        switch (a.element.createdAt, b.element.createdAt) {
        case (nil, nil): return a.offset < b.offset
        case (nil, _): return true
        case (_, nil): return false
        case let (x?, y?):
            let xm = Int64(x.timeIntervalSince1970 * 1000)
            let ym = Int64(y.timeIntervalSince1970 * 1000)
            return xm == ym ? a.element.id.uuidString < b.element.id.uuidString : xm < ym
        }
    }

    mutating func selectPrimary(_ id: UUID) throws {
        guard let chosen = accounts.first(where: { $0.id == id }) else { throw Stage1Error.missingAccount }
        for i in accounts.indices where Self.tag(accounts[i].bucket) == Self.tag(chosen.bucket) {
            accounts[i].isPrimary = accounts[i].id == id
        }
    }

    var eligibleAccounts: [Stage1Account] { accounts.filter(\.liquid) }

    static func parseMinor(_ text: String) -> Int64? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 2, !parts[0].isEmpty,
              parts.allSatisfy({ $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              parts.count == 1 || (1...2).contains(parts[1].count),
              let whole = Int64(parts[0]) else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard let cents = Int64((fraction + "00").prefix(2)) else { return nil }
        let (scaled, overflow) = whole.multipliedReportingOverflow(by: 100)
        guard !overflow else { return nil }
        let (result, sumOverflow) = scaled.addingReportingOverflow(cents)
        return sumOverflow ? nil : result
    }

    // Computes into a temporary value; the caller only commits after all checks pass.
    func balances() throws -> [UUID: Int64] {
        var result: [UUID: Int64] = [:]
        for account in accounts {
            guard result[account.id] == nil, account.openingMinor >= 0, Stage1CustomIcon.valid(account.providerLogoPNG) else { throw Stage1Error.corruptData }
            result[account.id] = account.openingMinor
        }
        for entry in entries {
            guard ((entry.kind == .adjustment || entry.kind == .investment) ? entry.minor != 0 : entry.minor > 0), result[entry.accountID] != nil else { throw Stage1Error.corruptData }
            func add(_ id: UUID, _ delta: Int64) throws {
                guard let current = result[id] else { throw Stage1Error.missingAccount }
                let (value, overflow) = current.addingReportingOverflow(delta)
                guard !overflow else { throw Stage1Error.overflow }
                result[id] = value
            }
            switch entry.kind {
            case .adjustment, .investment:
                guard entry.splits == nil, entry.targetID == nil else { throw Stage1Error.corruptData }
                try add(entry.accountID, entry.minor)
            case .expense, .income:
                if let splits = entry.splits {
                    guard !splits.isEmpty, Set(splits.map(\.accountID)).count == splits.count else { throw Stage1Error.corruptData }
                    var sum: Int64 = 0
                    for split in splits {
                        guard split.minor > 0 else { throw Stage1Error.corruptData }
                        let (next, overflow) = sum.addingReportingOverflow(split.minor)
                        guard !overflow else { throw Stage1Error.overflow }
                        sum = next
                        try add(split.accountID, entry.kind == .expense ? -split.minor : split.minor)
                    }
                    guard sum == entry.minor, splits.first?.accountID == entry.accountID else { throw Stage1Error.corruptData }
                } else {
                    try add(entry.accountID, entry.kind == .expense ? -entry.minor : entry.minor)
                }
            case .transfer:
                guard entry.splits == nil else { throw Stage1Error.corruptData }
                guard let target = entry.targetID, target != entry.accountID else { throw Stage1Error.sameAccount }
                try add(entry.accountID, -entry.minor)
                try add(target, entry.minor)
            }
        }
        return result
    }

    // A correction targets the current balance and records the signed difference.
    mutating func adjustBalance(id: UUID, accountID: UUID, targetMinor: Int64, note: String, date: Date) throws {
        guard targetMinor >= 0 else { throw Stage1Error.invalidAmount }
        guard !entries.contains(where: { $0.id == id }) else { throw Stage1Error.corruptData }
        guard let current = try balances()[accountID] else { throw Stage1Error.missingAccount }
        let (difference, overflow) = targetMinor.subtractingReportingOverflow(current)
        guard !overflow else { throw Stage1Error.overflow }
        guard difference != 0 else { return }
        var candidate = self
        candidate.entries.append(Stage1Entry(id: id, title: note.isEmpty ? "manual correction" : note, minor: difference, kind: .adjustment, accountID: accountID, targetID: nil, category: "adjustment", date: date))
        _ = try candidate.balances()
        self = candidate
    }

    mutating func updateInvestment(id: UUID, accountID: UUID, targetMinor: Int64, note: String, date: Date) throws {
        guard targetMinor >= 0 else { throw Stage1Error.invalidAmount }
        guard !entries.contains(where: { $0.id == id }) else { throw Stage1Error.corruptData }
        guard let account = accounts.first(where: { $0.id == accountID }) else { throw Stage1Error.missingAccount }
        guard account.type.lowercased() == "investment" else { throw Stage1Error.ineligibleAccount }
        guard let current = try balances()[accountID] else { throw Stage1Error.missingAccount }
        let (difference, overflow) = targetMinor.subtractingReportingOverflow(current)
        guard !overflow else { throw Stage1Error.overflow }
        guard difference != 0 else { return }
        var candidate = self
        candidate.entries.append(Stage1Entry(id: id, title: note.isEmpty ? "Investment value update" : note, minor: difference, kind: .investment, accountID: accountID, targetID: nil, category: nil, date: date))
        _ = try candidate.balances()
        self = candidate
    }

    // Stage 1 has no creation timestamps. Array order preserves its existing account order.
    mutating func addLazy(id: UUID, minor: Int64, kind: Stage1Kind, date: Date, allowSavingsFallback: Bool? = nil, categoryID: UUID? = nil, title: String? = nil, source: String? = nil) throws {
        guard minor > 0, kind == .income || kind == .expense else { throw Stage1Error.invalidAmount }
        guard !entries.contains(where: { $0.id == id }) else { throw Stage1Error.corruptData }
        let current = try balances()
        func pool(_ bucket: String) -> [Stage1Account] {
            orderedAccounts(bucket: bucket)
        }
        var splits: [Stage1Split] = []
        if kind == .income {
            guard let account = pool("savings").first else { throw Stage1Error.missingAccount }
            splits = [Stage1Split(accountID: account.id, minor: minor)]
        } else {
            var remaining = minor
            let candidates = pool("daily_use") + ((allowSavingsFallback ?? self.allowSavingsFallback ?? false) ? pool("savings") : [])
            for account in candidates where remaining > 0 && splits.count < 10 {
                let amount = min(max(current[account.id] ?? 0, 0), remaining)
                if amount > 0 { splits.append(Stage1Split(accountID: account.id, minor: amount)); remaining -= amount }
            }
            guard remaining == 0 else { throw Stage1Error.insufficientFunds }
        }
        guard let first = splits.first else { throw Stage1Error.missingAccount }
        var entry = Stage1Entry(id: id, title: kind.rawValue, minor: minor, kind: kind, accountID: first.accountID, targetID: nil, category: kind == .income ? "savings" : "daily_use", date: date)
        if let title { entry.title = title }
        entry.categoryID = categoryID
        entry.source = source
        if let categoryID, let selected = categories?.first(where: { $0.id == categoryID }) { entry.category = selected.name }
        entry.splits = splits
        try upsert(entry)
    }

    mutating func upsert(_ entry: Stage1Entry) throws {
        guard entry.kind != .adjustment && entry.kind != .investment else { throw Stage1Error.invalidAmount }
        guard entry.minor > 0 else { throw Stage1Error.invalidAmount }
        guard let source = accounts.first(where: { $0.id == entry.accountID }) else { throw Stage1Error.missingAccount }
        if entry.kind == .expense && source.type.lowercased() == "investment" { throw Stage1Error.ineligibleAccount }
        if entry.kind == .transfer {
            guard let targetID = entry.targetID, accounts.contains(where: { $0.id == targetID }) else { throw Stage1Error.missingAccount }
            guard targetID != entry.accountID else { throw Stage1Error.sameAccount }
        }
        var candidate = self
        candidate.entries.removeAll { $0.id == entry.id }
        candidate.entries.append(entry)
        try candidate.validateCategories()
        let totals = try candidate.balances()
        let previous = try balances()
        guard totals.allSatisfy({ $0.value >= 0 || $0.value >= (previous[$0.key] ?? 0) }) else { throw Stage1Error.insufficientFunds }
        self = candidate
    }
}

// Never replace bytes that fail to decode. The caller can surface the error and
// retain both the old and new keys for recovery.
struct Stage1Store {
    static let key = "smart-pocket-native-parity-state-v8"
    static let stage2DKey = "smart-pocket-native-parity-state-v7"
    static let stage2C2Key = "smart-pocket-native-parity-state-v6"
    static let legacyBudgetKey = "smart-pocket-native-parity-budget"
    static let stage2C1Key = "smart-pocket-native-parity-state-v5"
    static let stage2BKey = "smart-pocket-native-parity-state-v4"
    static let stage2Key = "smart-pocket-native-parity-state-v3"
    static let stage1Key = "smart-pocket-native-parity-state-v2"
    static let legacyKey = "smart-pocket-native-parity-ledger-v1"
    let defaults: UserDefaults

    private struct LegacyEntry: Decodable {
        var id: UUID; var title: String; var minorUnits: Int64; var kind: Stage1Kind
        var account: String; var target: String?; var category: String?; var date: Date
    }

    func load() throws -> Stage1Ledger {
        if defaults.object(forKey: Self.key) != nil {
            guard let data = defaults.data(forKey: Self.key) else { throw Stage1Error.corruptData }
            guard let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data), (try? state.balances()) != nil, (try? state.validateCategories()) != nil, (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage2DKey) != nil {
            guard let data = defaults.data(forKey: Self.stage2DKey),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil,
                  (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil,
                  (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage2C2Key) != nil {
            guard let data = defaults.data(forKey: Self.stage2C2Key),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil,
                  (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage2C1Key) != nil {
            guard let data = defaults.data(forKey: Self.stage2C1Key),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil, (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage2BKey) != nil {
            guard let data = defaults.data(forKey: Self.stage2BKey),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil, (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage2Key) != nil {
            guard let data = defaults.data(forKey: Self.stage2Key),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil, (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            return state
        }
        if defaults.object(forKey: Self.stage1Key) != nil {
            guard let data = defaults.data(forKey: Self.stage1Key),
                  let state = try? JSONDecoder().decode(Stage1Ledger.self, from: data),
                  (try? state.balances()) != nil, (try? state.validateCategories()) != nil, (try? state.validateShortcuts()) != nil, (try? state.validateBudgets()) != nil, (try? state.validateRecurrences()) != nil, (try? state.validatePreferences()) != nil else { throw Stage1Error.corruptData }
            try save(state)
            return state
        }
        let names = ["Maybank Savings", "Cash", "Touch ’n Go eWallet"]
        let opening: [Int64] = [430000, 24000, 93000]
        let providers = ["Maybank", "Cash", "Touch ’n Go"]
        let types = ["Bank", "Cash", "Ewallet"]
        let accounts = names.indices.map { Stage1Account(id: UUID(), name: names[$0], liquid: true, openingMinor: opening[$0], provider: providers[$0], type: types[$0], bucket: $0 == 0 ? "Savings" : "Daily Use") }
        var entries: [Stage1Entry] = []
        if defaults.object(forKey: Self.legacyKey) != nil {
            guard let data = defaults.data(forKey: Self.legacyKey) else { throw Stage1Error.corruptData }
            if !data.isEmpty {
            guard let legacy = try? JSONDecoder().decode([LegacyEntry].self, from: data) else { throw Stage1Error.corruptData }
            for item in legacy {
                guard let source = accounts.first(where: { $0.name == item.account }) else { throw Stage1Error.corruptData }
                let target = item.target.flatMap { name in accounts.first(where: { $0.name == name })?.id }
                guard item.target == nil || target != nil else { throw Stage1Error.corruptData }
                entries.append(Stage1Entry(id: item.id, title: item.title, minor: item.minorUnits, kind: item.kind, accountID: source.id, targetID: target, category: item.category, date: item.date))
            }
        }
        }
        if defaults.object(forKey: Self.legacyKey) == nil || defaults.data(forKey: Self.legacyKey)?.isEmpty == true {
            entries = [
                Stage1Entry(id: UUID(), title: "Groceries", minor: 2570, kind: .expense, accountID: accounts[2].id, targetID: nil, category: "Food", date: Date().addingTimeInterval(-5400)),
                Stage1Entry(id: UUID(), title: "Train ride", minor: 200, kind: .expense, accountID: accounts[2].id, targetID: nil, category: "Transport", date: Date().addingTimeInterval(-87000)),
                Stage1Entry(id: UUID(), title: "Lunch", minor: 1150, kind: .expense, accountID: accounts[1].id, targetID: nil, category: "Food", date: Date().addingTimeInterval(-173400)),
                Stage1Entry(id: UUID(), title: "Freelance", minor: 12000, kind: .income, accountID: accounts[0].id, targetID: nil, category: "Salary", date: Date().addingTimeInterval(-260000))
            ]
        }
        let state = Stage1Ledger(accounts: accounts, entries: entries)
        _ = try state.balances()
        try save(state)
        return state
    }

    func save(_ state: Stage1Ledger) throws {
        _ = try state.balances()
        try state.validateCategories()
        try state.validateShortcuts()
        try state.validateBudgets()
        try state.validateRecurrences()
        try state.validatePreferences()
        if defaults.object(forKey: Self.key) == nil, (defaults.object(forKey: Self.stage2DKey) != nil || defaults.object(forKey: Self.stage2C2Key) != nil || defaults.object(forKey: Self.stage2C1Key) != nil || defaults.object(forKey: Self.stage2BKey) != nil) {
            _ = try load()
        }
        if defaults.object(forKey: Self.key) != nil {
            guard let existing = defaults.data(forKey: Self.key),
                  let decoded = try? JSONDecoder().decode(Stage1Ledger.self, from: existing),
                  (try? decoded.balances()) != nil, (try? decoded.validateCategories()) != nil, (try? decoded.validateShortcuts()) != nil, (try? decoded.validateBudgets()) != nil, (try? decoded.validateRecurrences()) != nil, (try? decoded.validatePreferences()) != nil else { throw Stage1Error.corruptData }
        }
        let data = try JSONEncoder().encode(state)
        defaults.set(data, forKey: Self.key)
    }
}

// Native file backups contain only the local ledger. They never contain
// Firebase authentication, account secrets, or a live backend connection.
struct Stage1NativeBackup: Codable, Equatable {
    static let formatIdentifier = "smart-pocket-native-backup"
    static let version = 1
    static let maximumBytes = 32 * 1024 * 1024
    var format: String
    var schemaVersion: Int
    var exportedAt: Date
    var ledger: Stage1Ledger

    init(ledger: Stage1Ledger, exportedAt: Date = .now) {
        self.format = Self.formatIdentifier
        self.schemaVersion = Self.version
        self.exportedAt = exportedAt
        self.ledger = ledger
    }

    func validated() throws -> Stage1NativeBackup {
        guard format == Self.formatIdentifier, schemaVersion == Self.version,
              exportedAt.timeIntervalSinceReferenceDate.isFinite,
              ledger.categories != nil, ledger.shortcuts != nil,
              ledger.monthlyBudgets != nil, ledger.recurringPlans != nil,
              ledger.recurringReceipts != nil,
              Set(ledger.entries.map(\.id)).count == ledger.entries.count,
              ledger.entries.allSatisfy({ entry in
                  entry.date.timeIntervalSinceReferenceDate.isFinite &&
                  (entry.kind == .transfer || entry.targetID == nil)
              }) else {
            throw Stage1Error.corruptData
        }
        try ledger.validateCategories()
        try ledger.validateShortcuts()
        try ledger.validateBudgets()
        try ledger.validateRecurrences()
        try ledger.validatePreferences()
        _ = try ledger.balances()
        return self
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(validated())
        guard data.count <= Self.maximumBytes else { throw Stage1Error.corruptData }
        return data
    }

    static func decode(_ bytes: Data) throws -> Stage1NativeBackup {
        guard !bytes.isEmpty, bytes.count <= maximumBytes else { throw Stage1Error.corruptData }
        return try JSONDecoder().decode(Self.self, from: bytes).validated()
    }

    func preview() throws -> Stage1BackupPreview {
        let checked = try validated()
        let balances = try checked.ledger.balances()
        var total: Int64 = 0
        for value in balances.values {
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { throw Stage1Error.overflow }
            total = next
        }
        return Stage1BackupPreview(accountCount: checked.ledger.accounts.count,
                                   transactionCount: checked.ledger.entries.count,
                                   totalMinor: total,
                                   exportedAt: checked.exportedAt)
    }
}

struct Stage1BackupPreview: Equatable {
    let accountCount: Int
    let transactionCount: Int
    let totalMinor: Int64
    let exportedAt: Date
}

extension Stage1Store {
    static let preRestoreRecoveryKey = "smart-pocket-native-pre-restore-recovery-v1"

    // Call only after the caller previews the candidate and confirms replacing
    // the current snapshot. The exact previous bytes remain available even
    // after relaunch. A stale confirmation cannot replace a newer ledger.
    func restoreNativeBackup(_ backup: Stage1NativeBackup, replacing expected: Stage1Ledger) throws -> Stage1Ledger {
        let candidate = try backup.validated().ledger
        guard let currentBytes = defaults.data(forKey: Self.key),
              let current = try? JSONDecoder().decode(Stage1Ledger.self, from: currentBytes),
              current == expected else { throw Stage1Error.corruptData }
        _ = try Stage1NativeBackup(ledger: current).validated()
        let candidateBytes = try JSONEncoder().encode(candidate)
        defaults.set(currentBytes, forKey: Self.preRestoreRecoveryKey)
        defaults.set(candidateBytes, forKey: Self.key)
        return candidate
    }
}

// Personal ledger storage is deliberately separate from Stage1Store's preview
// UserDefaults suites. The caller supplies the verified Firebase session UID
// on every operation. Missing storage means onboarding, not demo data.
enum Stage1PersonalStoreError: Error, Equatable {
    case identityMismatch, alreadyInitialized, notInitialized, staleRevision, invalidSource
}

struct Stage1PersonalSnapshot: Codable, Equatable {
    let version: Int
    let ownerUID: String
    let revision: Int64
    let ledger: Stage1Ledger
}

struct Stage1PersonalStore {
    let fileURL: URL
    let expectedOwnerUID: String
    private static let lock = NSLock()

    private func authorized(_ uid: String?) throws -> String {
        guard let uid, !uid.isEmpty, !uid.contains("/"),
              uid == uid.trimmingCharacters(in: .whitespacesAndNewlines),
              uid == expectedOwnerUID else { throw Stage1PersonalStoreError.identityMismatch }
        return uid
    }

    private func validateOrigin(_ ledger: Stage1Ledger, owner: String) throws {
        guard let archive = ledger.flutterMigrationArchive,
              let source = try JSONSerialization.jsonObject(with: archive.sourceJSON) as? [String: Any],
              source["uid"] as? String == owner else { throw Stage1PersonalStoreError.invalidSource }
    }

    private func read(owner: String) throws -> Stage1PersonalSnapshot? {
        let bytes: Data
        do { bytes = try Data(contentsOf: fileURL) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        guard !bytes.isEmpty, bytes.count <= Stage1NativeBackup.maximumBytes else {
            throw Stage1Error.corruptData
        }
        let snapshot = try JSONDecoder().decode(Stage1PersonalSnapshot.self, from: bytes)
        guard snapshot.ownerUID == owner else { throw Stage1PersonalStoreError.identityMismatch }
        guard snapshot.version == 1, snapshot.revision > 0 else { throw Stage1Error.corruptData }
        _ = try Stage1NativeBackup(ledger: snapshot.ledger).validated()
        try validateOrigin(snapshot.ledger, owner: owner)
        return snapshot
    }

    private func write(_ snapshot: Stage1PersonalSnapshot) throws {
        _ = try Stage1NativeBackup(ledger: snapshot.ledger).validated()
        let bytes = try JSONEncoder().encode(snapshot)
        guard bytes.count <= Stage1NativeBackup.maximumBytes else { throw Stage1Error.corruptData }
        var directory = fileURL.deletingLastPathComponent()
        #if os(iOS)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        // Do not silently replicate this local-only financial store to iCloud
        // device backup. The separate export/backup feature is explicit.
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        try directory.setResourceValues(resource)
        try bytes.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: fileURL, options: [.atomic])
        #endif
    }

    func load(verifiedUID: String?) throws -> Stage1PersonalSnapshot? {
        let owner = try authorized(verifiedUID)
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try read(owner: owner)
    }

    // Only a reviewed migration can create a personal ledger. A second
    // import never replaces existing funds, even if the backup is identical.
    func initializeFromFlutter(_ backup: Stage1NativeBackup, verifiedUID: String?) throws -> Stage1PersonalSnapshot {
        let owner = try authorized(verifiedUID)
        let checked = try backup.validated()
        try validateOrigin(checked.ledger, owner: owner)
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard try read(owner: owner) == nil else { throw Stage1PersonalStoreError.alreadyInitialized }
        let result = Stage1PersonalSnapshot(version: 1, ownerUID: owner, revision: 1, ledger: checked.ledger)
        try write(result)
        return result
    }

    // Compare the entire reviewed snapshot, not just a mutable in-memory
    // ledger. Stale editors cannot overwrite a newer transaction.
    func save(_ candidate: Stage1Ledger, replacing expected: Stage1PersonalSnapshot,
              verifiedUID: String?) throws -> Stage1PersonalSnapshot {
        let owner = try authorized(verifiedUID)
        guard expected.ownerUID == owner else { throw Stage1PersonalStoreError.identityMismatch }
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard let current = try read(owner: owner) else { throw Stage1PersonalStoreError.notInitialized }
        guard current == expected else { throw Stage1PersonalStoreError.staleRevision }
        guard candidate.flutterMigrationArchive == current.ledger.flutterMigrationArchive else {
            throw Stage1PersonalStoreError.invalidSource
        }
        let (revision, overflow) = current.revision.addingReportingOverflow(1)
        guard !overflow else { throw Stage1Error.overflow }
        let next = Stage1PersonalSnapshot(version: 1, ownerUID: owner, revision: revision, ledger: candidate)
        try write(next)
        return next
    }
}

// Local-only reader for the original Flutter BackupService schema v2.
// The raw source and crosswalk are retained in the migrated snapshot. This
// converter explicitly rejects ambiguous financial history and unsupported
// legacy records; it never silently drops records or writes to Firebase.
struct Stage1FlutterMigrationArchive: Codable, Equatable {
    var sourceJSON: Data
    var sourceIDs: [String: [String: UUID]]
    var counts: [String: Int]
}

enum Stage1FlutterMigrationError: Error, Equatable {
    case invalid(String)
    case unsupported(String)
}

struct Stage1FlutterMigration {
    private struct Row {
        let id: String
        let data: [String: Any]
    }

    private static func rows(_ name: String, in collections: [String: Any]) throws -> [Row] {
        guard let list = collections[name] as? [[String: Any]] else { throw Stage1FlutterMigrationError.invalid(name) }
        var ids = Set<String>()
        return try list.map { item in
            guard let id = item["id"] as? String, !id.isEmpty, ids.insert(id).inserted,
                  let data = item["data"] as? [String: Any],
                  (data["_id"] as? String).map({ $0 == id }) ?? true else { throw Stage1FlutterMigrationError.invalid(name + " identity") }
            return Row(id: id, data: data)
        }
    }

    private static func string(_ data: [String: Any], _ field: String) throws -> String {
        guard let value = data[field] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Stage1FlutterMigrationError.invalid(field)
        }
        return value
    }

    private static func money(_ value: Any?, _ field: String) throws -> Int64 {
        // Permit only insignificant floating point representation noise from
        // historical Dart doubles; a genuine fraction of a cent is rejected.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              var decimal = Decimal(string: number.stringValue, locale: Locale(identifier: "en_US_POSIX")) else {
            throw Stage1FlutterMigrationError.invalid(field)
        }
        decimal *= 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &decimal, 0, .plain)
        guard abs(decimal - rounded) <= Decimal(string: "0.000001")!,
              rounded >= Decimal(Int64.min), rounded <= Decimal(Int64.max) else {
            throw Stage1FlutterMigrationError.invalid(field + " is not an exact cent amount")
        }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    private static func date(_ value: Any?, _ field: String) throws -> Date {
        if let stamp = value as? [String: Any], let ms = stamp["__ts"] as? NSNumber,
           CFGetTypeID(ms) != CFBooleanGetTypeID(), ms.doubleValue.isFinite,
           abs(ms.doubleValue) <= 253_402_300_799_999 {
            return Date(timeIntervalSince1970: ms.doubleValue / 1000)
        }
        if let raw = value as? String {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let parsed = iso.date(from: raw) { return parsed }
            iso.formatOptions = [.withInternetDateTime]
            if let parsed = iso.date(from: raw) { return parsed }
        }
        throw Stage1FlutterMigrationError.invalid(field)
    }

    private static func kind(_ value: String) throws -> Stage1Kind {
        switch value {
        case "expense": return .expense
        case "income": return .income
        case "transfer": return .transfer
        case "adjustment": return .adjustment
        default: throw Stage1FlutterMigrationError.unsupported("transaction type " + value)
        }
    }

    static func prepare(_ bytes: Data, sourceTimeZone: TimeZone = .current) throws -> Stage1NativeBackup {
        guard !bytes.isEmpty, bytes.count <= Stage1NativeBackup.maximumBytes,
              let root = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              root["schema_version"] as? Int == 2,
              let collections = root["collections"] as? [String: Any],
              let user = root["user"] as? [String: Any],
              let settings = user["settings"] as? [String: Any] else {
            throw Stage1FlutterMigrationError.invalid("Flutter schema v2")
        }

        let names = ["accounts", "transactions", "categories", "budgets", "shortcuts", "asset_profiles",
                     "investment_pnl_logs", "recurring", "recurring_plans", "recurring_executions", "system_notifications"]
        guard Set(collections.keys) == Set(names) else { throw Stage1FlutterMigrationError.unsupported("unknown or missing collection") }
        var docs: [String: [Row]] = [:], ids: [String: [String: UUID]] = [:], counts: [String: Int] = [:]
        for name in names {
            let list = try rows(name, in: collections)
            docs[name] = list; counts[name] = list.count
            var map: [String: UUID] = [:], used = Set<UUID>()
            for row in list {
                let id = UUID(uuidString: row.id) ?? UUID()
                guard used.insert(id).inserted else { throw Stage1FlutterMigrationError.invalid("colliding source IDs") }
                map[row.id] = id
            }
            ids[name] = map
        }
        // No active writer for the legacy recurring collection exists in the
        // reviewed Flutter source. Reject nonempty legacy data without guessing.
        guard (docs["recurring"] ?? []).isEmpty else {
            throw Stage1FlutterMigrationError.unsupported("legacy recurring collection")
        }
        var sourceCalendar = Calendar(identifier: .gregorian)
        sourceCalendar.timeZone = sourceTimeZone
        func sourceDay(_ date: Date) -> String {
            Stage1Ledger.recurringDay(date, calendar: sourceCalendar)
        }
        func integer(_ value: Any?, _ field: String) throws -> Int {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  let exact = Int(n.stringValue), exact > 0 else { throw Stage1FlutterMigrationError.invalid(field) }
            return exact
        }

        func mapped(_ name: String, _ id: String) throws -> UUID {
            guard let result = ids[name]?[id] else { throw Stage1FlutterMigrationError.invalid("missing " + name + " reference") }
            return result
        }
        let mode = try string(settings, "app_mode")
        guard ["lazy", "detailed"].contains(mode) else { throw Stage1FlutterMigrationError.invalid("app_mode") }
        var ledger = Stage1Ledger(accounts: [], entries: [])
        ledger.lazyMode = mode == "lazy"
        ledger.allowSavingsFallback = settings["lazy_allow_savings_fallback"] as? Bool ?? false

        // Flutter schema-v2 exports settings/onboarding, not the Firebase
        // account display name. Restore allocation settings when present.
        if let rawGoal = settings["allocation_goal"] {
            guard let goal = rawGoal as? [String: Any] else { throw Stage1FlutterMigrationError.invalid("allocation_goal") }
            let enabled: Bool
            if let raw = goal["enabled"] {
                guard let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else {
                    throw Stage1FlutterMigrationError.invalid("allocation_goal.enabled")
                }
                enabled = n.boolValue
            } else { enabled = true }
            func percent(_ raw: Any?, defaultValue: Double) throws -> Double {
                guard let raw else { return defaultValue }
                guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else {
                    throw Stage1FlutterMigrationError.invalid("allocation_goal percentage")
                }
                return n.doubleValue
            }
            let targets: [String: Any]
            if let raw = goal["targets"] {
                guard let map = raw as? [String: Any] else { throw Stage1FlutterMigrationError.invalid("allocation_goal.targets") }
                targets = map
            } else { targets = [:] }
            ledger.allocationGoal = try Stage1AllocationGoal.make(enabled: enabled, percentages: [
                percent(targets["daily_use"], defaultValue: 40), percent(targets["savings"], defaultValue: 30),
                percent(targets["investment"], defaultValue: 30)
            ], tolerance: percent(goal["tolerance"], defaultValue: 1))
        }


        var current: [UUID: Int64] = [:]
        for row in docs["accounts"] ?? [] {
            let d = row.data, id = try mapped("accounts", row.id)
            let name = try string(d, "name"), type = try string(d, "type").lowercased()
            let tag = try string(d, "tag").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let bucket: String
            switch tag {
            case "daily_use": bucket = "Daily Use"
            case "savings": bucket = "Savings"
            case "investment": bucket = "Investment"
            default: throw Stage1FlutterMigrationError.unsupported("account tag " + tag)
            }
            let investment = type == "investment" || (d["kind"] as? String) == "investment"
            guard let liquid = d["is_liquid"] as? Bool, !investment || !liquid else {
                throw Stage1FlutterMigrationError.invalid("account liquidation flag")
            }
            let value = try money(d["balance"], "account balance")
            var account = Stage1Account(id: id, name: name, liquid: liquid, openingMinor: 0,
                provider: d["provider"] as? String ?? name, type: investment ? "Investment" : type.capitalized, bucket: bucket)
            account.isPrimary = d["is_primary"] as? Bool
            if let created = d["created_at"], !(created is NSNull) { account.createdAt = try date(created, "account created_at") }
            current[id] = value
            ledger.accounts.append(account)
        }

        var categories: [Stage1Category] = []
        for row in docs["categories"] ?? [] {
            let d = row.data
            let k = try kind(string(d, "type"))
            guard k == .expense || k == .income else { throw Stage1FlutterMigrationError.invalid("category type") }
            categories.append(.init(id: try mapped("categories", row.id), name: try string(d, "name"), kind: k, icon: (d["icon"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "tag"))
        }
        ledger.categories = categories

        for row in docs["transactions"] ?? [] {
            let d = row.data, k = try kind(string(d, "type"))
            let accountID = try mapped("accounts", string(d, "account_id"))
            let amount = try money(d["amount"], "transaction amount")
            let day = try date(d["datetime"], "transaction datetime")
            let source = d["source"] as? String
            let note = (d["note"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            var entry = Stage1Entry(id: try mapped("transactions", row.id), title: note.flatMap { $0.isEmpty ? nil : $0 } ?? k.rawValue,
                                   minor: amount, kind: k, accountID: accountID, targetID: nil, category: nil, date: day, source: source)
            if k == .transfer {
                entry.targetID = try mapped("accounts", string(d, "to_account_id"))
            } else if k == .expense || k == .income {
                let categoryID = try mapped("categories", string(d, "category_id"))
                guard let cat = categories.first(where: { $0.id == categoryID && $0.kind == k }) else {
                    throw Stage1FlutterMigrationError.invalid("category type conflict")
                }
                entry.categoryID = categoryID; entry.category = cat.name
                if let split = (d["splits"] ?? d["split_details"]) as? [String: Any], !split.isEmpty {
                    var parts: [Stage1Split] = []
                    for key in split.keys.sorted() {
                        let id = try mapped("accounts", key)
                        let minor = try money(split[key], "split amount")
                        parts.append(.init(accountID: id, minor: minor))
                    }
                    // Legacy transaction account ID must actually be part of the split.
                    guard let first = parts.firstIndex(where: { $0.accountID == accountID }) else {
                        throw Stage1FlutterMigrationError.invalid("split source account")
                    }
                    if first != 0 { parts.swapAt(0, first) }
                    entry.splits = parts
                }
            } else if k == .adjustment {
                // Flutter stores a signed adjustment diff; the one-account
                // split is redundant, not an additional expense.
                if let split = (d["splits"] ?? d["split_details"]) as? [String: Any], !split.isEmpty {
                    let rawAccount = try string(d, "account_id")
                    guard split.count == 1, try money(split[rawAccount], "adjustment split") == amount else {
                        throw Stage1FlutterMigrationError.invalid("adjustment split")
                    }
                }
            }
            ledger.entries.append(entry)
        }
        // Investment logs mirror adjustment transactions in Flutter. Classify
        // their uniquely matching transactions as P/L; do not post the logs again.
        var claimedInvestmentEntries = Set<UUID>()
        for row in docs["investment_pnl_logs"] ?? [] {
            let d = row.data
            let account = try mapped("accounts", string(d, "account_id"))
            guard ledger.accounts.contains(where: { $0.id == account && $0.type.lowercased() == "investment" }) else {
                throw Stage1FlutterMigrationError.invalid("P/L account")
            }
            let before = try money(d["old_balance"], "P/L old balance")
            let after = try money(d["new_balance"], "P/L new balance")
            let (signed, overflow) = after.subtractingReportingOverflow(before)
            guard !overflow, signed != 0, signed != Int64.min else { throw Stage1FlutterMigrationError.invalid("P/L delta") }
            let stated = try money(d["diff"], "P/L log diff")
            guard stated != Int64.min, abs(stated) == abs(signed),
                  (d["pnl_type"] as? String) == (signed > 0 ? "profit" : "loss") else {
                throw Stage1FlutterMigrationError.invalid("P/L sign")
            }
            let time = try date(d["eventAt"] ?? d["created_at"], "P/L date")
            let candidates = ledger.entries.indices.filter { index in
                let entry = ledger.entries[index]
                return entry.kind == .adjustment && entry.accountID == account && entry.minor == signed &&
                    abs(entry.date.timeIntervalSince(time)) <= 120 && !claimedInvestmentEntries.contains(entry.id)
            }
            guard candidates.count == 1, let index = candidates.first else {
                throw Stage1FlutterMigrationError.unsupported("P/L log has no unique matching adjustment")
            }
            ledger.entries[index].kind = .investment
            claimedInvestmentEntries.insert(ledger.entries[index].id)
        }

        // Balance source is current, not opening. Reconstruct opening once
        // from the complete signed transaction effects, then verify exact match.
        let effects = try ledger.balances()
        for i in ledger.accounts.indices {
            let id = ledger.accounts[i].id
            guard let balance = current[id], let effect = effects[id] else {
                throw Stage1FlutterMigrationError.invalid("account totals")
            }
            let (opening, overflow) = balance.subtractingReportingOverflow(effect)
            guard !overflow, opening >= 0 else {
                throw Stage1FlutterMigrationError.invalid("unreconciled opening balance")
            }
            ledger.accounts[i].openingMinor = opening
        }
        guard try ledger.balances() == current else { throw Stage1FlutterMigrationError.invalid("balance reconciliation") }

        var budgets: [String: Int64] = [:]
        for row in docs["budgets"] ?? [] {
            let key = row.data["month"] as? String ?? row.id
            guard key == row.id, budgets[key] == nil else { throw Stage1FlutterMigrationError.invalid("budget month") }
            let minor = try money(row.data["amount"], "budget amount")
            if minor > 0 { budgets[key] = minor }
            else if minor < 0 { throw Stage1FlutterMigrationError.invalid("budget amount") }
        }
        ledger.monthlyBudgets = budgets

        var shortcuts: [Stage1Shortcut] = []
        for row in docs["shortcuts"] ?? [] {
            let d = row.data, k = try kind(string(d, "type"))
            let useDefault = d["use_default_account"] as? Bool ?? true
            let categoryID = try mapped("categories", string(d, "category_id"))
            var shortcut = Stage1Shortcut(id: try mapped("shortcuts", row.id), label: try string(d, "label"),
                minor: try money(d["amount"], "shortcut amount"), kind: k, categoryID: categoryID, useDefaultAccount: useDefault)
            if useDefault {
                let raw = (d["detailed_default_account_id"] as? String) ?? (d["default_account_id"] as? String)
                if let raw, !raw.isEmpty { shortcut.detailedDefaultID = try mapped("accounts", raw) }
                shortcut.lazyPoolTag = (d["default_pool_tag"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ledger.lazyMode == true && shortcut.lazyPoolTag == nil {
                    shortcut.lazyPoolTag = k == .income ? "savings" : "daily_use"
                }
                shortcut.requiresDetailedReconfirmation = (d["require_detailed_reconfirm"] as? Bool ?? false) || shortcut.detailedDefaultID == nil
            }
            shortcuts.append(shortcut)
        }
        ledger.shortcuts = shortcuts
        // Preserve plans, dates and execution receipts. Imported schedules are
        // always paused until explicitly resumed in the native app; restoring
        // a file must never itself run automatic debits.
        var plans: [Stage1RecurringPlan] = []
        for row in docs["recurring_plans"] ?? [] {
            let d = row.data, k = try kind(string(d, "type"))
            guard [.expense, .income, .transfer].contains(k) else { throw Stage1FlutterMigrationError.invalid("recurring type") }
            let account = try mapped("accounts", string(d, "accountId"))
            let target: UUID? = k == .transfer ? try mapped("accounts", string(d, "toAccountId")) : nil
            let category: UUID? = k != .transfer ? try mapped("categories", string(d, "categoryId")) : nil
            let start = sourceDay(try date(d["startDate"], "plan start"))
            let end = sourceDay(try date(d["endDate"], "plan end"))
            let next = sourceDay(try date(d["nextRunAt"], "plan next run"))
            let plan = Stage1RecurringPlan(id: try mapped("recurring_plans", row.id), label: try string(d, "label"),
                minor: try money(d["amount"], "plan amount"), kind: k, accountID: account, targetID: target,
                categoryID: category, note: d["note"] as? String, intervalDays: try integer(d["intervalDays"], "plan interval"),
                startDay: start, endDay: end, nextDay: next, active: false, version: try integer(d["version"], "plan version"))
            plans.append(plan)
        }
        ledger.recurringPlans = plans
        var receipts: [Stage1RecurringReceipt] = [], seenDays = Set<String>(), matchedEntries = Set<UUID>()
        for row in docs["recurring_executions"] ?? [] {
            let d = row.data, rawPlan = try string(d, "planId")
            let day = sourceDay(try date(d["date"], "receipt date"))
            // The original writer uses planId_YYYY-MM-DD_vN as the key.
            let prefix = rawPlan + "_" + day + "_v"
            guard row.id.hasPrefix(prefix), let version = Int(row.id.dropFirst(prefix.count)), version > 0,
                  seenDays.insert(rawPlan + "|" + day).inserted else {
                throw Stage1FlutterMigrationError.unsupported("ambiguous recurring receipt date or version")
            }
            // Historical receipts can belong to a deleted plan, so reserve
            // its real source ID in the archive even if no active plan remains.
            let planID: UUID
            if let existing = ids["recurring_plans"]?[rawPlan] { planID = existing }
            else {
                let newID = UUID(uuidString: rawPlan) ?? UUID()
                guard !(ids["recurring_plans"]?.values.contains(newID) ?? false) else { throw Stage1FlutterMigrationError.invalid("historical plan ID") }
                ids["recurring_plans"]?[rawPlan] = newID
                planID = newID
            }
            let status = try string(d, "status")
            let retryCount = (d["retryCount"] as? Int) ?? (status == "failed" ? 1 : 0)
            guard retryCount >= 0, retryCount < Int.max else { throw Stage1FlutterMigrationError.invalid("receipt retryCount") }
            if status == "success" {
                let sourceRows = (docs["transactions"] ?? []).filter { tx in
                    tx.id.hasPrefix("rtx_") && tx.id.hasSuffix("_" + rawPlan) &&
                    (tx.data["source"] as? String) == "recurring"
                }
                let matchingIDs = try sourceRows.map { try mapped("transactions", $0.id) }
                let candidates = ledger.entries.filter { entry in
                    matchingIDs.contains(entry.id) && sourceDay(entry.date) == day && !matchedEntries.contains(entry.id)
                }
                guard candidates.count == 1, let entry = candidates.first else {
                    throw Stage1FlutterMigrationError.unsupported("recurring receipt has no unique matching transaction")
                }
                matchedEntries.insert(entry.id)
                receipts.append(.init(planID: planID, day: day, version: version, entryID: entry.id, failure: nil, attempts: retryCount + 1))
            } else if status == "failed" {
                let failure = try string(d, "error")
                receipts.append(.init(planID: planID, day: day, version: version, entryID: nil, failure: failure, attempts: max(1, retryCount)))
            } else { throw Stage1FlutterMigrationError.invalid("receipt status") }
        }
        guard ledger.entries.filter({ $0.source == "recurring" }).allSatisfy({ matchedEntries.contains($0.id) }) else {
            throw Stage1FlutterMigrationError.unsupported("recurring transaction has no matching successful receipt")
        }
        ledger.recurringReceipts = receipts
        // Non-financial source records, original icon codes, settings and raw IDs
        // remain available in the immutable archive; no real data is fetched.
        ledger.flutterMigrationArchive = .init(sourceJSON: bytes, sourceIDs: ids, counts: counts)
        let migrated = Stage1NativeBackup(ledger: ledger, exportedAt: try date(root["exported_at"], "exported_at"))
        _ = try migrated.encoded() // native output must also fit its documented size cap
        return try migrated.validated()
    }
}

// Isolated service contract, not a production authentication implementation.
// The UI and an eventual Firebase emulator adapter must use an authenticated,
// owner-scoped session; no real credentials or tokens are bundled.
struct Stage1CloudSession: Equatable {
    let ownerID: String
    let sessionID: UUID
}
struct Stage1CloudBackupRecord: Codable, Equatable {
    let ownerID: String
    let operationID: UUID
    let version: Int
    let backup: Stage1NativeBackup
}
enum Stage1CloudBackupError: Error, Equatable {
    case invalidSession, ownerMismatch, conflict, operationMismatch, offline, missing
}
protocol Stage1CloudBackupService {
    mutating func upload(_ backup: Stage1NativeBackup, session: Stage1CloudSession, operationID: UUID, expectedVersion: Int?) throws -> Stage1CloudBackupRecord
    func latest(session: Stage1CloudSession) throws -> Stage1CloudBackupRecord
    mutating func revoke(session: Stage1CloudSession)
}

// Only a deterministic synthetic fixture for the unsigned preview and tests.
// Session creation below is deliberately named as such; do not use this as a
// replacement for authentication or expose an arbitrary owner selector in a real app.
struct Stage1FixtureCloudBackupService: Stage1CloudBackupService {
    private var sessions: [UUID: String] = [:]
    private var records: [String: [Stage1CloudBackupRecord]] = [:]
    private let allowedOwners = Set(["fixture-a", "fixture-b"])
    var online = true

    mutating func openFixtureSession(ownerID: String) throws -> Stage1CloudSession {
        guard allowedOwners.contains(ownerID) else { throw Stage1CloudBackupError.invalidSession }
        let session = Stage1CloudSession(ownerID: ownerID, sessionID: UUID())
        sessions[session.sessionID] = session.ownerID
        return session
    }
    private func authorize(_ session: Stage1CloudSession) throws {
        guard let owner = sessions[session.sessionID] else { throw Stage1CloudBackupError.invalidSession }
        guard owner == session.ownerID else { throw Stage1CloudBackupError.ownerMismatch }
        guard online else { throw Stage1CloudBackupError.offline }
    }
    mutating func revoke(session: Stage1CloudSession) {
        if sessions[session.sessionID] == session.ownerID { sessions.removeValue(forKey: session.sessionID) }
    }
    func latest(session: Stage1CloudSession) throws -> Stage1CloudBackupRecord {
        try authorize(session)
        guard let record = records[session.ownerID]?.last else { throw Stage1CloudBackupError.missing }
        return record
    }
    mutating func upload(_ backup: Stage1NativeBackup, session: Stage1CloudSession, operationID: UUID, expectedVersion: Int?) throws -> Stage1CloudBackupRecord {
        try authorize(session)
        let checked = try backup.validated()
        _ = try checked.encoded()
        let history = records[session.ownerID] ?? []
        // A lost response can be retried with the same operation ID and
        // exact snapshot. It must not write a second version.
        if let original = history.first(where: { $0.operationID == operationID }) {
            guard original.backup == checked else { throw Stage1CloudBackupError.operationMismatch }
            return original
        }
        let previous = history.last?.version
        guard previous == expectedVersion else { throw Stage1CloudBackupError.conflict }
        let (next, overflow) = (previous ?? 0).addingReportingOverflow(1)
        guard !overflow else { throw Stage1CloudBackupError.conflict }
        let record = Stage1CloudBackupRecord(ownerID: session.ownerID, operationID: operationID, version: next, backup: checked)
        records[session.ownerID, default: []].append(record)
        return record
    }
}

// Monthly report model. All financial sums use exact integer cents;
// investment P/L and corrections do not change ordinary cashflow totals.
struct Stage1ReportAccount: Equatable {
    let name: String
    let type: String
    let balance: Int64
}
struct Stage1MonthlyReport: Equatable {
    let monthKey: String
    let income: Int64
    let expense: Int64
    let net: Int64
    let budget: Int64
    let totalAssets: Int64
    let investmentChange: Int64
    let accounts: [Stage1ReportAccount]
    let topTransactions: [Stage1Entry]
    var savingsRate: Double? { income > 0 ? Double(net) / Double(income) * 100 : nil }
    var expenseIncomeRatio: Double? { income > 0 ? Double(expense) / Double(income) * 100 : nil }
    var budgetUsed: Double? { budget > 0 ? Double(expense) / Double(budget) * 100 : nil }
    var insight: String {
        if income == 0 && expense > 0 { return "No income recorded, but expenses exist." }
        if budget > 0 && expense > budget { return "Spending exceeded the monthly budget." }
        if net < 0 { return "Net cash flow is negative this month." }
        if let savingsRate, savingsRate >= 20 { return "Healthy savings rate this month." }
        return "Financial performance is stable."
    }
}

extension Stage1Ledger {
    func monthlyReport(for month: Date) throws -> Stage1MonthlyReport {
        func add(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
            let (value, overflow) = lhs.addingReportingOverflow(rhs)
            guard !overflow else { throw Stage1Error.overflow }
            return value
        }
        let balances = try balances()
        let key = Self.budgetMonth(month)
        let selected = entries.filter { Self.budgetMonth($0.date) == key }
        var income: Int64 = 0, expense: Int64 = 0, pnl: Int64 = 0
        for entry in selected {
            switch entry.kind {
            case .income: income = try add(income, entry.minor)
            case .expense: expense = try add(expense, entry.minor)
            case .investment: pnl = try add(pnl, entry.minor)
            case .transfer, .adjustment: break
            }
        }
        let net = try add(income, -expense)
        var total: Int64 = 0, rows: [Stage1ReportAccount] = []
        for account in accounts {
            guard let value = balances[account.id] else { throw Stage1Error.corruptData }
            total = try add(total, value)
            rows.append(.init(name: account.name, type: account.type, balance: value))
        }
        let ordered = selected.sorted {
            if $0.minor.magnitude != $1.minor.magnitude { return $0.minor.magnitude > $1.minor.magnitude }
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
        return Stage1MonthlyReport(monthKey: key, income: income, expense: expense, net: net,
            budget: budgetMinor(for: month), totalAssets: total, investmentChange: pnl,
            accounts: rows, topTransactions: Array(ordered.prefix(20)))
    }
}
