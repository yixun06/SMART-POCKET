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
    case expense = "Expense", income = "Income", transfer = "Transfer"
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
    var account: PocketAccount
    var target: PocketAccount? = nil
    var category: PocketCategory? = nil
    var date = Date()
    var signedAmount: Int { kind == .income ? minorUnits : (kind == .expense ? -minorUnits : 0) }
    func impact(on account: PocketAccount) -> Int {
        if kind == .transfer { return self.account == account ? -minorUnits : (target == account ? minorUnits : 0) }
        return self.account == account ? signedAmount : 0
    }
    static let samples: [Self] = [
        .init(title: "Groceries", minorUnits: 2570, kind: .expense, account: .wallet, category: .food, date: Date().addingTimeInterval(-5400)),
        .init(title: "Train ride", minorUnits: 200, kind: .expense, account: .wallet, category: .transit, date: Date().addingTimeInterval(-87000)),
        .init(title: "Lunch", minorUnits: 1150, kind: .expense, account: .cash, category: .food, date: Date().addingTimeInterval(-173400)),
        .init(title: "Freelance", minorUnits: 12000, kind: .income, account: .bank, category: .salary, date: Date().addingTimeInterval(-260000))
    ]
}
func ringgit(_ minorUnits: Int) -> String {
    let value = (Decimal(abs(minorUnits)) / 100).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_MY")))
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
    @AppStorage("smart-pocket-native-parity-ledger-v1") private var saved = Data()
    @AppStorage("smart-pocket-native-parity-lazy") private var lazyMode = false
    @AppStorage("smart-pocket-native-parity-dark") private var isDark = false
    @AppStorage("smart-pocket-native-parity-budget") private var budgetMajor = 500.0
    @State private var baseAccounts: [PocketSecondaryAccount] = [
        .init(name: PocketAccount.bank.rawValue, provider: "Maybank", type: "Bank", bucket: "Savings", balance: 4300),
        .init(name: PocketAccount.cash.rawValue, provider: "Cash", type: "Cash", bucket: "Daily Use", balance: 240),
        .init(name: PocketAccount.wallet.rawValue, provider: "Touch ’n Go", type: "Ewallet", bucket: "Daily Use", balance: 930)
    ]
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
        guard !saved.isEmpty else { return PocketEntry.samples }
        return (try? JSONDecoder().decode([PocketEntry].self, from: saved)) ?? []
    }
    private var month: [PocketEntry] {
        entries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }
    }
    private var balance: Int {
        adjustedAccounts.filter(\.liquid).reduce(0) { $0 + Int(($1.balance * 100).rounded()) }
    }
    private var adjustedAccounts: [PocketSecondaryAccount] {
        baseAccounts.map { source in
            var result = source
            if let account = PocketAccount(rawValue: source.name) {
                result.balance += Double(entries.reduce(0) { $0 + $1.impact(on: account) }) / 100
            }
            return result
        }
    }
    private var accountsBinding: Binding<[PocketSecondaryAccount]> {
        Binding(get: { adjustedAccounts }, set: { next in
            baseAccounts = next.map { source in
                var result = source
                if let account = PocketAccount(rawValue: source.name) {
                    result.balance -= Double(entries.reduce(0) { $0 + $1.impact(on: account) }) / 100
                }
                return result
            }
        })
    }
    private var statsEntries: [PocketSecondaryEntry] {
        entries.filter { $0.kind != .transfer }.map { entry in
            .init(id: entry.id, date: entry.date, category: entry.category?.rawValue ?? "Other", amount: Double(entry.minorUnits) / 100, isIncome: entry.kind == .income)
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
                NavigationStack { PocketAccountsScreen(accounts: accountsBinding, lazyMode: lazyMode) }
            } label: { tabLabel("Accounts", selection == .accounts ? "wallet.bifold.fill" : "wallet.bifold") }
            Tab("Add", systemImage: "plus", value: Destination.add) { Color.clear }
            Tab(value: Destination.stats) {
                NavigationStack { PocketStatsScreen(entries: statsEntries, budget: budgetMajor, onBack: { selection = .home }) }
            } label: { tabLabel("Stats", selection == .stats ? "chart.pie.fill" : "chart.pie") }
            Tab(value: Destination.settings) {
                NavigationStack { PocketSettingsScreen(onDarkMode: { isDark = $0 }, onMode: { lazyMode = $0 }, onBudget: { budgetMajor = $0 }, onBack: { selection = .home }) }
            } label: { tabLabel("Settings", selection == .settings ? "gearshape.fill" : "gearshape") }
        }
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
                PocketTransactionSheet(entry: entry, editing: true, lazyMode: lazyMode, onSave: saveEntry)
            }
        }
        .sheet(item: $modal) { item in
            switch item {
            case .transaction(let existing):
                PocketTransactionSheet(entry: existing, editing: existing.map { entry in entries.contains(where: { $0.id == entry.id }) } ?? false, lazyMode: lazyMode, onSave: saveEntry)
            case .shortcuts:
                NavigationStack {
                    List(Shortcut.examples) { shortcut in
                        Label(shortcut.name + " · " + ringgit(shortcut.amount), systemImage: shortcut.category.icon)
                    }.navigationTitle("Shortcuts")
                }
                .presentationDragIndicator(.visible)
            case .operatingMode:
                NavigationStack {
                    Form {
                        Section("Choose how you enter transactions") {
                            Toggle("Lazy Mode", isOn: $lazyMode)
                            Text("Detailed shows all fields. Lazy keeps the quick-entry fields up front.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }.navigationTitle("Operating Mode")
                }
                .presentationDetents([.medium])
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

    private func saveEntry(_ next: PocketEntry) {
        var result = entries.filter { $0.id != next.id }
        result.append(next)
        if let bytes = try? JSONEncoder().encode(result) { saved = bytes }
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
                                modal = .transaction(PocketEntry(title: shortcut.name, minorUnits: shortcut.amount, kind: shortcut.kind, account: .wallet, category: shortcut.category))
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
                            Button { modal = .transaction(entry) } label: { PocketLedgerRow(entry: entry) }.buttonStyle(PocketRowButtonStyle())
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
    }
}

private struct PocketLedgerRow: View {
    let entry: PocketEntry
    var body: some View {
        HStack(spacing: 13) {
            let category = entry.category ?? .other
            Image(systemName: entry.kind == .transfer ? "arrow.left.arrow.right" : category.icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(category.foreground).frame(width: 43, height: 43)
                .background(category.tint, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.subheadline.weight(.semibold))
                Text(entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    .font(.caption).foregroundStyle(PocketPalette.muted)
            }
            Spacer(minLength: 5)
            Text((entry.kind == .expense ? "− " : entry.kind == .income ? "+ " : "") + ringgit(entry.minorUnits))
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
                                Button { onEdit(entry) } label: { PocketLedgerRow(entry: entry) }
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
    @State private var category: PocketCategory
    @State private var account: PocketAccount
    @State private var target: PocketAccount
    @State private var date: Date
    @State private var note: String
    @State private var amount: String
    @State private var showingCategories = false
    let lazyMode: Bool
    let entry: PocketEntry?
    let editing: Bool
    let onSave: (PocketEntry) -> Void

    init(entry: PocketEntry?, editing: Bool, lazyMode: Bool, onSave: @escaping (PocketEntry) -> Void) {
        self.entry = entry
        self.lazyMode = lazyMode
        self.editing = editing
        self.onSave = onSave
        self._kind = State(initialValue: entry?.kind ?? .expense)
        self._category = State(initialValue: entry?.category ?? .bills)
        self._account = State(initialValue: entry?.account ?? .wallet)
        self._target = State(initialValue: entry?.target ?? .bank)
        self._date = State(initialValue: entry?.date ?? .now)
        self._note = State(initialValue: entry?.title ?? "")
        self._amount = State(initialValue: entry.map { (Decimal($0.minorUnits) / 100).description } ?? "")
    }

    private var cents: Int? {
        let number = amount.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard number.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return NSDecimalNumber(decimal: value * 100).intValue
    }
    private var kinds: [PocketCategory] {
        kind == .income ? [.salary, .education, .other] : [.bills, .education, .food, .gadget]
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                if lazyMode && !editing {
                    quickEntry
                } else {
                VStack(alignment: .leading, spacing: 26) {
                    Picker("Transaction type", selection: $kind) {
                        ForEach(EntryKind.allCases) { Text($0.rawValue).tag($0) }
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
                                ForEach(kinds, id: \.self) { value in
                                    Button {
                                        category = value
                                    } label: {
                                        let selected = category == value
                                        VStack(spacing: 7) {
                                            Image(systemName: value.icon).font(.system(size: 21)).foregroundStyle(value.foreground)
                                                .frame(width: 52, height: 52)
                                                .background(selected ? value.tint : PocketPalette.card, in: RoundedRectangle(cornerRadius: 16))
                                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? PocketPalette.blue : PocketPalette.line, lineWidth: 1) }
                                            Text(value.rawValue).font(.caption.weight(.medium)).foregroundStyle(.primary)
                                        }.frame(maxWidth: .infinity)
                                    }.buttonStyle(.plain)
                                    .accessibilityAddTraits(category == value ? .isSelected : [])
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
                    let next = PocketEntry(id: entry?.id ?? UUID(), title: label.isEmpty ? (kind == .transfer ? "Transfer" : category.rawValue) : label, minorUnits: cents, kind: kind, account: account, target: kind == .transfer ? target : nil, category: kind == .transfer ? nil : category, date: date)
                    onSave(next)
                    dismiss()
                } label: {
                    Text(lazyMode && !editing ? "Add " + kind.rawValue : "Save Transaction").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(cents == nil || (kind == .transfer && account == target))
                .padding(.horizontal, 18).padding(.vertical, 12)
                }
            }
            .sheet(isPresented: $showingCategories) {
                NavigationStack {
                    List(PocketCategory.allCases) { option in
                        Button {
                            category = option
                            showingCategories = false
                        } label: { Label(option.rawValue, systemImage: option.icon) }
                            .accessibilityIdentifier("transaction.category.option." + option.rawValue)
                    }.navigationTitle("Categories")
                }.presentationDragIndicator(.visible)
            }
            .onChange(of: kind) { _, value in
                if value == .income, !kinds.contains(category) { category = .salary }
                if value == .expense, !kinds.contains(category) { category = .bills }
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
            Text("Local preview · " + account.rawValue)
                .font(.footnote).foregroundStyle(PocketPalette.muted)
        }.padding(22)
    }

    private func accountMenu(selection: Binding<PocketAccount>, name: String) -> some View {
        Menu {
            Picker(name, selection: selection) { ForEach(PocketAccount.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
        } label: {
            HStack {
                Label(selection.wrappedValue.rawValue, systemImage: selection.wrappedValue.icon)
                Spacer()
                Image(systemName: "chevron.down")
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.glass).controlSize(.large)
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }
}
