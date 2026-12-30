import SwiftUI
import UIKit
import Foundation
#if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE && canImport(GoogleSignInSwift)
import GoogleSignInSwift
#endif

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

enum PocketAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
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
        case .education, .gadget: PocketPalette.adaptive(0x0E7490, 0x67D5EA)
        case .salary: PocketPalette.positive
        case .food: PocketPalette.adaptive(0xA34A0A, 0xFFBB76)
        case .game: PocketPalette.adaptive(0xAA245B, 0xFF9FC8)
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
    var categoryIconPNG: Data? = nil
    var signedAmount: Int { kind == .income ? minorUnits : (kind == .expense ? -minorUnits : 0) }

}
func ringgit(_ minorUnits: Int) -> String {
    let value = (Decimal(minorUnits.magnitude) / 100).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "en_MY")))
    return (minorUnits < 0 ? "− " : "") + "RM " + value
}

@main
struct SmartPocketApp: App {
    @AppStorage("smart-pocket-appearance") private var appearance = PocketAppearance.system
    var body: some Scene {
        WindowGroup {
            Group {
                #if SMART_POCKET_PERSONAL_IOS
                PersonalPocketRoot()
                #else
                PocketTabs()
                #endif
            }
            .tint(PocketPalette.blue)
            .preferredColorScheme(appearance.scheme)
            #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
            .onOpenURL { GoogleDeviceAcceptanceConfiguration.handle($0) }
            #endif
        }
    }
}

#if SMART_POCKET_PERSONAL_IOS
@MainActor
private struct PersonalPocketRoot: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var source: FirebaseFlutterBackupSource?
    @State private var store: Stage1PersonalStore?
    @State private var snapshot: Stage1PersonalSnapshot?
    @State private var uid: String?
    @State private var preview: FlutterCloudBackupPreview?
    @State private var notice: String?
    @State private var busy = false
    @State private var confirming = false
    @State private var showingLiveLedger = false
    @StateObject private var unified=UnifiedPocketCoordinator()

    var body: some View {
        Group {
            if unified.selected,let source,let uid,source.currentUID==uid {
                PocketTabs(personalStore:store,initialPersonalSnapshot:snapshot,verifiedPersonalUID:{source.currentUID},
                           onPersonalSignOut:signOut,onOpenLiveLedger:nil,unified:unified).id(uid+"-shared")
            } else if let source, let store, let snapshot, source.currentUID == snapshot.ownerUID {
                PocketTabs(personalStore: store, initialPersonalSnapshot: snapshot,
                           verifiedPersonalUID: { source.currentUID }, onPersonalSignOut: signOut,
                           onOpenLiveLedger: { showingLiveLedger = true })
                    .id(snapshot.ownerUID)
            } else {
                NavigationStack {
                    Form {
                        Section {
                            #if SMART_POCKET_NATIVE_DO_UAT_ONLY
                            Text("Independent Smart Pocket UAT. Sign in with your approved Google account to access synthetic test records only. Your real ledger is not connected.")
                            #else
                            Text("Sign in with your existing Google account to access your private Smart Pocket ledger. Shared sync requires verification.")
                            #endif
                            if uid == nil {
                                #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE && canImport(GoogleSignInSwift)
                                GoogleSignInButton(scheme: .light, style: .wide, action: signIn)
                                    .frame(minHeight:48)
                                    .accessibilityIdentifier("pocket.google.signin")
                                #else
                                Button("Sign in with Google", action: signIn)
                                #endif
                            } else {
                                Button("Open live Flutter ledger") { showingLiveLedger = true }
                                Button("Preview latest Flutter backup", action: loadPreview)
                                Button("Sign out", role: .destructive, action: signOut)
                            }
                        }
                        if let preview {
                            Section("Review your backup") {
                                LabeledContent("Accounts", value: String(preview.summary.accountCount))
                                LabeledContent("Transactions", value: String(preview.summary.transactionCount))
                                LabeledContent("Total balance", value: ringgit(Int(preview.summary.totalMinor)))
                                LabeledContent("Exported", value: preview.summary.exportedAt.formatted(date: .abbreviated, time: .shortened))
                                Button("Import into this device") { confirming = true }
                            }
                        }
                        if busy { ProgressView() }
                        if let notice { Text(notice).font(.footnote) }
                    }
                    .disabled(busy)
                    .navigationTitle("Smart Pocket")
                    .alert("Import this reviewed backup?", isPresented: $confirming) {
                        Button("Import") { importBackup() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This creates your native personal ledger once. Flutter data stays unchanged. Check the backup date before importing.")
                    }
                }
            }
        }
        #if SMART_POCKET_NATIVE_DO_UAT_ONLY
        .safeAreaInset(edge:.top) {
            Text("SYNTHETIC UAT · NOT YOUR REAL LEDGER").font(.caption.bold()).foregroundStyle(PocketPalette.negative).padding(5)
        }
        #endif
        .overlay {
            if scenePhase != .active { Color(uiColor: .systemBackground).ignoresSafeArea().accessibilityHidden(true) }
        }
        .sheet(isPresented: $showingLiveLedger) {
            if let source, let uid, source.currentUID == uid {
                LiveFlutterLedgerView(source: source, ownerUID: uid)
            } else { ContentUnavailableView("Sign in again", systemImage: "lock") }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, let uid, source?.currentUID != uid { signOut() }
        }
    }

    private func signIn() {
        guard !busy else { return }
        busy = true; notice = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let adapter = try FirebaseFlutterBackupSource.open()
                source = adapter
                let verified = try await adapter.signInGoogleForDeviceAcceptance()
                guard adapter.currentUID == verified else { throw FlutterCloudBackupError.sessionChanged }
                let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let personalStore = Stage1PersonalStore(fileURL: directory.appendingPathComponent("SmartPocketPersonal", isDirectory: true).appendingPathComponent("ledger.json"), expectedOwnerUID: verified)
                #if SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
                if adapter.hostedUnifiedSelectionRequested {
                    uid=verified;store=personalStore;snapshot=nil
                    if adapter.hostedUnifiedSelectionApproved {
                        await unified.start(source:adapter,uid:verified,directory:directory)
                    }else{unified.markConfigurationBlocked()}
                    return
                }
                #endif
                let existing = try personalStore.load(verifiedUID: adapter.currentUID)
                uid = verified; store = personalStore; snapshot = existing
                if existing == nil { notice = "No local personal ledger yet. Review your latest Flutter backup." }
            } catch {
                signOut()
                notice = "Unable to verify your account or read the protected ledger. Existing data has not been changed."
            }
        }
    }

    private func loadPreview() {
        guard !busy, snapshot == nil, let source, let uid, source.currentUID == uid else { return }
        preview = nil; notice = nil; busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                preview = try await FlutterCloudBackupPreview.load(from: source, for: uid, sourceTimeZone: .current)
                if preview == nil { notice = "No cloud backup was found." }
            } catch { notice = "Unable to review the backup. No financial data was changed." }
        }
    }

    private func importBackup() {
        guard let preview, let source, let uid, let store, snapshot == nil,
              source.currentUID == uid, preview.ownerUID == uid else { return }
        do {
            snapshot = try store.initializeFromFlutter(preview.backup, verifiedUID: source.currentUID)
            self.preview = nil; notice = nil
        } catch { notice = "Import blocked. Existing data has been preserved." }
    }

    private func signOut() {
        // Lock the visible ledger even if the provider sign-out reports failure.
        showingLiveLedger = false
        unified.reset()
        snapshot = nil; preview = nil; uid = nil; store = nil; confirming = false
        do { try source?.signOut(); notice = nil }
        catch { notice = "Ledger locked. Google sign-out reported an error; sign in again to continue." }
        source = nil
    }
}
#endif

@MainActor struct PocketTabs: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    enum Destination: String, Hashable { case home, accounts, add, stats, settings }
    enum Modal: Identifiable {
        case transaction(PocketEntry?)
        case shortcuts, operatingMode, previewInfo
        case runShortcut(UUID)
        var id: String {
            switch self {
            case .transaction(let entry): entry?.id.uuidString ?? "new"
            case .shortcuts: "shortcuts"
            case .runShortcut(let id): "shortcut-" + id.uuidString
            case .operatingMode: "mode"
            case .previewInfo: "preview"
            }
        }
    }
    @Environment(\.scenePhase) private var scenePhase
    var personalStore: Stage1PersonalStore? = nil
    var initialPersonalSnapshot: Stage1PersonalSnapshot? = nil
    var verifiedPersonalUID: (() -> String?)? = nil
    var onPersonalSignOut: (() -> Void)? = nil
    var onOpenLiveLedger: (() -> Void)? = nil
    @ObservedObject private var unified:UnifiedPocketCoordinator
    private var displayLedger:Stage1Ledger?{unified.selected ? unified.presentation?.selectorOnlyLedger:ledger}
    private var blockedSharedText:String{"Shared feature requires authoritative integration; no local write was made."}
    @State private var personalSnapshot: Stage1PersonalSnapshot?
    @State private var ledger: Stage1Ledger?
    @State private var storageError: String?
    @AppStorage("smart-pocket-native-parity-lazy") private var legacyLazyMode = false
    private var lazyMode: Bool { unified.selected ? (unified.lazy ?? false):(ledger?.lazyMode ?? legacyLazyMode) }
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

    init(personalStore: Stage1PersonalStore? = nil,
         initialPersonalSnapshot: Stage1PersonalSnapshot? = nil,
         verifiedPersonalUID: (() -> String?)? = nil,
         onPersonalSignOut: (() -> Void)? = nil,
         onOpenLiveLedger: (() -> Void)? = nil, unified:UnifiedPocketCoordinator?=nil) {
        self.personalStore = personalStore
        self.initialPersonalSnapshot = initialPersonalSnapshot
        self.verifiedPersonalUID = verifiedPersonalUID
        self.onPersonalSignOut = onPersonalSignOut
        self.onOpenLiveLedger = onOpenLiveLedger
        self.unified=unified ?? UnifiedPocketCoordinator()
    }

    private var entries: [PocketEntry] {
        if unified.selected{return unified.presentation?.entries ?? []}
        return (ledger?.entries ?? []).compactMap { e in
            guard let kind = EntryKind(rawValue: e.kind.rawValue), let amount = Int(exactly: e.minor) else { return nil }
            let selected = ledger?.categories?.first(where: { $0.id == e.categoryID })
            return PocketEntry(id: e.id, title: e.title, minorUnits: amount, kind: kind, account: e.accountID, target: e.targetID, category: (selected?.name ?? e.category).flatMap(PocketCategory.init(rawValue:)), date: e.date, categoryID: selected?.id, categoryName: selected?.name ?? e.category, categoryIcon: selected?.icon, categoryIconPNG: selected?.customIconPNG)
        }
    }
    private var month: [PocketEntry] {
        entries.filter { Calendar.current.isDate($0.date, equalTo: Date(), toGranularity: .month) }
    }
    private var adjustedAccounts: [PocketSecondaryAccount] {
        if unified.selected {
            guard let p=unified.presentation,p.accountBalancesVerified else{return []}
            return p.accounts.compactMap{a in
                guard let minor=p.balances[a.id] else{return nil}
                return .init(id:a.id,name:a.name,provider:a.provider,type:a.type,bucket:a.bucket,balance:Double(minor)/100,liquid:a.liquid,currentMinor:minor,isPrimary:a.isPrimary==true,providerLogoPNG:a.providerLogoPNG)
            }
        }
        guard let ledger, let balances = try? ledger.balances() else { return [] }
        return ledger.accounts.map { a in
            PocketSecondaryAccount(id: a.id, name: a.name, provider: a.provider, type: a.type, bucket: a.bucket, balance: Double(balances[a.id] ?? 0) / 100, liquid: a.liquid, currentMinor: balances[a.id], isPrimary: a.isPrimary == true, providerLogoPNG: a.providerLogoPNG)
        }
    }
    private var balance: Int {
        guard let ledger, let balances = try? ledger.balances() else { return 0 }
        return ledger.accounts.filter(\.liquid).reduce(0) { $0 + Int(balances[$1.id] ?? 0) }
    }
    private var accountsBinding: Binding<[PocketSecondaryAccount]> {
        Binding(get: { adjustedAccounts }, set: { next in
            guard !unified.selected else{unified.blockUnrouted();return}
            guard var candidate = ledger, storageError == nil else { return }
            for item in next {
                if let index = candidate.accounts.firstIndex(where: { $0.id == item.id }) {
                    candidate.accounts[index].name = item.name
                    candidate.accounts[index].provider = item.provider
                    candidate.accounts[index].providerLogoPNG = item.providerLogoPNG
                    candidate.accounts[index].type = item.type
                    candidate.accounts[index].bucket = item.bucket
                    candidate.accounts[index].liquid = item.liquid
                    candidate.accounts[index].isPrimary = item.isPrimary
                } else {
                    guard let minor = item.enteredMinor else { storageError = "Invalid account balance."; return }
                    var added = Stage1Account(id: item.id, name: item.name, liquid: item.liquid, openingMinor: minor, provider: item.provider, type: item.type, bucket: item.bucket)
                    added.createdAt = Date()
                    added.isPrimary = item.isPrimary
                    added.providerLogoPNG = item.providerLogoPNG
                    candidate.accounts.append(added)
                }
            }
            if let changedID = changedPrimaryID(in: next, previous: ledger) {
                try? candidate.selectPrimary(changedID)
            }
            candidate.reconcileShortcutAccounts()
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
            guard !unified.selected else{unified.blockUnrouted();return}
            guard var candidate = ledger, storageError == nil else { return }
            candidate.allowSavingsFallback = value
            persist(candidate)
        })
    }
    private var shortcutsBinding: Binding<[Stage1Shortcut]> {
        Binding(get: { displayLedger?.shortcuts ?? [] }, set: { _ in })
    }
    private func saveShortcut(_ shortcut: Stage1Shortcut) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.saveShortcut(shortcut, effectiveLazy: lazyMode)
            persist(candidate)
            return storageError
        } catch Stage1Error.ineligibleAccount { return "Select an eligible default account." }
        catch { return "Check the shortcut name, amount and category." }
    }
    private func deleteShortcut(_ id: UUID) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try candidate.deleteShortcut(id); persist(candidate); return storageError }
        catch { return "Unable to delete this shortcut." }
    }
    private func runShortcut(_ id: UUID, entryID: UUID, accountID: UUID?) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.executeShortcut(id, entryID: entryID, date: .now, manualAccountID: accountID, effectiveLazy: lazyMode)
            persist(candidate)
            return storageError
        } catch Stage1Error.insufficientFunds { return "Insufficient balance." }
        catch Stage1Error.shortcutNeedsReconfirmation { return "Reconfirm the default account before using this shortcut." }
        catch { return "The shortcut could not be recorded. Check the account and amount." }
    }
    private func reconfirmShortcut(_ id: UUID, accountID: UUID) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var shortcut = ledger?.shortcuts?.first(where: { $0.id == id }) else { return "Shortcut unavailable." }
        shortcut.detailedDefaultID = accountID
        return saveShortcut(shortcut)
    }
    private var categoryBinding: Binding<[Stage1Category]> {
        Binding(get: { displayLedger?.categories ?? [] }, set: { _ in })
    }
    private func saveCategory(_ category: Stage1Category) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.saveCategory(category)
            persist(candidate)
            return storageError
        } catch Stage1Error.duplicateCategory { return "A category with this name and type already exists." }
        catch Stage1Error.categoryInUse { return "Reassign its transactions and shortcuts before changing the category type." }
        catch { return "Unable to save this category." }
    }
    private func deleteCategory(_ id: UUID, replacement: UUID?) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.deleteCategory(id, reassignTo: replacement)
            persist(candidate)
            return storageError
        } catch Stage1Error.categoryInUse { return "This category is used by transactions or shortcuts. Choose a replacement of the same type." }
        catch { return "Unable to delete this category." }
    }
    private var ledgerDefaults: UserDefaults {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-stage1-test-suite"), index + 1 < args.count,
           let isolated = UserDefaults(suiteName: args[index + 1]) { return isolated }
        #if SMART_POCKET_FIREBASE_BACKUP
        let suite = FirebaseFlutterBackupSource.usesEmulators
            ? "com.yixun.smartpocket.nativepreview.firebase-demo-ledger"
            : "com.yixun.smartpocket.nativepreview.firebase-candidate-ledger"
        guard let isolated = UserDefaults(suiteName: suite) else {
            preconditionFailure("Isolated Firebase ledger storage is unavailable")
        }
        return isolated
        #else
        return .standard
        #endif
    }
    private func saveLedger(_ candidate: Stage1Ledger) throws {
        guard !unified.selected else{throw Stage1Error.corruptData}
        if let personalStore {
            guard let expected = personalSnapshot,
                  let verified = verifiedPersonalUID?() else { throw Stage1PersonalStoreError.identityMismatch }
            personalSnapshot = try personalStore.save(candidate, replacing: expected, verifiedUID: verified)
        } else {
            #if SMART_POCKET_PERSONAL_IOS
            throw Stage1PersonalStoreError.identityMismatch
            #else
            try Stage1Store(defaults: ledgerDefaults).save(candidate)
            #endif
        }
        ledger = candidate
    }
    private func persist(_ candidate: Stage1Ledger) {
        do { try saveLedger(candidate) }
        catch { storageError = "Unable to save ledger. Your existing data has been preserved." }
    }
    private func switchMode(_ lazy: Bool) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.switchMode(lazy: lazy, previousLazy: lazyMode)
            try saveLedger(candidate)
            return nil
        } catch {
            return "Unable to switch mode. Your existing data has been preserved."
        }
    }
    private var recurringPlanBinding: Binding<[Stage1RecurringPlan]> {
        Binding(get: { displayLedger?.recurringPlans ?? [] }, set: { _ in })
    }
    private var recurringReceiptBinding: Binding<[Stage1RecurringReceipt]> {
        Binding(get: { unified.selected ? []:(ledger?.recurringReceipts ?? []) }, set: { _ in })
    }
    private func saveRecurring(_ plan: Stage1RecurringPlan) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try candidate.saveRecurringPlan(plan); persist(candidate); return storageError }
        catch { return "Check the account, amount, category and schedule." }
    }
    private func setRecurringActive(_ id: UUID, _ active: Bool) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try candidate.setRecurringActive(id, active: active); persist(candidate); return storageError }
        catch { return "This plan cannot be resumed. Edit its schedule first." }
    }
    private func removeRecurring(_ id: UUID) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try candidate.deleteRecurringPlan(id); persist(candidate); return storageError }
        catch { return "Unable to remove the plan." }
    }
    private func runRecurring() -> String {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            let summary = try candidate.runDueRecurrences()
            if let previous = ledger, candidate != previous { persist(candidate) }
            if let storageError { return storageError }
            let counts = "Posted: \(summary.posted) · Failed: \(summary.failed)"
            return summary.moreDue ? counts + " · More due; run again." : counts
        } catch { return "Unable to process recurring transactions. Existing data is preserved." }
    }

    private func saveBudget(_ month: Date, _ minor: Int64) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try candidate.setBudget(minor, month: month); persist(candidate); return storageError }
        catch { return "Unable to save monthly budget." }
    }
    private var statsEntries: [PocketSecondaryEntry] {
        entries.filter { $0.kind == .income || $0.kind == .expense }.map { entry in
            .init(id: entry.id, date: entry.date, category: entry.categoryName ?? entry.category?.rawValue ?? "Other", amount: Double(entry.minorUnits) / 100, isIncome: entry.kind == .income)
        }
    }

    private func nativeBackupSnapshot() -> Stage1Ledger? {
        if unified.selected {
            // Explicit backup of the old imported LOCAL archive, never a cloud export.
            guard let personalStore,let verified=verifiedPersonalUID?() else{return nil}
            return (try? personalStore.load(verifiedUID:verified))?.ledger
        }
        guard storageError == nil else { return nil }
        if let personalStore {
            guard let verified = verifiedPersonalUID?(),
                  let snapshot = try? personalStore.load(verifiedUID: verified),
                  snapshot == personalSnapshot else { return nil }
        }
        return ledger
    }
    private func restoreNativeBackup(_ backup: Stage1NativeBackup, _ expected: Stage1Ledger) -> String? {
        guard !unified.selected else{return blockedSharedText}
        #if SMART_POCKET_PERSONAL_IOS
        return "Replacing a personal ledger is disabled."
        #else
        guard personalStore == nil else { return "Replacing a personal ledger is disabled." }
        guard storageError == nil, let current = ledger, current == expected else {
            return "Your ledger changed after preview. Select the backup again."
        }
        do {
            let restored = try Stage1Store(defaults: ledgerDefaults).restoreNativeBackup(backup, replacing: expected)
            ledger = restored
            return nil
        } catch { return "The backup could not be restored. Your existing ledger was preserved." }
        #endif
    }

    private func makeMonthlyReport(_ month: Date) throws -> Stage1MonthlyReport {
        guard !unified.selected,storageError == nil, let ledger else { throw Stage1Error.corruptData }
        return try ledger.monthlyReport(for: month)
    }

    private func saveProfileName(_ name: String) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        candidate.profileName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try candidate.validatePreferences() } catch { return "Enter a display name of 1–100 characters." }
        persist(candidate)
        return storageError
    }

    private func saveAllocationGoal(_ goal: Stage1AllocationGoal) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do { try goal.validate() } catch { return "Targets must total exactly 100%." }
        candidate.allocationGoal = goal
        persist(candidate)
        return storageError
    }

    private var iconUploadAction: (() async -> String)? {
        #if SMART_POCKET_PERSONAL_IOS
        return !unified.selected && personalStore != nil && GoogleDeviceAcceptanceConfiguration.load()?.nativeIconSyncEnabled == true ? { await uploadPersonalIcons() } : nil
        #else
        return nil
        #endif
    }

    private var iconDownloadAction: (() async -> String)? {
        #if SMART_POCKET_PERSONAL_IOS
        return !unified.selected && personalStore != nil && GoogleDeviceAcceptanceConfiguration.load()?.nativeIconSyncEnabled == true ? { await restorePersonalIcons() } : nil
        #else
        return nil
        #endif
    }

    #if SMART_POCKET_PERSONAL_IOS
    @MainActor
    private func uploadPersonalIcons() async -> String {
        guard storageError == nil, let personalStore, let snapshot = personalSnapshot,
              let verified = verifiedPersonalUID?(), verified == snapshot.ownerUID else {
            return "Verify your Google account before syncing."
        }
        do {
            guard try personalStore.load(verifiedUID: verified) == snapshot else { throw Stage1PersonalStoreError.staleRevision }
            let source = try FirebaseFlutterBackupSource.open()
            let count = try await source.uploadCustomIcons(snapshot.ledger.iconAssets(), ownerUID: verified)
            return "Uploaded \(count) custom icons. Financial data was not uploaded."
        } catch { return "Icon upload was not confirmed. Your local ledger is unchanged; retry with internet access." }
    }

    @MainActor
    private func restorePersonalIcons() async -> String {
        guard storageError == nil, let personalStore, let snapshot = personalSnapshot,
              let verified = verifiedPersonalUID?(), verified == snapshot.ownerUID else {
            return "Verify your Google account before restoring icons."
        }
        do {
            guard try personalStore.load(verifiedUID: verified) == snapshot else { throw Stage1PersonalStoreError.staleRevision }
            let source = try FirebaseFlutterBackupSource.open()
            let images = try await source.downloadMissingIcons(snapshot.ledger.iconAssets(), ownerUID: verified)
            guard verifiedPersonalUID?() == verified, personalSnapshot == snapshot, ledger == snapshot.ledger else {
                throw Stage1PersonalStoreError.staleRevision
            }
            var candidate = snapshot.ledger
            let count = try candidate.restoreMissingIcons(images)
            if count > 0 { try saveLedger(candidate) }
            return "Restored \(count) missing icons. Existing icons and financial data were preserved."
        } catch { return "Icon restore was blocked. Your existing ledger is unchanged." }
    }
    #endif

    private var settingsScreen: some View {
        PocketSettingsScreen(
            mode: Binding(get: { lazyMode }, set: { _ in }),
            onMode: switchMode,
            monthlyBudgetMinor: unified.selected ? (unified.presentation?.budgetMinor ?? 0):(ledger?.budgetMinor(for: .now) ?? 0),
            onBudget: saveBudget,
            onBack: { selection = .home },
            savingsFallback: fallbackBinding,
            categories: categoryBinding,
            onCategorySave: saveCategory,
            onCategoryDelete: deleteCategory,
            recurringPlans: recurringPlanBinding,
            recurringReceipts: recurringReceiptBinding,
            recurringAccounts: displayLedger?.accounts ?? [],
            onRecurringSave: saveRecurring,
            onRecurringActive: setRecurringActive,
            onRecurringDelete: removeRecurring,
            onRecurringRun: runRecurring,
            onBackupSnapshot: nativeBackupSnapshot,
            onBackupRestore: restoreNativeBackup,
            personalMode: personalStore != nil,
            onPersonalSignOut: onPersonalSignOut,
            onOpenLiveLedger: onOpenLiveLedger,
            onUploadIcons: iconUploadAction,
            onDownloadIcons: iconDownloadAction,
            profileName: ledger?.profileName ?? "Smart Pocket",
            onProfileSave: saveProfileName,
            shared: unified.selected ? unified:nil
        )
        .safeAreaInset(edge:.top){if unified.selected{Text("Backup export is the preserved old local archive only. Shared backup/restore, custom icon sync and settings changes remain unavailable until verified.").font(.caption).padding(6)}}
    }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab(value: Destination.home) {
                NavigationStack {
                    dashboard
                        .toolbar(.hidden, for: .navigationBar)
                }
            } label: { tabLabel("Home", selection == .home ? "house.fill" : "house") }
            Tab(value: Destination.accounts) {
                NavigationStack { PocketAccountsScreen(accounts: accountsBinding, lazyMode: lazyMode, onAdjust: adjustBalance, onInvestment: updateInvestment, allocationGoal: ledger?.allocationGoal ?? .standard, onGoalSave:saveAllocationGoal,shared:unified.selected ? unified:nil) }
            } label: { tabLabel("Accounts", selection == .accounts ? "wallet.bifold.fill" : "wallet.bifold") }
            Tab("Add", systemImage: "plus", value: Destination.add) { Color.clear }
            Tab(value: Destination.stats) {
                NavigationStack {
                    if unified.selected {ContentUnavailableView("Shared statistics awaiting verified totals",systemImage:"chart.pie",description:Text("History pages are not full financial totals. Reports stay unavailable until the authoritative aggregate is ready."))}
                    else {PocketStatsScreen(entries: statsEntries, investmentEntries: (ledger?.entries ?? []).filter { $0.kind == .investment }, monthlyBudgets: ledger?.monthlyBudgets ?? [:], onBudget: saveBudget, onReport: makeMonthlyReport, onBack: { selection = .home })}
                }
            } label: { tabLabel("Stats", selection == .stats ? "chart.pie.fill" : "chart.pie") }
            Tab(value: Destination.settings) {
                NavigationStack { settingsScreen }
            } label: { tabLabel("Settings", selection == .settings ? "gearshape.fill" : "gearshape") }
        }
        .onAppear {
            guard !unified.selected,ledger == nil && storageError == nil else { return }
            do {
                if let personalStore {
                    guard let verified = verifiedPersonalUID?(),
                          let current = try personalStore.load(verifiedUID: verified),
                          current.ownerUID == initialPersonalSnapshot?.ownerUID else {
                        throw Stage1PersonalStoreError.identityMismatch
                    }
                    personalSnapshot = current
                    ledger = current.ledger
                    return
                }
                #if SMART_POCKET_PERSONAL_IOS
                throw Stage1PersonalStoreError.identityMismatch
                #else
                let store = Stage1Store(defaults: ledgerDefaults)
                var state = try store.load()
                let needsMigration = state.categories == nil || state.shortcuts == nil || state.monthlyBudgets == nil || state.recurringPlans == nil
                if state.categories == nil { try state.initializeCategories() }
                if state.shortcuts == nil { try state.initializeShortcuts(seedPreviewExamples: true) }
                if state.monthlyBudgets == nil {
                    var oldMinor: Int64? = nil
                    if let raw = ledgerDefaults.object(forKey: Stage1Store.legacyBudgetKey) {
                        guard let number = raw as? NSNumber, number.doubleValue.isFinite, number.doubleValue >= 0,
                              let parsed = Stage1Ledger.parseMinor(String(format: "%.2f", number.doubleValue)) else { throw Stage1Error.corruptData }
                        oldMinor = parsed
                    }
                    try state.initializeBudgets(legacyMinor: oldMinor)
                }
                if state.recurringPlans == nil { try state.initializeRecurrences() }
                if needsMigration { try store.save(state) }
                ledger = state
                _ = runRecurring()
                #endif
            }
            catch { storageError = "Unable to load your ledger. Existing data has been preserved; saving is disabled." }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !unified.selected && ledger != nil && personalStore == nil { _ = runRecurring() }
            #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
            if unified.selected {unified.setDOForeground(phase == .active)}
            #endif
        }
        .safeAreaInset(edge: .top) {
            if unified.selected {
                HStack{
                    Text(unified.status+" · Pending: "+String(unified.pendingCount)).font(.caption)
                    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
                    Button("Refresh"){unified.refreshDO()}.font(.caption)
                    #endif
                }.padding(6)
            }
            if let storageError { Text(storageError).font(.footnote).foregroundStyle(.white).padding(8).frame(maxWidth: .infinity).background(Color.red) }
        }
        .disabled(storageError != nil)
        .overlay(alignment: .bottom) {
            if storageError != nil, let onPersonalSignOut {
                Button("Lock personal ledger", action: onPersonalSignOut)
                    .buttonStyle(.borderedProminent).padding()
            }
        }
        .fullScreenCover(isPresented: $showingLedger) {
            NavigationStack {
                PocketLedger(entries:entries,page:unified.selected ? unified.presentation?.serverPage:nil,previous:unified.presentation?.previousPage==true,next:unified.presentation?.nextPage==true,navigate:{unified.page(next:$0)}){ledgerEdit=$0}
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Back", systemImage: "chevron.left") { showingLedger = false }.labelStyle(.iconOnly)
                        }
                    }
            }
            .sheet(item: $ledgerEdit) { entry in
                PocketTransactionSheet(entry: entry, editing: true, lazyMode: lazyMode, accounts:displayLedger?.accounts ?? [],ledger:displayLedger,shared:unified.selected ? unified:nil,onSave:{saveEntry($0,lazy:false)})
            }
        }
        .sheet(item: $modal) { item in
            switch item {
            case .transaction(let existing):
                PocketTransactionSheet(entry: existing, editing: existing.map { entry in entries.contains(where: { $0.id == entry.id }) } ?? false, lazyMode: lazyMode, accounts:displayLedger?.accounts ?? [],ledger:displayLedger,shared:unified.selected ? unified:nil,onSave:{next in saveEntry(next,lazy:lazyMode && !entries.contains(where:{$0.id==next.id}))})
            case .shortcuts:
                PocketShortcutsManager(shortcuts: shortcutsBinding, categories: displayLedger?.categories ?? [], accounts: displayLedger?.accounts ?? [], lazyMode: lazyMode, onSave: saveShortcut, onDelete: deleteShortcut, onRun: { modal = .runShortcut($0) },shared:unified.selected ? unified:nil)
                    .presentationDragIndicator(.visible)
            case .runShortcut(let id):
                if let shortcut = displayLedger?.shortcuts?.first(where: { $0.id == id }),
                   let category = displayLedger?.categories?.first(where: { $0.id == shortcut.categoryID }) {
                    PocketShortcutReview(shortcut: shortcut, category: category, accounts: displayLedger?.accounts ?? [], lazyMode: lazyMode, ledger: unified.selected ? nil:ledger,
                                         onReconfirm: { reconfirmShortcut(id, accountID: $0) }, onRecord: { entryID, accountID in runShortcut(id, entryID: entryID, accountID: accountID) },shared:unified.selected ? unified:nil)
                        .presentationDragIndicator(.visible)
                } else {
                    ContentUnavailableView("Shortcut unavailable", systemImage: "bolt.slash")
                }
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
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.adjustBalance(id: UUID(), accountID: accountID, targetMinor: target, note: note, date: date)
            persist(candidate)
            return storageError
        } catch { return "Unable to adjust this balance. Check the account and amount." }
    }

    private func updateInvestment(_ accountID: UUID, _ target: Int64, _ note: String, _ date: Date) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil else { return "Ledger is unavailable." }
        do {
            try candidate.updateInvestment(id: UUID(), accountID: accountID, targetMinor: target, note: note, date: date)
            persist(candidate)
            return storageError
        } catch { return "Unable to update this investment. Check the account and amount." }
    }

    private func saveEntry(_ next: PocketEntry, lazy: Bool) -> String? {
        guard !unified.selected else{return blockedSharedText}
        guard var candidate = ledger, storageError == nil, let kind = Stage1Kind(rawValue: next.kind.rawValue) else { return "Ledger is unavailable." }
        do {
            if lazy {
                try candidate.addLazy(id: next.id, minor: Int64(next.minorUnits), kind: kind, date: next.date, categoryID: next.categoryID, title: next.title)
            } else {
                let originalSource = candidate.entries.first(where: { $0.id == next.id })?.source
                let newEntry = Stage1Entry(id: next.id, title: next.title, minor: Int64(next.minorUnits), kind: kind, accountID: next.account, targetID: next.target, category: next.categoryName, date: next.date, categoryID: next.categoryID, source: originalSource)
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
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button { if unified.selected{unified.blockUnrouted()}else{modal = .operatingMode} } label: {
                        Label(lazyMode ? "Lazy" : "Detailed", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }.buttonStyle(.glass)
                        .accessibilityLabel("Operating mode")
                    Spacer()
                    if let onPersonalSignOut {
                        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", action: onPersonalSignOut)
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    } else {
                        Button("Preview information", systemImage: "rectangle.portrait.and.arrow.right") { modal = .previewInfo }
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }.foregroundStyle(PocketPalette.blue)
                VStack(alignment: .leading, spacing: 13) {
                    Text("Total Liquid Assets").font(.subheadline.weight(.medium)).foregroundStyle(PocketPalette.muted)
                    Text(unified.selected ? (unified.presentation?.liquidMinor.map(ringgit) ?? "—"):ringgit(balance)).font(.system(.largeTitle, design: .default, weight: .bold)).monospacedDigit()
                        .accessibilityLabel("Total balance, " + (unified.selected ? (unified.presentation?.liquidMinor.map(ringgit) ?? "unavailable"):ringgit(balance)))
                    if unified.selected {Text("Monthly income and expenses await verified shared totals.").font(.caption)}
                    else {HStack(alignment: .top, spacing: 14) {
                        metric("Income", icon: "arrow.down", value: month.filter { $0.kind == .income }.reduce(0) { $0 + $1.minorUnits }, color: PocketPalette.positive, tint: PocketPalette.greenTint)
                        metric("Expense", icon: "arrow.up", value: month.filter { $0.kind == .expense }.reduce(0) { $0 + $1.minorUnits }, color: PocketPalette.negative, tint: PocketPalette.pinkTint)
                    }.padding(.top, 5)}
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 23).padding(.vertical, 24)
                .background(LinearGradient(colors: [PocketPalette.heroStart, PocketPalette.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
                .shadow(color: .black.opacity(0.05), radius: 15, y: 8)

                VStack(alignment: .leading, spacing: 17) {
                    section("Quick Shortcuts", action: "Manage") { modal = .shortcuts }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4), spacing: 14) {
                        ForEach(displayLedger?.shortcuts ?? []) { shortcut in
                            let category = displayLedger?.categories?.first(where: { $0.id == shortcut.categoryID })
                            let palette = PocketCategory(rawValue: category?.name ?? "") ?? .other
                            Button { modal = .runShortcut(shortcut.id) } label: {
                                VStack(spacing: 6) {
                                    PocketCategoryGlyph(key: category?.icon ?? "tag", custom: category?.customIconPNG,
                                                        tint: palette.foreground, size: 32)
                                        .frame(width: 53, height: 53)
                                        .background(palette.tint, in: Circle())
                                    Text(shortcut.label).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                                    Text(ringgit(Int(shortcut.minor))).font(.caption2).monospacedDigit().foregroundStyle(PocketPalette.muted).multilineTextAlignment(.center)
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.plain)
                                .accessibilityLabel("\(shortcut.label), \(ringgit(Int(shortcut.minor)))")
                                .accessibilityIdentifier("shortcut.home." + shortcut.id.uuidString)
                                .accessibilityHint("Review and record this shortcut")
                        }
                    }
                }
                if unified.selected && !unified.offlineDrafts.isEmpty {
                    VStack(alignment:.leading){Text("Offline drafts – not posted").font(.headline)
                        ForEach(unified.offlineDrafts){draft in
                            Button(draft.note.isEmpty ? ringgit(Int(draft.minor)):draft.note){
                                let kind=EntryKind(rawValue:draft.kind.capitalized) ?? .expense
                                modal = .transaction(.init(id:draft.id,title:draft.note,minorUnits:Int(draft.minor),kind:kind,account:displayLedger?.accounts.first?.id ?? UUID(),date:draft.createdAt))
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    section(unified.selected ? "Transactions on verified page":"Recent Transactions", action:"View All") { showingLedger = true }
                    VStack(spacing: 0) {
                        let recent = Array(entries.sorted { $0.date > $1.date }.prefix(5))
                        if recent.isEmpty {
                            ContentUnavailableView(unified.selected ? "No verified rows on this page":"No transactions yet",systemImage:"tray",description:Text(unified.selected ? "Check connection or history page.":"Add a transaction to see it here."))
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
            PocketCategoryGlyph(key: entry.kind == .transfer ? "arrow.left.arrow.right" : (entry.categoryIcon ?? category.icon), custom: entry.categoryIconPNG, tint: category.foreground, size: 27)
                .frame(width: 43, height: 43)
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
    let entries:[PocketEntry]
    var page:Int?=nil
    var previous=false
    var next=false
    var navigate:(Bool)->Void={_ in}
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
            if let page {HStack{Button("Previous"){navigate(false)}.disabled(!previous);Spacer();Text("History page "+String(page));Spacer();Button("Next"){navigate(true)}.disabled(!next)}.font(.caption).padding()}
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
    @State private var pendingBudgetEntry: PocketEntry?
    @State private var budgetWarning = ""
    @State private var sharedReview:UnifiedPocketReview?
    @State private var draftOffer:PocketEntry?
    @State private var sharedBusy=false
    private func commitEntry(_ next:PocketEntry) {
        if let shared {
            guard !sharedBusy else{return};sharedBusy=true
            Task{@MainActor in
                defer{sharedBusy=false}
                switch await shared.prepare(next,editing:editing){
                case .success(let review):sharedReview=review
                case .failure(let failure):if !editing {draftOffer=next}else{saveError=failure.message}
                }
            }
        }else if let error=onSave(next){saveError=error}else{dismiss()}
    }
    let onSave:(PocketEntry)->String?
    let shared:UnifiedPocketCoordinator?
    init(entry:PocketEntry?,editing:Bool,lazyMode:Bool,accounts:[Stage1Account],ledger:Stage1Ledger?=nil,shared:UnifiedPocketCoordinator?=nil,onSave: @escaping (PocketEntry) -> String?) {
        self.entry = entry
        self.accounts = accounts
        self.ledger = ledger
        self.lazyMode = lazyMode
        self.editing = editing
        self.onSave = onSave
        self.shared=shared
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
        let names = kind == .income ? ["Salary", "Business", "Other"] : ["Bills", "Education", "Food", "Health", "Shopping"]
        let preferred = names.compactMap { name in availableCategories.first(where: { $0.name == name }) }
        return preferred + availableCategories.filter { candidate in !preferred.contains(where: { $0.id == candidate.id }) }
    }
    @State private var expandedAccountMenu: String?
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
                        HStack(spacing: 10) {
                            Text("RM").foregroundStyle(PocketPalette.ink)
                            TextField("0.00", text: $amount)
                                .keyboardType(.decimalPad)
                                .focused($focusedField, equals: .amount)
                                .accessibilityLabel("Amount (MYR)")
                                .padding(.horizontal, 10)
                                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(PocketPalette.line) }
                        }.font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                        Divider()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if kind != .transfer {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                caption("CATEGORY")
                                Spacer()
                                Button("Manage") { showingCategories = true }.font(.subheadline)
                                    .accessibilityIdentifier("transaction.category.manage")
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                              HStack(alignment: .top, spacing: 15) {
                                ForEach(kinds) { value in
                                    Button {
                                        selectedCategoryID = value.id
                                    } label: {
                                        let selected = selectedCategoryID == value.id
                                        let palette = PocketCategory(rawValue: value.name) ?? .other
                                        VStack(spacing: 7) {
                                            PocketCategoryGlyph(key: value.icon, custom: value.customIconPNG, tint: palette.foreground, size: 29)
                                                .frame(width: 52, height: 52)
                                                .background(selected ? palette.tint : PocketPalette.card, in: RoundedRectangle(cornerRadius: 16))
                                                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? PocketPalette.blue : PocketPalette.line, lineWidth: 1) }
                                            Text(value.name).font(.caption.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                                        }.frame(width: 75)
                                    }.buttonStyle(.plain)
                                    .accessibilityAddTraits(selectedCategoryID == value.id ? .isSelected : [])
                                }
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
            .alert("Confirm shared transaction",isPresented:Binding(get:{sharedReview != nil},set:{if !$0{sharedReview=nil}}),presenting:sharedReview){review in
                Button("Confirm online"){sharedBusy=true;Task{@MainActor in
                    defer{sharedBusy=false}
                    if let error=await review.confirm(){saveError=error}else{dismiss()}
                }}
                Button("Cancel",role:.cancel){}
            } message:{review in Text(review.detail)}
            .alert("Shared posting unavailable",isPresented:Binding(get:{draftOffer != nil},set:{if !$0{draftOffer=nil}}),presenting:draftOffer){draft in
                Button("Save offline draft"){if let error=shared?.saveDraft(draft){saveError=error}else{dismiss()}}
                Button("Cancel",role:.cancel){}
            } message:{_ in Text("This only saves an unposted local draft; no balance changes.")}
            .disabled(sharedBusy)
            .alert("Unable to save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) { Button("OK", role: .cancel) {} } message: { Text(saveError ?? "") }
            .confirmationDialog("Monthly budget exceeded", isPresented: Binding(get: { pendingBudgetEntry != nil }, set: { if !$0 { pendingBudgetEntry = nil } }), titleVisibility: .visible, presenting: pendingBudgetEntry) { next in
                Button("Continue") { pendingBudgetEntry = nil; commitEntry(next) }
                // iOS 26 anchored dialogs omit the cancel-role action. Keep an explicit visible choice.
                Button("Cancel") { pendingBudgetEntry = nil }
            } message: { _ in Text(budgetWarning) }
            .scrollDismissesKeyboard(.interactively)
            .background(PocketPalette.canvas)
            .navigationTitle(editing ? "Edit Transaction" : "New Transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement:.confirmationAction){
                    if editing,let shared,let entry {
                        Button("Delete",role:.destructive){
                            sharedBusy=true;Task{@MainActor in
                                defer{sharedBusy=false}
                                switch await shared.prepareDelete(entry){
                                case .success(let review):sharedReview=review
                                case .failure(let failure):saveError=failure.message
                                }
                            }
                        }
                    }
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
                    if shared != nil {commitEntry(next);return}
                    do {
                        let over = try ledger?.budgetExcess(for: Stage1Kind(rawValue: next.kind.rawValue) ?? .transfer, minor: Int64(next.minorUnits), date: next.date, replacing: editing ? next.id : nil) ?? 0
                        if over > 0 {
                            budgetWarning = "This expense exceeds the monthly budget by " + ringgit(Int(over)) + "."
                            pendingBudgetEntry = next
                        } else { commitEntry(next) }
                    } catch { saveError = "Unable to calculate the monthly budget. No transaction was saved." }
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
                        } label: {
                            HStack { PocketCategoryGlyph(key: option.icon, custom: option.customIconPNG); Text(option.name) }
                        }
                            .accessibilityIdentifier("transaction.category.option." + option.name)
                    }.navigationTitle("Categories")
                }.presentationDragIndicator(.visible)
            }
            .onChange(of: kind) { _, value in
                expandedAccountMenu = nil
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
                Label {
                    Text(selectedCategory?.name ?? "Select category")
                } icon: {
                    PocketCategoryGlyph(key: selectedCategory?.icon ?? "tag", custom: selectedCategory?.customIconPNG)
                }
                    .frame(maxWidth: .infinity)
            }.buttonStyle(.glass).accessibilityIdentifier("transaction.category.manage")
            Text(kind == .income ? "Income goes to Savings" : "Expenses use Daily Use accounts")
                .font(.footnote).foregroundStyle(PocketPalette.muted)
        }.padding(22)
    }

    private func accountMenu(selection: Binding<UUID>, name: String) -> some View {
        let choices = name == "Destination" ? accounts : accounts.filter { $0.type.lowercased() != "investment" }
        let selected = choices.first(where: { $0.id == selection.wrappedValue })
        return VStack(spacing: 0) {
            Button {
                focusedField = nil
                expandedAccountMenu = expandedAccountMenu == name ? nil : name
            } label: {
                HStack(spacing: 12) {
                    if let selected {
                        PocketProviderAvatar(provider: selected.provider, type: selected.type, custom: selected.providerLogoPNG)
                        Text(selected.name).foregroundStyle(.primary)
                    } else { Text("Select account") }
                    Spacer()
                    Image(systemName: expandedAccountMenu == name ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.buttonStyle(.plain).accessibilityIdentifier("transaction.account." + name)
            if expandedAccountMenu == name {
                ForEach(choices) { option in
                    Button {
                        selection.wrappedValue = option.id
                        expandedAccountMenu = nil
                    } label: {
                        HStack(spacing: 12) {
                            PocketProviderAvatar(provider: option.provider, type: option.type, custom: option.providerLogoPNG, size: 34)
                            Text(option.name).foregroundStyle(.primary)
                            Spacer()
                            if option.id == selection.wrappedValue { Image(systemName: "checkmark").foregroundStyle(PocketPalette.blue) }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(option.id == selection.wrappedValue ? PocketPalette.lavender : Color.clear)
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(option.id == selection.wrappedValue ? .isSelected : [])
                        .accessibilityIdentifier("transaction.account.option." + name + "." + option.id.uuidString)
                }
            }
        }.background(PocketPalette.card, in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }
}

private struct PocketShortcutsManager: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var shortcuts: [Stage1Shortcut]
    let categories: [Stage1Category]
    let accounts: [Stage1Account]
    let lazyMode: Bool
    let onSave: (Stage1Shortcut) -> String?
    let onDelete: (UUID) -> String?
    let onRun: (UUID) -> Void
    var shared:UnifiedPocketCoordinator?=nil
    @State private var review:UnifiedPocketReview?
    @State private var editing: Stage1Shortcut?
    @State private var deleting: Stage1Shortcut?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if shortcuts.isEmpty { ContentUnavailableView("No shortcuts yet", systemImage: "bolt", description: Text("Create a shortcut for a frequent transaction.")) }
                ForEach(shortcuts) { shortcut in
                    PocketShortcutListRow(
                        shortcut: shortcut,
                        category: categories.first { $0.id == shortcut.categoryID },
                        lazyMode: lazyMode,
                        onRun: { onRun(shortcut.id) },
                        onEdit: { editing = shortcut },
                        onDelete: { deleting = shortcut }
                    )
                }
            }
            .navigationTitle("Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly) }
                ToolbarItem(placement: .primaryAction) {
                    Button("Add Shortcut", systemImage: "plus") {
                        editing = Stage1Shortcut(id: UUID(), label: "", minor: 0, kind: .expense, categoryID: categories.first(where: { $0.kind == .expense })?.id ?? UUID())
                    }.labelStyle(.iconOnly).accessibilityIdentifier("shortcut.add")
                }
            }
            .sheet(item: $editing) { draft in
                PocketShortcutEditor(draft: draft, exists: shortcuts.contains(where: { $0.id == draft.id }), categories: categories, accounts: accounts, lazyMode: lazyMode, onSave: onSave,shared:shared)
            }
            .sheet(item:$review){review in UnifiedPocketReviewSheet(review:review,onFinish:{error=$0})}
            .confirmationDialog("Delete shortcut?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { item in
                Button("Delete Shortcut", role: .destructive) { if let shared {Task{@MainActor in switch await shared.prepareShortcut(item,editing:true,delete:true){case .success(let result):review=result;case .failure(let failure):error=failure.message}}}else if let problem = onDelete(item.id) { error = problem }; deleting = nil }
                Button("Cancel", role: .cancel) { deleting = nil }
            } message: { item in Text("Delete \(item.label)? Recorded transactions will stay in your history.") }
            .alert("Shortcut not saved", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

private struct PocketShortcutListRow: View {
    let shortcut: Stage1Shortcut
    let category: Stage1Category?
    let lazyMode: Bool
    let onRun: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var subtitle: String {
        let kind: String = shortcut.kind.rawValue
        let categoryName: String = category?.name ?? "Category unavailable"
        let value: String = ringgit(Int(shortcut.minor))
        return [kind, categoryName, value].joined(separator: " · ")
    }

    private var accountDescription: String {
        guard shortcut.useDefaultAccount else { return "Manual account selection" }
        return !lazyMode && shortcut.requiresDetailedReconfirmation
            ? "Needs reconfirmation" : "Default account"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onRun) {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(shortcut.label).font(.headline)
                        Text(subtitle).font(.caption)
                        Text(accountDescription).font(.caption2).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } icon: {
                    PocketCategoryGlyph(key: category?.icon ?? "tag", custom: category?.customIconPNG, size: 30)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("shortcut.manage." + shortcut.id.uuidString)
            Button("Edit \(shortcut.label)", systemImage: "pencil", action: onEdit)
                .labelStyle(.iconOnly).buttonStyle(.glass)
            Button("Delete \(shortcut.label)", systemImage: "trash", action: onDelete)
                .labelStyle(.iconOnly).buttonStyle(.glass)
        }
    }
}

private struct PocketShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    private enum Field: Hashable { case label, amount }
    @FocusState private var focus: Field?
    @State private var draft: Stage1Shortcut
    @State private var amount: String
    @State private var error: String?
    let exists: Bool
    let categories: [Stage1Category]
    let accounts: [Stage1Account]
    let lazyMode: Bool
    let onSave: (Stage1Shortcut) -> String?
    var shared:UnifiedPocketCoordinator?
    let originalShortcut:Stage1Shortcut
    @State private var review:UnifiedPocketReview?
    @State private var busy=false

    init(draft: Stage1Shortcut, exists: Bool, categories: [Stage1Category], accounts: [Stage1Account], lazyMode: Bool, onSave: @escaping (Stage1Shortcut) -> String?,shared:UnifiedPocketCoordinator?=nil) {
        self._draft = State(initialValue: draft)
        self.originalShortcut=draft
        self._amount = State(initialValue: draft.minor > 0 ? (Decimal(draft.minor) / 100).description : "")
        self.exists = exists; self.categories = categories; self.accounts = accounts; self.lazyMode = lazyMode; self.onSave = onSave;self.shared=shared
    }

    private var choices: [Stage1Category] { categories.filter { $0.kind == draft.kind } }
    private var eligible: [Stage1Account] { accounts.filter { $0.type.lowercased() != "investment" } }
    private var validMinor: Int64? {
        guard let value = Stage1Ledger.parseMinor(amount.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 else { return nil }
        return value
    }
    private var canSave: Bool {
        !draft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validMinor != nil && choices.contains(where: { $0.id == draft.categoryID }) &&
        (!draft.useDefaultAccount || lazyMode || eligible.contains(where: { $0.id == draft.detailedDefaultID }))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Shortcut details") {
                    TextField("Label", text: $draft.label).focused($focus, equals: .label)
                    TextField("Amount (MYR)", text: $amount).keyboardType(.decimalPad).focused($focus, equals: .amount)
                    Picker("Type", selection: $draft.kind) {
                        Text("Expense").tag(Stage1Kind.expense); Text("Income").tag(Stage1Kind.income)
                    }.onChange(of: draft.kind) { _, _ in if !choices.contains(where: { $0.id == draft.categoryID }), let first = choices.first { draft.categoryID = first.id } }
                    Picker("Category", selection: $draft.categoryID) {
                        ForEach(choices) { category in Text(category.name).tag(category.id) }
                    }
                }
                Section("Account") {
                    Toggle("Use default account", isOn: $draft.useDefaultAccount)
                    if draft.useDefaultAccount, lazyMode {
                        Picker("Default pool", selection: Binding(get: { draft.lazyPoolTag ?? (draft.kind == .income ? "savings" : "daily_use") }, set: { draft.lazyPoolTag = $0 })) {
                            Text("Daily Use").tag("daily_use"); Text("Savings").tag("savings"); Text("Investment").tag("investment")
                        }
                        Text("Lazy Mode still allocates expenses to Daily Use, with the configured Savings fallback; income goes to Savings.").font(.footnote)
                    } else if draft.useDefaultAccount {
                        Picker("Default account", selection: $draft.detailedDefaultID) {
                            Text("Select account").tag(Optional<UUID>.none)
                            ForEach(eligible) { Text($0.name).tag(Optional($0.id)) }
                        }
                        if draft.requiresDetailedReconfirmation { Text("Save here to reconfirm the Detailed account.").font(.footnote) }
                    }
                }
                Button("Save Shortcut") {
                    guard let value = validMinor else { return }
                    draft.minor = value
                    if let shared{busy=true;Task{@MainActor in switch await shared.prepareShortcut(draft,editing:exists,original:originalShortcut){case .success(let result):review=result;case .failure(let failure):error=failure.message};busy=false}}else if let problem = onSave(draft) { error = problem } else { dismiss() }
                }.frame(maxWidth: .infinity).buttonStyle(.glassProminent).disabled(!canSave || busy)
            }
            .sheet(item:$review){review in UnifiedPocketReviewSheet(review:review,onFinish:{problem in if let problem{error=problem}else{dismiss()}})}
            .navigationTitle(exists ? "Edit Shortcut" : "Add Shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly) }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focus = nil } }
            }
            .alert("Unable to save shortcut", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK", role: .cancel) { error = nil } } message: { Text(error ?? "") }
        }
    }
}

private struct PocketShortcutReview: View {
    @Environment(\.dismiss) private var dismiss
    let shortcut: Stage1Shortcut
    let category: Stage1Category
    let accounts: [Stage1Account]
    let lazyMode: Bool
    let ledger: Stage1Ledger?
    let onReconfirm: (UUID) -> String?
    let onRecord: (UUID, UUID?) -> String?
    let shared:UnifiedPocketCoordinator?
    @State private var cloudReview:UnifiedPocketReview?
    @State private var choice: UUID?
    @State private var pendingReconfirmation: Bool
    @State private var confirmedID: UUID?
    @State private var recording = false
    @State private var entryID = UUID()
    @State private var error: String?
    @State private var showBudgetWarning = false
    @State private var budgetWarning = ""
    private func record() {
        guard mayRecord else { return }
        recording = true
        if let shared{Task{@MainActor in switch await shared.prepareShortcutExecution(shortcut,entryID:entryID,accountID:choice){case .success(let result):cloudReview=result;case .failure(let failure):error=failure.message};recording=false};return}
        if let problem = onRecord(entryID, choice) { error = problem; recording = false } else { dismiss() }
    }

    init(shortcut: Stage1Shortcut, category: Stage1Category, accounts: [Stage1Account], lazyMode: Bool, ledger: Stage1Ledger?, onReconfirm: @escaping (UUID) -> String?, onRecord: @escaping (UUID, UUID?) -> String?,shared:UnifiedPocketCoordinator?=nil) {
        self.shortcut = shortcut; self.category = category; self.accounts = accounts; self.lazyMode = lazyMode; self.ledger = ledger; self.onReconfirm = onReconfirm; self.onRecord = onRecord;self.shared=shared
        self._pendingReconfirmation = State(initialValue: shortcut.requiresDetailedReconfirmation)
        self._confirmedID = State(initialValue: shortcut.detailedDefaultID)
        self._choice = State(initialValue: shortcut.useDefaultAccount && shortcut.requiresDetailedReconfirmation && accounts.contains(where: { $0.id == shortcut.detailedDefaultID && $0.type.lowercased() != "investment" }) ? shortcut.detailedDefaultID : nil)
    }

    private var eligible: [Stage1Account] { accounts.filter { $0.type.lowercased() != "investment" } }
    private var validChoice: Bool { eligible.contains(where: { $0.id == choice }) }
    private var mayRecord: Bool {
        if recording { return false }
        if lazyMode { return true }
        if shortcut.useDefaultAccount { return !pendingReconfirmation && eligible.contains(where: { $0.id == confirmedID }) }
        return validChoice
    }
    private var reviewSubtitle: String { [shortcut.kind.rawValue, category.name].joined(separator: " · ") }
    private var recordTitle: String { "Record " + shortcut.kind.rawValue }
    private var confirmedAccountName: String {
        accounts.first(where: { $0.id == confirmedID })?.name ?? "Default account unavailable"
    }
    private func requestRecord() {
        guard mayRecord else { return }
        do {
            let over: Int64 = try ledger?.budgetExcess(for: shortcut.kind, minor: shortcut.minor, date: .now) ?? 0
            guard over > 0 else { record(); return }
            let amount: String = ringgit(Int(over))
            budgetWarning = "This expense exceeds the monthly budget by \(amount)."
            showBudgetWarning = true
        } catch {
            self.error = "Unable to calculate the monthly budget. No transaction was saved."
        }
    }
    private func confirmDefault() {
        guard let choice else { return }
        if shared != nil {error="Edit and save the default account in Manage Shortcuts, then reopen this review.";return}
        if let problem = onReconfirm(choice) { error = problem }
        else { confirmedID = choice; pendingReconfirmation = false }
    }

    private var reviewSection: some View {
        Section("Review transaction") {
            Label {
                Text(shortcut.label)
            } icon: {
                PocketCategoryGlyph(key: category.icon, custom: category.customIconPNG, size: 30)
            }
            Text(ringgit(Int(shortcut.minor))).font(.largeTitle.weight(.bold)).monospacedDigit()
            Text(reviewSubtitle).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder
    private var accountSection: some View {
        Section("Account") {
            if lazyMode {
                Text(shortcut.kind == .income ? "Income goes to Savings." : "Daily Use first; Savings only if fallback is enabled.")
            } else if shortcut.useDefaultAccount && !pendingReconfirmation {
                Text(confirmedAccountName)
            } else {
                Picker("Account", selection: $choice) {
                    Text("Select account").tag(Optional<UUID>.none)
                    ForEach(eligible) { Text($0.name).tag(Optional($0.id)) }
                }
                if shortcut.useDefaultAccount && pendingReconfirmation {
                    Text("Reconfirm the default account after switching to Detailed Mode. This step does not record a transaction.").font(.footnote)
                    Button("Confirm Default Account", action: confirmDefault).disabled(!validChoice)
                }
            }
        }
    }
    private var recordButton: some View {
        Button(recordTitle, action: requestRecord)
            .frame(maxWidth: .infinity)
            .buttonStyle(.glassProminent)
            .disabled(!mayRecord)
    }
    private var reviewForm: some View {
        Form {
            reviewSection
            accountSection
            recordButton
        }
    }
    var body: some View {
        NavigationStack {
            reviewForm
                .navigationTitle("Review Shortcut")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly) } }
                .confirmationDialog("Monthly budget exceeded", isPresented: $showBudgetWarning, titleVisibility: .visible) {
                    Button("Continue") { record() }
                    // Keep Cancel visible in an anchored confirmation dialog.
                    Button("Cancel") { showBudgetWarning = false }
                } message: { Text(budgetWarning) }
                .sheet(item:$cloudReview){review in UnifiedPocketReviewSheet(review:review,onFinish:{problem in if let problem{error=problem}else{dismiss()}})}
                .alert("Unable to record shortcut", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("OK", role: .cancel) { error = nil } } message: { Text(error ?? "") }
        }
    }
}
