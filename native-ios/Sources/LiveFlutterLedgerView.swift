#if SMART_POCKET_PERSONAL_IOS
import SwiftUI
import FirebaseFirestore

// Shared cloud view: separate from the imported personal ledger; no write calls.
@MainActor
struct LiveFlutterLedgerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let source: FirebaseFlutterBackupSource
    let ownerUID: String
    @State private var projection = FlutterReadProjection()
    @State private var selection = FlutterReadCollection.accounts
    @State private var drafts: [LiveLedgerDraft] = []
    @State private var draftStore: LiveLedgerDraftStore?
    @State private var draftEntry = false
    @State private var kind = "expense"
    @State private var amount = ""
    @State private var note = ""
    @State private var errorMessage: String?
    @State private var pendingDelete: LiveLedgerDraft?

    private var verified: Bool { source.currentUID == ownerUID }
    private var current: FlutterReadSlice? { projection.slices[selection] }
    private var displayRows: [FlutterReadRow] {
        guard verified, projection.owner == ownerUID, let current else { return [] }
        return current.availability == .serverObserved ? current.rows : current.lastServerRows
    }
    private func status(_ availability: FlutterReadAvailability?) -> String {
        switch availability {
        case .serverObserved: "Server verified"
        case .cached: "Offline / cached – last verified data"
        case .pendingWrites: "Updates pending – last verified data"
        case .overLimit: "Too many records for this view – not a complete ledger"
        case .unavailable: "Connection unavailable – last verified data"
        default: "Waiting for the server"
        }
    }
    private func label(_ value: FlutterReadCollection) -> String {
        switch value {
        case .assetProfiles: "Assets"
        case .accounts: "Accounts"
        case .transactions: "Transactions"
        case .categories: "Categories"
        case .budgets: "Budgets"
        case .shortcuts: "Shortcuts"
        }
    }
    private func rowTitle(_ row: FlutterReadRow) -> String {
        for field in ["name", "label", "note", "type", "month"] {
            if let value = row.fields[field] as? String, !value.isEmpty { return value }
        }
        return label(row.key.collection)
    }
    private func money(_ row: FlutterReadRow) -> String? {
        guard row.issues.isEmpty else { return nil }
        let key = row.key.collection == .accounts ? "balance" : row.key.collection == .assetProfiles ? "total_asset" : "amount"
        guard let amount = row.fields[key] as? NSNumber,
              let decimal = Decimal(string: amount.stringValue, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return decimal.formatted(.currency(code: "MYR").locale(Locale(identifier: "en_MY")))
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Live Flutter ledger", systemImage: "icloud")
                        .font(.headline)
                    Text("Read-only cloud view. Your imported iPhone ledger is separate. Drafts are never automatically posted.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("Collection", selection: $selection) {
                        ForEach(FlutterReadCollection.allCases, id: \.self) { value in Text(label(value)).tag(value) }
                    }
                    Label(status(current?.availability), systemImage: current?.availability == .serverObserved ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(current?.availability == .serverObserved ? PocketPalette.positive : Color.secondary)
                    if let last = current?.lastServerObservation {
                        let dateText: String = last.formatted(date: .abbreviated, time: .shortened)
                        Text("Last verified: " + dateText).font(.caption)
                    }
                    if current?.availability != .serverObserved && !displayRows.isEmpty {
                        Text("Stale snapshot – no totals or transactions are being committed.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if verified, projection.owner == ownerUID {
                    Section(label(selection)) {
                        if displayRows.isEmpty { Text("No verified rows to show.").foregroundStyle(.secondary) }
                        ForEach(displayRows, id: \.key) { row in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(rowTitle(row))
                                    if (row.key.collection == .accounts || row.key.collection == .categories), row.fields["archived"] as? Bool == true {
                                        Text("Archived - retained for history").font(.caption).foregroundStyle(.secondary)
                                    }
                                    if !row.issues.isEmpty {
                                        Text("Needs review").font(.caption).foregroundStyle(PocketPalette.negative)
                                    } else if let stamp = row.fields["datetime"] as? Timestamp {
                                        let dateText: String = stamp.dateValue().formatted(date: .abbreviated, time: .shortened)
                                        Text(dateText).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let value = money(row) { Text(value).monospacedDigit() }
                            }
                        }
                    }
                    Section("Local drafts · not posted") {
                        Button("Add offline draft", systemImage: "plus") { kind = "expense"; amount = ""; note = ""; draftEntry = true }
                            .disabled(draftStore == nil)
                        ForEach(drafts) { draft in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(draft.note.isEmpty ? draft.kind.capitalized : draft.note)
                                    Text(draft.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ringgit(Int(draft.minor))).monospacedDigit()
                                Button("Discard draft", systemImage: "trash") { pendingDelete = draft }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                            }
                        }
                        Text("Posting is not enabled in this build. The next stage will require connection and explicit review; a draft does not reduce an account balance.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else { Text("Session not verified. No cloud data is displayed.").foregroundStyle(.secondary) }
                if let errorMessage { Text(errorMessage).foregroundStyle(PocketPalette.negative).font(.footnote) }
            }
            .navigationTitle("Live ledger")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { start() }
        .onDisappear { source.endFlutterReadTrial(); projection.clear(); drafts = []; draftStore = nil }
        .onChange(of: phase) { _, value in
            if value == .active && !verified {
                source.endFlutterReadTrial(); projection.clear(); drafts = []; draftStore = nil
            }
        }
        .overlay { if phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea().accessibilityHidden(true) } }
        .sheet(isPresented: $draftEntry) {
            NavigationStack {
                Form {
                    Picker("Type", selection: $kind) { Text("Expense").tag("expense"); Text("Income").tag("income") }
                    TextField("Amount (MYR)", text: $amount).keyboardType(.decimalPad)
                    TextField("Note (optional)", text: $note)
                    Text("Only a local draft will be saved. No account balance is changed.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.navigationTitle("New draft")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { draftEntry = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save draft") { saveDraft() }.disabled(Stage1Ledger.parseMinor(amount) == nil || note.utf8.count > 512 || !verified)
                    }
                }
            }
        }
        .confirmationDialog("Discard this local draft?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible, presenting: pendingDelete) { draft in
            Button("Discard draft", role: .destructive) {
                do { try draftStore?.remove(draft.id, verifiedUID: source.currentUID); refreshDrafts() }
                catch { errorMessage = "Draft could not be removed. No cloud changes were made." }
                pendingDelete = nil
            }
        }
    }
    private func start() {
        guard verified else { return }
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            draftStore = LiveLedgerDraftStore(fileURL: directory.appendingPathComponent("SmartPocketLiveDrafts", isDirectory: true).appendingPathComponent("drafts.json"), ownerUID: ownerUID)
            refreshDrafts()
            try source.beginSharedLedgerRead { value in
                projection = value
                if value.owner == nil { drafts = []; draftStore = nil; draftEntry = false }
            }
        } catch { errorMessage = "Could not verify the live ledger session. No financial data was changed." }
    }
    private func refreshDrafts() {
        do { drafts = try draftStore?.load(verifiedUID: source.currentUID) ?? [] }
        catch { drafts = []; draftStore = nil; errorMessage = "Protected local drafts are unavailable." }
    }
    private func saveDraft() {
        guard verified, let draftStore, let minor = Stage1Ledger.parseMinor(amount), minor > 0 else { return }
        do {
            try draftStore.append(.init(id: UUID(), createdAt: .now, kind: kind, minor: minor, note: note), verifiedUID: source.currentUID)
            refreshDrafts(); draftEntry = false
        } catch { errorMessage = "Draft could not be saved." }
    }
}
#endif
