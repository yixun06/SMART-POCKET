import SwiftUI
import UIKit
import Foundation

enum PocketPalette {
    static let ink = adaptive(0x0F172A, 0xF3F7FF)
    static let muted = adaptive(0x64748B, 0x9AA8BF)
    static let canvas = adaptive(0xF8FAFC, 0x09111F)
    static let card = adaptive(0xF8F6FC, 0x101A2B)
    static let line = adaptive(0xE2E8F0, 0x26354D)
    static let lavender = adaptive(0xDBE1FF, 0x25366A)
    static let blue = adaptive(0x33559A, 0x92B8FF)
    static let positive = adaptive(0x167653, 0x77D9A5)
    static let negative = adaptive(0xB94A53, 0xFF8990)
    static let greenTint = adaptive(0xDCFCE7, 0x17362B)
    static let pinkTint = adaptive(0xFCE7F3, 0x42223A)
    static let amberTint = adaptive(0xFEF3C7, 0x3C3020)
    static let heroStart = adaptive(0xEAF1FF, 0x1A2B4C)
    static let heroEnd = adaptive(0xF6ECFF, 0x322547)

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

enum PocketAccount: String, Codable, CaseIterable, Identifiable {
    case bank = "Maybank Savings"
    case cash = "Cash"
    case wallet = "Touch ’n Go eWallet"
    var id: Self { self }
    var icon: String {
        switch self {
        case .bank: "building.columns.fill"
        case .cash: "banknote.fill"
        case .wallet: "wallet.bifold.fill"
        }
    }
}

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case expense = "Expense", income = "Income", transfer = "Transfer", adjustment = "Adjustment", investment = "Investment P/L"
    var id: Self { self }
}

enum PocketCategory: String, Codable, CaseIterable, Identifiable {
    case bills = "Bills", education = "Education", food = "Food", gadget = "Gadget"
    case salary = "Salary", transit = "Transport", game = "Game", other = "Other"
    var id: Self { self }
    var icon: String {
        switch self {
        case .bills: "doc.text"
        case .education: "graduationcap"
        case .food: "fork.knife"
        case .gadget: "iphone"
        case .salary: "banknote"
        case .transit: "tram"
        case .game: "gamecontroller"
        case .other: "ellipsis"
        }
    }
    var tint: Color {
        switch self {
        case .education, .salary: PocketPalette.greenTint
        case .food, .transit: PocketPalette.amberTint
        case .game: PocketPalette.pinkTint
        default: PocketPalette.lavender
        }
    }
    var foreground: Color {
        switch self {
        case .education, .gadget: Color.cyan
        case .salary: PocketPalette.positive
        case .food: Color.orange
        case .game: Color.pink
        default: PocketPalette.blue
        }
    }
}

struct PocketEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minorUnits: Int
    var kind: EntryKind
    var account: UUID
    var target: UUID? = nil
    var category: PocketCategory? = nil
    var date = Date()
    var categoryID: UUID? = nil
    var categoryName: String? = nil
    var categoryIcon: String? = nil
    var signedAmount: Int { kind == .income ? minorUnits : (kind == .expense ? -minorUnits : 0) }

}
func ringgit(_ minorUnits: Int) -> String {
    let value = (Decimal(minorUnits.magnitude) / 100).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_MY")))
    return (minorUnits < 0 ? "− " : "") + "RM " + value
}

private struct Shortcut: Identifiable {
    var name: String
    var category: PocketCategory
    var amount: Int
    var kind: EntryKind
    var id: String { name }
    static let examples: [Self] = [
        .init(name: "Allowance", category: .education, amount: 100000, kind: .income),
        .init(name: "Salary", category: .salary, amount: 170000, kind: .income),
        .init(name: "Lunch", category: .food, amount: 1400, kind: .expense),
        .init(name: "Train", category: .transit, amount: 200, kind: .expense)
    ]
}

@main
struct SmartPocketApp: App {
    var body: some Scene {
        WindowGroup {
            PocketTabs().tint(PocketPalette.blue)
        }
    }
}

struct PocketTabs: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    enum Destination: String, Hashable { case home, accounts, add, stats, settings }
    enum Modal: Identifiable {
        case transaction(PocketEntry?)
        case shortcuts, operatingMode, previewInfo
        var id: String {
            switch self {
            case .transaction(let entry): entry?.id.uuidString ?? "new"
            case .shortcuts: "shortcuts"
            case .operatingMode: "mode"
            case .previewInfo: "preview"
            }
        }
    }
    @State private var ledger: Stage1Ledger?
    @State private var storageError: String?
    @AppStorage("smart-pocket-native-parity-lazy") private var legacyLazyMode = false
    private var lazyMode: Bool { ledger?.lazyMode ?? legacyLazyMode }
    @AppStorage("smart-pocket-native-parity-dark") private var isDark = false
    @AppStorage("smart-pocket-native-parity-budget") private var budgetMajor = 500.0
    @State private var selection = Destination.home
    private var tabSelection: Binding<Destination> {
        Binding(get: { selection }, set: { next in
            if next == .add {
                modal = .transaction(nil)
            } else {
                selection = next
            }
        })
    }
    @State private var modal: Modal?
    @State private var showingLedger = false
    @State private var ledgerEdit: PocketEntry?

    private var entries: [PocketEntry] {
        (ledger?.entries ?? []).compactMap { e in
            guard let kind = EntryKind(rawValue: e.kind.rawValue), let amount = Int(exactly: e.minor) else { return nil }
            let selected = ledger?.categories?.first(where: { $0.id == e.categoryID })
            return PocketEntry(id: e.id, title: e.title, minorUnits: amount, kind: kind, account: e.accountID, target: e.targetID, category: (selected?.name ?? e.category).flatMap(PocketCategory.init(rawValue:)), date: e.date, categoryID: selected?.id, categoryName: selected?.name ?? e.category, categoryIcon: selected?.icon)
        }
    }
    private var month: [PocketEntry] {
        entries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }
    }
    private var adjustedAccounts: [PocketSecondaryAccount] {
        guard let ledger, let balances = try? ledger.balances() else { return [] }
        return ledger.accounts.map { a in
            PocketSecondaryAccount(id: a.id, name: a.name, provider: a.provider, type: a.type, bucket: a.bucket, balance: Double(balances[a.id] ?? 0) / 100, liquid: a.liquid, currentMinor: balances[a.id], isPrimary: a.isPrimary == true)
        }
    }
    private var balance: Int {
        guard let ledger, let balances = try? ledger.balances() else { return 0 }
        return ledger.accounts.filter(\.liquid).reduce(0) { $0 + Int(balances[$1.id] ?? 0) }
    }
    private var accountsBinding: Binding<[PocketSecondaryAccount]> {
        Binding(get: { adjustedAccounts }, set: { next in
            guard var candidate = ledger, storageError == nil else { return }
            for item in next {
                if let index = candidate.accounts.firstIndex(where: { $0.id == item.id }) {
                    candidate.accounts[index].name = item.name
                    candidate.accounts[index].provider = item.provider
                    candidate.accounts[index].type = item.type
                    candidate.accounts[index].bucket = item.bucket
                    candidate.accounts[index].liquid = item.liquid
                    candidate.accounts[index].isPrimary = item.isPrimary
                } else {
                    guard let minor = item.enteredMinor else { storageError = "Invalid account balance."; return }
                    var added = Stage1Account(id: item.id, name: item.name, liquid: item.liquid, openingMinor: minor, provider: item.provider, type: item.type, bucket: item.bucket)
                    added.createdAt = Date()
                    added.isPrimary = item.isPrimary
                    candidate.accounts.append(added)
                }
            }
            if let changedID = changedPrimaryID(in: next, previous: ledger) {
                try? candidate.selectPrimary(changedID)
            }
            persist(candidate)
        })
    }
    private func changedPrimaryID(in items: [PocketSecondaryAccount], previous: Stage1Ledger?) -> UUID? {
        for item in items where item.isPrimary {
            guard let previous else { return item.id }
            guard let old = previous.accounts.first(where: { $0.id == item.id }) else { return item.id }
            if old.isPrimary != true || Stage1Ledger.tag(old.bucket) != Stage1Ledger.tag(item.bucket) {
                return item.id
            }
        }
        return nil
    }
    private var fallbackBinding: Binding<Bool> {
        Binding(get: { ledger?.allowSavingsFallback ?? false }, set: { value in
            guard var candidate = ledger, storageError == nil else { return }
            candidate.allowSavingsFallback = value
            persist(candidate)
        })
    }
    private var categoryBinding: Binding<[Stage1Category]> {
        Binding(get: { ledger?.categories ?? [] }, set: { _ in })
    }
    private func saveCategory(_ category: Stage1Category) -> String? {
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.saveCategory(category)
            persist(candidate)
            return storageError
        } catch Stage1Error.duplicateCategory { return "A category with this name and type already exists." }
        catch Stage1Error.categoryInUse { return "Reassign its transaction history before changing the category type." }
        catch { return "Unable to save this category." }
    }
    private func deleteCategory(_ id: UUID, replacement: UUID?) -> String? {
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.deleteCategory(id, reassignTo: replacement)
            persist(candidate)
            return storageError
        } catch Stage1Error.categoryInUse { return "This category has transactions. Choose a replacement of the same type." }
        catch { return "Unable to delete this category." }
    }
    private var ledgerDefaults: UserDefaults {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-stage1-test-suite"), index + 1 < args.count,
           let isolated = UserDefaults(suiteName: args[index + 1]) { return isolated }
        return .standard
    }
    private func persist(_ candidate: Stage1Ledger) {
        do { try Stage1Store(defaults: ledgerDefaults).save(candidate); ledger = candidate }
        catch { storageError = "Unable to save ledger. Your existing data has been preserved." }
    }
    private func switchMode(_ lazy: Bool) -> String? {
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.switchMode(lazy: lazy)
            try Stage1Store(defaults: ledgerDefaults).save(candidate)
            ledger = candidate
            return nil
        } catch {
            return "Unable to switch mode. Your existing data has been preserved."
        }
    }
    private var statsEntries: [PocketSecondaryEntry] {
        entries.filter { $0.kind == .income || $0.kind == .expense }.map { entry in
            .init(id: entry.id, date: entry.date, category: entry.categoryName ?? entry.category?.rawValue ?? "Other", amount: Double(entry.minorUnits) / 100, isIncome: entry.kind == .income)
        }
    }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab(value: Destination.home) {
                NavigationStack {
                    dashboard
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button(lazyMode ? "LAZY" : "DETAILED") { modal = .operatingMode }
                                    .font(.caption.weight(.bold))
                                    .accessibilityLabel("Operating mode")
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Preview information", systemImage: "rectangle.portrait.and.arrow.right") { modal = .previewInfo }
                                    .labelStyle(.iconOnly)
                            }
                        }
                }
            } label: { tabLabel("Home", selection == .home ? "house.fill" : "house") }
            Tab(value: Destination.accounts) {
                NavigationStack { PocketAccountsScreen(accounts: accountsBinding, lazyMode: lazyMode, onAdjust: adjustBalance, onInvestment: updateInvestment) }
            } label: { tabLabel("Accounts", selection == .accounts ? "wallet.bifold.fill" : "wallet.bifold") }
            Tab("Add", systemImage: "plus", value: Destination.add) { Color.clear }
            Tab(value: Destination.stats) {
                NavigationStack { PocketStatsScreen(entries: statsEntries, investmentEntries: (ledger?.entries ?? []).filter { $0.kind == .investment }, budget: budgetMajor, onBack: { selection = .home }) }
            } label: { tabLabel("Stats", selection == .stats ? "chart.pie.fill" : "chart.pie") }
            Tab(value: Destination.settings) {
                NavigationStack { PocketSettingsScreen(onDarkMode: { isDark = $0 }, mode: Binding(get: { lazyMode }, set: { _ in }), onMode: switchMode, onBudget: { budgetMajor = $0 }, onBack: { selection = .home }, savingsFallback: fallbackBinding, categories: categoryBinding, onCategorySave: saveCategory, onCategoryDelete: deleteCategory) }
            } label: { tabLabel("Settings", selection == .settings ? "gearshape.fill" : "gearshape") }
        }
        .onAppear {
            guard ledger == nil && storageError == nil else { return }
            do {
                let store = Stage1Store(defaults: ledgerDefaults)
                var state = try store.load()
                if state.categories == nil {
                    try state.initializeCategories()
                    try store.save(state)
                }
                ledger = state
            }
            catch { storageError = "Unable to load your ledger. Existing data has been preserved; saving is disabled." }
        }
        .safeAreaInset(edge: .top) {
            if let storageError { Text(storageError).font(.footnote).foregroundStyle(.white).padding(8).frame(maxWidth: .infinity).background(Color.red) }
        }
        .disabled(storageError != nil)
        .preferredColorScheme(isDark ? .dark : nil)
        .fullScreenCover(isPresented: $showingLedger) {
            NavigationStack {
                PocketLedger(entries: entries) { ledgerEdit = $0 }
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Back", systemImage: "chevron.left") { showingLedger = false }.labelStyle(.iconOnly)
                        }
                    }
            }
            .sheet(item: $ledgerEdit) { entry in
                PocketTransactionSheet(entry: entry, editing: true, lazyMode: lazyMode, accounts: ledger?.accounts ?? [], ledger: ledger, onSave: { saveEntry($0, lazy: false) })
            }
        }
        .sheet(item: $modal) { item in
            switch item {
            case .transaction(let existing):
                PocketTransactionSheet(entry: existing, editing: existing.map { entry in entries.contains(where: { $0.id == entry.id }) } ?? false, lazyMode: lazyMode, accounts: ledger?.accounts ?? [], ledger: ledger, onSave: { next in saveEntry(next, lazy: lazyMode && !entries.contains(where: { $0.id == next.id })) })
            case .shortcuts:
                NavigationStack {
                    List(Shortcut.examples) { shortcut in
                        Label(shortcut.name + " · " + ringgit(shortcut.amount), systemImage: shortcut.category.icon)
                    }.navigationTitle("Shortcuts")
                }
                .presentationDragIndicator(.visible)
            case .operatingMode:
                SecondaryModeEditor(lazy: Binding(get: { lazyMode }, set: { _ in }), onChange: switchMode)
                .presentationDragIndicator(.visible)
            case .previewInfo:
                NavigationStack {
                    List { Text("Offline design preview. Sample data stays on this device.") }
                        .navigationTitle("Smart Pocket")
                }
                .presentationDetents([.medium])
            }
        }
    }

    private func tabLabel(_ title: String, _ symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).environment(\.symbolVariants, .none)
        }
    }

    private func adjustBalance(_ accountID: UUID, _ target: Int64, _ note: String, _ date: Date) -> String? {
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.adjustBalance(id: UUID(), accountID: accountID, targetMinor: target, note: note, date: date)
            persist(candidate)
            return storageError
        } catch { return "Unable to adjust this balance. Check the account and amount." }
    }

    private func updateInvestment(_ accountID: UUID, _ target: Int64, _ note: String, _ date: Date) -> String? {
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.updateInvestment(id: UUID(), accountID: accountID, targetMinor: target, note: note, date: date)
            persist(candidate)
            return storageError
        } catch { return "Unable to update this investment. Check the account and amount." }
    }

    private func saveEntry(_ next: PocketEntry, lazy: Bool) -> String? {
        guard var candidate = ledger, storageError == nil, let kind = Stage1Kind(rawValue: next.kind.rawValue) else { return "Ledger is unavailable." }
        do {
            if lazy {
                try candidate.addLazy(id: next.id, minor: Int64(next.minorUnits), kind: kind, date: next.date, categoryID: next.categoryID, title: next.title)
            } else {
                let newEntry = Stage1Entry(id: next.id, title: next.title, minor: Int64(next.minorUnits), kind: kind, accountID: next.account, targetID: next.target, category: next.categoryName, date: next.date, categoryID: next.categoryID)
                try candidate.upsert(newEntry)
            }
            persist(candidate)
            return storageError
        } catch Stage1Error.insufficientFunds { return "Insufficient balance." }
        catch Stage1Error.missingAccount { return "No eligible account found for this transaction." }
        catch { return "This transaction could not be saved. Check the account and amount." }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 27) {
                VStack(alignment: .leading, spacing: 13) {
                    Text("Total Liquid Assets").font(.subheadline.weight(.medium)).foregroundStyle(PocketPalette.muted)
                    Text(ringgit(balance)).font(.system(.largeTitle, design: .default, weight: .bold)).monospacedDigit()
                        .accessibilityLabel("Total balance, " + ringgit(balance))
                    HStack(alignment: .top, spacing: 14) {
                        metric("Income", icon: "arrow.down", value: month.filter { $0.kind == .income }.reduce(0) { $0 + $1.minorUnits }, color: PocketPalette.positive, tint: PocketPalette.greenTint)
                        metric("Expense", icon: "arrow.up", value: month.filter { $0.kind == .expense }.reduce(0) { $0 + $1.minorUnits }, color: PocketPalette.negative, tint: PocketPalette.pinkTint)
                    }.padding(.top, 5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 23).padding(.vertical, 24)
                .background(LinearGradient(colors: [PocketPalette.heroStart, PocketPalette.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
                .shadow(color: .black.opacity(0.05), radius: 15, y: 8)

                VStack(alignment: .leading, spacing: 17) {
                    section("Quick Shortcuts", action: "Manage") { modal = .shortcuts }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 14) {
                        ForEach(Shortcut.examples) { shortcut in
                            Button {
                                modal = .transaction(PocketEntry(title: shortcut.name, minorUnits: shortcut.amount, kind: shortcut.kind, account: ledger?.eligibleAccounts.last?.id ?? UUID(), category: shortcut.category))
                            } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: shortcut.category.icon)
                                        .font(.system(size: 21, weight: .medium))
                                        .foregroundStyle(shortcut.category.foreground)
                                        .frame(width: 53, height: 53)
                                        .background(shortcut.category.tint, in: Circle())
                                    Text(shortcut.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                                    Text(ringgit(shortcut.amount)).font(.caption2).monospacedDigit().foregroundStyle(PocketPalette.muted).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.plain)
                                .accessibilityLabel("\(shortcut.name), \(ringgit(shortcut.amount))")
                                .accessibilityHint("Opens a transaction with this shortcut")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    section("Recent Transactions", action: "View All") { showingLedger = true }
                    VStack(spacing: 0) {
                        let recent = Array(entries.sorted { $0.date > $1.date }.prefix(5))
                        if recent.isEmpty {
                            ContentUnavailableView("No transactions yet", systemImage: "tray", description: Text("Add a transaction to see it here."))
                        }
                        ForEach(recent) { entry in
                            Button { if entry.kind != .adjustment && entry.kind != .investment { modal = .transaction(entry) } } label: { PocketLedgerRow(entry: entry) }.buttonStyle(PocketRowButtonStyle())
                            if entry.id != recent.last?.id { Divider().padding(.leading, 72) }
                        }
                    }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 18)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .background(PocketPalette.canvas)
        .foregroundStyle(PocketPalette.ink)
        .accessibilityIdentifier("pocket-dashboard")
    }

    private func section(_ title: String, action: String, onTap: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action, action: onTap).font(.subheadline.weight(.medium)).foregroundStyle(PocketPalette.blue).frame(minHeight: 44)
        }
    }

    private func metric(_ label: String, icon: String, value: Int, color: Color, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon).font(.caption.weight(.semibold))
                .foregroundStyle(color).padding(.vertical, 5).padding(.horizontal, 8)
                .background(tint.opacity(0.86), in: Capsule())
            Text(ringgit(value)).font(.subheadline.weight(.bold)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(ringgit(value))")
            .accessibilityIdentifier("dashboard.metric." + label)
    }
}

private struct PocketLedgerRow: View {
    let entry: PocketEntry
    var body: some View {
        HStack(spacing: 13) {
            let category = entry.category ?? .other
            Image(systemName: entry.kind == .transfer ? "arrow.left.arrow.right" : (entry.categoryIcon ?? category.icon))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(category.foreground).frame(width: 43, height: 43)
                .background(category.tint, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.kind == .adjustment ? "Adjustment" : entry.kind == .investment ? "Investment P/L" : entry.title).font(.subheadline.weight(.semibold))
                Text(((entry.kind == .adjustment || entry.kind == .investment) ? entry.title + " · " : "") + entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(.caption).foregroundStyle(PocketPalette.muted)
            }
            Spacer(minLength: 5)
            Text((entry.kind == .expense ? "− " : entry.kind == .income || ((entry.kind == .adjustment || entry.kind == .investment) && entry.minorUnits > 0) ? "+ " : "") + ringgit(entry.minorUnits))
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(entry.kind == .expense ? PocketPalette.negative : entry.kind == .income ? PocketPalette.positive : PocketPalette.blue)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct PocketRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.primary.opacity(0.08) : .clear)
    }
}

private struct PocketLedger: View {
    let entries: [PocketEntry]
    let onEdit: (PocketEntry) -> Void
    @State private var isMonth = true
    @State private var date = Date()
    @State private var selectedKind: EntryKind?
    @State private var showingDates = false
    private var visible: [PocketEntry] {
        entries.filter { entry in
            Calendar.current.isDate(entry.date, equalTo: date, toGranularity: isMonth ? .month : .day)
                && (selectedKind == nil || selectedKind == entry.kind)
        }.sorted { $0.date > $1.date }
    }
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                Picker("Period", selection: $isMonth) {
                    Text("Month").tag(true)
                    Text("Day").tag(false)
                }.pickerStyle(.segmented)
                GlassEffectContainer(spacing: 10) {
                    HStack {
                        Button {
                            showingDates = true
                        } label: {
                            Label(isMonth ? date.formatted(.dateTime.month(.abbreviated).year()) : date.formatted(.dateTime.day().month(.abbreviated).year()), systemImage: "calendar")
                        }.buttonStyle(.glass)
                        Spacer()
                        Menu {
                            Button("All Type") { selectedKind = nil }
                            ForEach(EntryKind.allCases) { type in
                                Button(type.rawValue) { selectedKind = type }
                            }
                        } label: {
                            Label(selectedKind?.rawValue ?? "All Type", systemImage: "line.3.horizontal.decrease")
                        }.buttonStyle(.glass)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(PocketPalette.canvas)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if visible.isEmpty {
                        ContentUnavailableView("No transactions", systemImage: "list.bullet.rectangle", description: Text("Try another period or transaction type."))
                    } else {
                        VStack(spacing: 0) {
                            ForEach(visible) { entry in
                                Button { if entry.kind != .adjustment && entry.kind != .investment { onEdit(entry) } } label: { PocketLedgerRow(entry: entry) }
                                    .buttonStyle(PocketRowButtonStyle())
                                if entry.id != visible.last?.id { Divider().padding(.leading, 72) }
                            }
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .background(PocketPalette.canvas)
        .navigationTitle("All Transactions")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingDates) {
            VStack(alignment: .leading) {
                DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical)
                Button("Done") { showingDates = false }.buttonStyle(.glassProminent)
            }.padding(22).presentationDetents([.medium, .large])
        }
    }
}

private struct PocketTransactionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private enum Field: Hashable { case amount, note }
    @FocusState private var focusedField: Field?
    @State private var kind: EntryKind
    @State private var selectedCategoryID: UUID?
    @State private var account: UUID
    @State private var target: UUID
    @State private var date: Date
    @State private var note: String
    @State private var amount: String
    @State private var showingCategories = false
    let lazyMode: Bool
    let entry: PocketEntry?
    let editing: Bool
    let accounts: [Stage1Account]
    let ledger: Stage1Ledger?
    @State private var saveError: String?
    let onSave: (PocketEntry) -> String?

    init(entry: PocketEntry?, editing: Bool, lazyMode: Bool, accounts: [Stage1Account], ledger: Stage1Ledger? = nil, onSave: @escaping (PocketEntry) -> String?) {
        self.entry = entry
        self.accounts = accounts
        self.ledger = ledger
        self.lazyMode = lazyMode
        self.editing = editing
        self.onSave = onSave
        self._kind = State(initialValue: entry?.kind ?? .expense)
        let initialKind = Stage1Kind(rawValue: (entry?.kind ?? .expense).rawValue)
        let choices = (ledger?.categories ?? []).filter { $0.kind == initialKind }
        let preferredName = entry?.categoryName ?? entry?.category?.rawValue ?? (initialKind == .income ? "Salary" : "Bills")
        self._selectedCategoryID = State(initialValue: choices.first(where: { $0.id == entry?.categoryID })?.id ?? choices.first(where: { $0.name == preferredName })?.id ?? choices.first?.id)
        self._account = State(initialValue: entry?.account ?? accounts.filter { $0.type.lowercased() != "investment" }.last?.id ?? UUID())
        self._target = State(initialValue: entry?.target ?? accounts.first?.id ?? UUID())
        self._date = State(initialValue: entry?.date ?? .now)
        self._note = State(initialValue: entry?.title ?? "")
        self._amount = State(initialValue: entry.map { (Decimal($0.minorUnits) / 100).description } ?? "")
    }

    private var cents: Int? {
        guard let value = Stage1Ledger.parseMinor(amount.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
        return Int(exactly: value)
    }
    private var usesSavingsFallback: Bool {
        guard kind == .expense, let cents, var preview = ledger else { return false }
        do { try preview.addLazy(id: UUID(), minor: Int64(cents), kind: .expense, date: date, categoryID: selectedCategoryID) }
        catch { return false }
        guard let splits = preview.entries.last?.splits else { return false }
        for split in splits {
            for account in preview.accounts where account.id == split.accountID {
                if Stage1Ledger.tag(account.bucket) == "savings" { return true }
            }
        }
        return false
    }
    private var availableCategories: [Stage1Category] {
        (ledger?.categories ?? []).filter { $0.kind.rawValue == kind.rawValue }
    }
    private var selectedCategory: Stage1Category? { availableCategories.first(where: { $0.id == selectedCategoryID }) }
    private var kinds: [Stage1Category] {
        let names = kind == .income ? ["Salary", "Business", "Other"] : ["Bills", "Education", "Food", "Shopping"]
        let preferred = names.compactMap { name in availableCategories.first(where: { $0.name == name }) }
        var visible = preferred
        if let selectedCategory, !visible.contains(where: { $0.id == selectedCategory.id }) { visible.append(selectedCategory) }
        return visible.isEmpty ? Array(availableCategories.prefix(4)) : visible
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                if lazyMode && !editing {
                    VStack(alignment: .leading) {
                        quickEntry
                        if usesSavingsFallback {
                            Label("Savings fallback will be used.", systemImage: "exclamationmark.triangle")
                                .font(.footnote).padding(.horizontal, 18)
                        }
                    }
                } else {
                VStack(alignment: .leading, spacing: 26) {
                    Picker("Transaction type", selection: $kind) {
                        ForEach(EntryKind.allCases.filter { $0 != .adjustment && $0 != .investment }) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    VStack(alignment: .leading, spacing: 10) {
                        caption("AMOUNT")
                        HStack(spacing: 7) {
                            Text("RM").foregroundStyle(PocketPalette.ink)
                            TextField("0.00", text: $amount)
                                .keyboardType(.decimalPad)
                                .focused($focusedField, equals: .amount)
                                .accessibilityLabel("Amount (MYR)")
                        }.font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                    }.padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    if kind != .transfer {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                caption("CATEGORY")
                                Spacer()
                                Button("Manage") { showingCategories = true }.font(.subheadline)
                                    .accessibilityIdentifier("transaction.category.manage")
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 12) {
                                ForEach(kinds) { value in
                                    Button {
                                        selectedCategoryID = value.id
                                    } label: {
                                        let selected = selectedCategoryID == value.id
                                        let palette = PocketCategory(rawValue: value.name) ?? .other
                                        VStack(spacing: 7) {
                                            Image(systemName: value.icon).font(.system(size: 21)).foregroundStyle(palette.foreground)
                                                .frame(width: 52, height: 52)
                                                .background(selected ? palette.tint : PocketPalette.card, in: RoundedRectangle(cornerRadius: 16))
                                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? PocketPalette.blue : PocketPalette.line, lineWidth: 1) }
                                            Text(value.name).font(.caption.weight(.medium)).foregroundStyle(.primary)
                                        }.frame(maxWidth: .infinity)
                                    }.buttonStyle(.plain)
                                    .accessibilityAddTraits(selectedCategoryID == value.id ? .isSelected : [])
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption(kind == .income ? "DESTINATION ACCOUNT" : "SOURCE ACCOUNT")
                        accountMenu(selection: $account, name: "Account")
                        if kind == .transfer {
                            caption("DESTINATION ACCOUNT")
                            accountMenu(selection: $target, name: "Destination")
                        } else if kind == .expense {
                            Text("Investment accounts cannot be used for expense.").font(.caption).foregroundStyle(PocketPalette.muted)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        caption("NOTE")
                        TextField("What's this for?", text: $note, axis: .vertical)
                            .focused($focusedField, equals: .note)
                            .accessibilityLabel("Description")
                            .lineLimit(1...3)
                            .padding(14)
                            .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 13))
                            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(PocketPalette.line, lineWidth: 1) }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                }.padding(18)
                }
            }
            .alert("Unable to save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(saveError ?? "") }
            .scrollDismissesKeyboard(.interactively)
            .background(PocketPalette.canvas)
            .navigationTitle(editing ? "Edit Transaction" : "New Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focusedField = nil }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if focusedField == nil {
                Button {
                    guard let cents, kind != .transfer || account != target else { return }
                    let label = note.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard kind == .transfer || selectedCategory != nil else { return }
                    let selected = kind == .transfer ? nil : selectedCategory
                    let next = PocketEntry(id: entry?.id ?? UUID(), title: label.isEmpty ? (kind == .transfer ? "Transfer" : (selected?.name ?? "Other")) : label, minorUnits: cents, kind: kind, account: account, target: kind == .transfer ? target : nil, category: selected.flatMap { PocketCategory(rawValue: $0.name) }, date: date, categoryID: selected?.id, categoryName: selected?.name, categoryIcon: selected?.icon)
                    if let error = onSave(next) { saveError = error } else { dismiss() }
                } label: {
                    Text(lazyMode && !editing ? "Add " + kind.rawValue : "Save Transaction").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(cents == nil || (kind == .transfer && account == target) || (kind != .transfer && selectedCategory == nil))
                .padding(.horizontal, 18).padding(.vertical, 12)
                }
            }
            .sheet(isPresented: $showingCategories) {
                NavigationStack {
                    List(availableCategories) { option in
                        Button {
                            selectedCategoryID = option.id
                            showingCategories = false
                        } label: { Label(option.name, systemImage: option.icon) }
                            .accessibilityIdentifier("transaction.category.option." + option.name)
                    }.navigationTitle("Categories")
                }.presentationDragIndicator(.visible)
            }
            .onChange(of: kind) { _, value in
                if selectedCategory == nil {
                    let preferred = value == .income ? "Salary" : "Bills"
                    selectedCategoryID = availableCategories.first(where: { $0.name == preferred })?.id ?? availableCategories.first?.id
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var quickEntry: some View {
        VStack(spacing: 24) {
            Picker("Quick transaction type", selection: $kind) {
                Text("Expense").tag(EntryKind.expense)
                Text("Income").tag(EntryKind.income)
            }.pickerStyle(.segmented)
            Text("RM " + (amount.isEmpty ? "0.00" : amount))
                .font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                .accessibilityLabel("Amount (MYR)")
                .frame(maxWidth: .infinity).padding(.vertical, 18)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    ForEach([5, 10, 20], id: \.self) { preset in
                        Button("RM \(preset)") { amount = String(preset) }.buttonStyle(.glass)
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(["1","2","3","4","5","6","7","8","9",".","0","delete"], id: \.self) { key in
                    Button {
                        if key == "delete" {
                            if !amount.isEmpty { amount.removeLast() }
                        } else if key == "." {
                            if !amount.contains(".") { amount = amount.isEmpty ? "0." : amount + "." }
                        } else if amount.count < 10, (amount.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0) < 2 {
                            amount.append(key)
                        }
                    } label: {
                        Group {
                            if key == "delete" { Image(systemName: "delete.left") }
                            else { Text(key).monospacedDigit() }
                        }.font(.title3.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain).accessibilityLabel(key == "delete" ? "Delete digit" : key)
                }
            }
            Button { showingCategories = true } label: {
                Label(selectedCategory?.name ?? "Select category", systemImage: selectedCategory?.icon ?? "tag")
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.glass).accessibilityIdentifier("transaction.category.manage")
            Text(kind == .income ? "Income goes to Savings" : "Expenses use Daily Use accounts")
                .font(.footnote).foregroundStyle(PocketPalette.muted)
        }.padding(22)
    }

    private func accountMenu(selection: Binding<UUID>, name: String) -> some View {
        Menu {
            Picker(name, selection: selection) {
                ForEach(name == "Destination" ? accounts : accounts.filter { $0.type.lowercased() != "investment" }) { option in
                    Text(option.name)
                        .accessibilityIdentifier("transaction.account.option." + name + "." + option.id.uuidString)
                        .tag(option.id)
                }
            }
        } label: {
            HStack {
                Label(accounts.first(where: { $0.id == selection.wrappedValue })?.name ?? "Select account", systemImage: "wallet.bifold.fill")
                Spacer()
                Image(systemName: "chevron.down")
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("transaction.account." + name)
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }
}
