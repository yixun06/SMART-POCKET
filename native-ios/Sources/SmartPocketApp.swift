import SwiftUI
import UIKit
import Foundation

enum PocketAccount: String, Codable, CaseIterable, Identifiable {
    case bank = "Savings", cash = "Cash", wallet = "E-wallet"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .bank: "building.columns"
        case .cash: "banknote"
        case .wallet: "wallet.bifold"
        }
    }
}

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case expense = "Expense", income = "Income"
    var id: String { rawValue }
}

struct PocketEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minorUnits: Int
    var kind: EntryKind
    var account: PocketAccount
    var date = Date()
    var signedAmount: Int { kind == .income ? minorUnits : -minorUnits }

    static let samples: [Self] = [
        .init(title: "Starting balance", minorUnits: 240000, kind: .income, account: .bank),
        .init(title: "Starting cash", minorUnits: 12000, kind: .income, account: .cash),
        .init(title: "Groceries", minorUnits: 8730, kind: .expense, account: .bank),
        .init(title: "Lunch", minorUnits: 1850, kind: .expense, account: .cash)
    ]
}

func ringgit(_ minorUnits: Int) -> String {
    (Decimal(minorUnits) / 100).formatted(.currency(code: "MYR").locale(Locale(identifier: "en_MY")))
}

@main
struct SmartPocketApp: App {
    var body: some Scene {
        WindowGroup {
            PocketTabs()
                .tint(Color.teal)
        }
    }
}

struct PocketTabs: View {
    @AppStorage("smart-pocket-native-preview-ledger-v1") private var saved = Data()
    @State private var showingEntry = false
    private let spendingLimit = 80000

    private var entries: [PocketEntry] {
        guard !saved.isEmpty else { return PocketEntry.samples }
        return (try? JSONDecoder().decode([PocketEntry].self, from: saved)) ?? []
    }

    private var monthEntries: [PocketEntry] {
        entries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }
    }

    private var spent: Int {
        monthEntries.filter { $0.kind == .expense }.reduce(0) { $0 + $1.minorUnits }
    }

    var body: some View {
        TabView {
            NavigationStack {
                overview
                    .navigationTitle("Smart Pocket")
                    .toolbar { newEntryButton }
            }
            .tabItem { Label("Overview", systemImage: "rectangle.grid.2x2") }

            NavigationStack {
                List {
                    if entries.isEmpty {
                        ContentUnavailableView("No transactions", systemImage: "list.bullet.rectangle")
                    } else {
                        ForEach(entries.sorted { $0.date > $1.date }) { entry in
                            EntryRow(entry: entry)
                        }
                    }
                }
                .navigationTitle("Transactions")
                .toolbar { newEntryButton }
            }
            .tabItem { Label("Activity", systemImage: "list.bullet.rectangle") }

            NavigationStack {
                List(PocketAccount.allCases) { account in
                    LabeledContent {
                        Text(ringgit(entries.filter { $0.account == account }.reduce(0) { $0 + $1.signedAmount }))
                            .monospacedDigit()
                    } label: {
                        Label(account.rawValue, systemImage: account.icon)
                    }
                }
                .navigationTitle("Accounts")
            }
            .tabItem { Label("Accounts", systemImage: "creditcard") }

            NavigationStack {
                List {
                    Section("This month") {
                        LabeledContent("Spent", value: ringgit(spent))
                        LabeledContent("Demo spending limit", value: ringgit(spendingLimit))
                        ProgressView(value: Double(min(spent, spendingLimit)), total: Double(spendingLimit))
                            .accessibilityLabel("Monthly budget used")
                        LabeledContent("Remaining", value: ringgit(max(0, spendingLimit - spent)))
                    }
                    Section("About this preview") {
                        Text("Sample data and entries stay on this device. No Firebase connection.")
                    }
                }
                .navigationTitle("Budget")
            }
            .tabItem { Label("Budget", systemImage: "chart.bar") }
        }
        .sheet(isPresented: $showingEntry) {
            NewEntryView { entry in
                if let encoded = try? JSONEncoder().encode([entry] + entries) {
                    saved = encoded
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var newEntryButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button("Add transaction", systemImage: "plus") { showingEntry = true }
                .labelStyle(.iconOnly)
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Total balance")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(ringgit(entries.reduce(0) { $0 + $1.signedAmount }))
                        .font(.largeTitle.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityLabel("Total balance, " + ringgit(entries.reduce(0) { $0 + $1.signedAmount }))
                    Text("Offline preview · MYR")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
                .background(Color.teal.opacity(0.11), in: RoundedRectangle(cornerRadius: 28))

                GlassEffectContainer(spacing: 20) {
                    Button("New transaction", systemImage: "plus") { showingEntry = true }
                        .buttonStyle(.glassProminent)
                        .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Recent activity").font(.title3.bold())
                    ForEach(entries.sorted { $0.date > $1.date }.prefix(4)) { entry in
                        EntryRow(entry: entry)
                        Divider()
                    }
                }
            }
            .frame(maxWidth: 560)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

struct EntryRow: View {
    let entry: PocketEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind == .income ? "arrow.down.left" : "arrow.up.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(entry.kind == .income ? Color.teal : Color.primary)
                .frame(width: 34, height: 34)
                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.subheadline.weight(.semibold))
                Text(entry.account.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Text(ringgit(entry.signedAmount))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct NewEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var amount = ""
    @State private var kind = EntryKind.expense
    @State private var account = PocketAccount.bank

    let onSave: (PocketEntry) -> Void

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cents: Int? {
        let normalized = amount.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        return NSDecimalNumber(decimal: value * 100).intValue
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Details") {
                    TextField("Description", text: $title)
                    TextField("Amount (MYR)", text: $amount)
                        .keyboardType(.decimalPad)
                    Picker("Type", selection: $kind) {
                        ForEach(EntryKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Account", selection: $account) {
                        ForEach(PocketAccount.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            .navigationTitle("New transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let cents, !cleanTitle.isEmpty else { return }
                        onSave(PocketEntry(title: cleanTitle, minorUnits: cents, kind: kind, account: account))
                        dismiss()
                    }
                    .disabled(cents == nil || cleanTitle.isEmpty)
                }
            }
        }
    }
}
