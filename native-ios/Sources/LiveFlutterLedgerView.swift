#if SMART_POCKET_PERSONAL_IOS || (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR)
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
    @State private var confirmDraftSave = false
    @State private var confirmDraftCancel = false
    @State private var kind = "expense"
    @State private var amount = ""
    @State private var note = ""
    @State private var errorMessage: String?
    @State private var pendingDelete: LiveLedgerDraft?
    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
    @State private var gateway:LiveGatewayCommandService?
    @State private var composer:GatewayComposerRequest?
    @State private var reviewing:GatewayEnvelope?
    @State private var reviewText=""
    @State private var reviewedDraft:UUID?
    @State private var pending:[LiveGatewayPending]=[]
    @State private var commandBusy=false
    @State private var commandNotice:String?
    #endif

    private var hostedCandidate:Bool{
        #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
        return source.hostedGatewayCandidateConfigured
        #else
        return false
        #endif
    }
    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
    private func gatewayAccess()async->GatewayReviewAuthority?{
        #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
        return .verified(epoch:await source.readDemoGatewayEpoch(),hostedRelease:nil,profile:nil)
        #elseif SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
        return await source.readHostedGatewayAccess()
        #else
        return nil
        #endif
    }
    #endif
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
        case .recurringPlans: "Recurring plans"
        }
    }
    private func rowTitle(_ row: FlutterReadRow) -> String {
        for field in ["name", "label", "note", "type", "month"] {
            if let value = row.fields[field] as? String, !value.isEmpty { return value }
        }
        return label(row.key.collection)
    }
    private func money(_ row: FlutterReadRow) -> String? {
        guard row.issues.isEmpty, row.key.collection != .assetProfiles else { return nil }
        // asset_profiles is the old derived display cache, never another balance.
        let key = row.key.collection == .accounts ? "balance" : "amount"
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
                    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                    Text(gateway == nil ? "Read-only cloud view. Your imported iPhone ledger is separate." : (hostedCandidate ? "Shared cloud ledger candidate. Only reviewed commands use the trusted gateway; imported iPhone ledger is separate.":"Synthetic shared cloud ledger. Only reviewed commands use the trusted gateway; imported iPhone ledger is separate.")).font(.footnote).foregroundStyle(.secondary)
                    #else
                    Text("Read-only cloud view. Your imported iPhone ledger is separate. Drafts are never automatically posted.").font(.footnote).foregroundStyle(.secondary)
                    #endif
                    Picker("Collection", selection: $selection) {
                        ForEach(FlutterReadCollection.allCases, id: \.self) { value in Text(label(value)).tag(value) }
                    }.accessibilityIdentifier("cloud.collection")
                    Label(status(current?.availability), systemImage: current?.availability == .serverObserved ? "checkmark.circle" : "exclamationmark.circle")
                        .foregroundStyle(current?.availability == .serverObserved ? PocketPalette.positive : Color.secondary)
                    if let last = current?.lastServerObservation {
                        let dateText: String = last.formatted(date: .abbreviated, time: .shortened)
                        Text("Last verified: " + dateText).font(.caption)
                    }
                    if selection == .transactions,let page=current?.pageOrdinal {
                        Text("Transaction history page "+String(page)+". Independently verified page, not the full ledger or a total.").font(.caption).foregroundStyle(.secondary)
                        HStack{
                            Button("Previous page"){source.navigateHistory(next:false)}.disabled(current?.pageHasPrevious != true)
                            Spacer()
                            Button("Next page"){source.navigateHistory(next:true)}.disabled(current?.pageHasNext != true)
                        }
                    }
                    if current?.availability != .serverObserved && !displayRows.isEmpty {
                        Text("Stale snapshot – no totals or transactions are being committed.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if verified, projection.owner == ownerUID {
                    Section(label(selection)) {
                        #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                        if gateway != nil && current?.availability == .serverObserved {
                            ForEach(LiveGatewayAction.additions(selection)) { action in
                                Button(action.rawValue,systemImage:"plus"){composer = .init(action:action,row:nil,draft:nil)}.disabled(commandBusy)
                                    .accessibilityIdentifier("cloud.new."+action.id)
                            }
                        }
                        #endif
                        if displayRows.isEmpty { Text("No verified rows to show.").foregroundStyle(.secondary) }
                        ForEach(displayRows, id: \.key) { row in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(rowTitle(row))
                                    if row.key.collection == .assetProfiles {Text("Derived profile cache, not another account balance").font(.caption).foregroundStyle(.secondary)}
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
                                #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                                if gateway != nil && current?.availability == .serverObserved {
                                    let actions=LiveGatewayAction.actions(row)
                                    if actions.isEmpty {Text("Review only").font(.caption).foregroundStyle(.secondary)}
                                    else {Menu {ForEach(actions){action in Button(action.rawValue){composer = .init(action:action,row:row,draft:nil)}}} label:{Image(systemName:"ellipsis.circle").font(.title3)}
                                        .disabled(commandBusy).accessibilityIdentifier("cloud.row."+row.key.documentID).accessibilityLabel("Actions for "+rowTitle(row))}
                                }
                                #endif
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
                                #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                                if gateway != nil && !pending.contains(where:{$0.id==draft.id.uuidString}) {
                                    Button("Review and post",systemImage:"checkmark.circle"){composer = .init(action:.addTransaction,row:nil,draft:draft)}.disabled(commandBusy || current?.availability != .serverObserved).buttonStyle(.borderless)
                                }
                                #endif
                                Button("Discard draft", systemImage: "trash") { pendingDelete = draft }
                                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                                    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                                    .disabled(pending.contains(where:{$0.id==draft.id.uuidString && ($0.state == .unknown || $0.state == .prepared)}))
                                    #endif
                            }
                        }
                        #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                        Text(gateway == nil ? "Posting is disabled." : "A draft is not posted until you review and confirm online. Unknown outcomes use the original operation, not a new transaction.").font(.caption).foregroundStyle(.secondary)
                        #else
                        Text("Posting is not enabled in this build. The next stage will require connection and explicit review; a draft does not reduce an account balance.").font(.caption).foregroundStyle(.secondary)
                        #endif
                    }
                    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                    if gateway != nil {
                        Section("Cloud command status") {
                            if let commandNotice {Text(commandNotice).accessibilityIdentifier("cloud.command.notice")}
                            if commandBusy{ProgressView("Checking server")}
                            ForEach(pending){ item in
                                HStack {VStack(alignment:.leading){Text(item.envelope.route.rawValue);Text(item.state.rawValue.capitalized).font(.caption)};Spacer()
                                    if item.envelope.isLegacyUnfenced && (item.state == .unknown || item.state == .prepared) {
                                        Text("Pre-cutover operation: receipt review required; cannot resend").font(.caption)
                                    } else if item.state == .unknown || item.state == .prepared {
                                        Button("Check / retry same operation"){reviewing=item.envelope;reviewText="Verify the same saved operation. No duplicate command will be created.";reviewedDraft=drafts.first(where:{$0.id.uuidString==item.id})?.id}.disabled(commandBusy)
                                    } else {
                                        VStack {Text(item.state == .confirmed ? "Server confirmed":"Review rejected").font(.caption)
                                            if !drafts.contains(where:{$0.id.uuidString==item.id}){
                                                Button("Dismiss status") {do {try gateway?.journal.discardTerminal(item.id,actor:source.currentUID);refreshPending()}catch{commandNotice="Could not clear local status."}}.buttonStyle(.borderless).disabled(commandBusy)
                                            }
                                        }
                                    }
                                }
                            }
                            Button("Preview backup integrity"){composer = .init(action:.backup,row:nil,draft:nil)}.disabled(commandBusy)
                            Text("Cloud restore is disabled; account email and password are managed separately.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    #endif
                } else { Text("Session not verified. No cloud data is displayed.").foregroundStyle(.secondary) }
                if let errorMessage { Text(errorMessage).foregroundStyle(PocketPalette.negative).font(.footnote) }
            }
            .navigationTitle("Live ledger")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { start() }
        .onDisappear { source.endFlutterReadTrial(); projection.clear(); drafts = []; draftStore = nil
            #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
            gateway=nil;pending=[];composer=nil;reviewing=nil
            #endif
        }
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
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { confirmDraftCancel = true } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save draft") { confirmDraftSave = true }.disabled(Stage1Ledger.parseMinor(amount) == nil || note.utf8.count > 512 || !verified)
                    }
                }
                .alert("Save this local draft?",isPresented:$confirmDraftSave) {
                    Button("Save draft"){saveDraft()};Button("Keep Editing",role:.cancel){}
                } message:{Text("The draft is stored only on this device; no balance or cloud record will change.")}
                .alert("Discard changes?",isPresented:$confirmDraftCancel) {
                    Button("Discard",role:.destructive){draftEntry=false};Button("Keep Editing",role:.cancel){}
                } message:{Text("No draft will be saved.")}
            }
        }
        #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
        .sheet(item:$composer){request in
            LiveGatewayComposer(request:request,projection:projection,owner:ownerUID,hostedCandidate:hostedCandidate,authority:{ await gatewayAccess() },preview:{ envelope in
                guard let gateway else{return .init(outcome:.blocked,reason:"sessionChanged")}
                return await gateway.execute(envelope,confirmed:true)
            },onReview:{envelope,text,draft in
                reviewText=text;reviewedDraft=draft;reviewing=envelope
            })
        }
        .alert("Confirm cloud command",isPresented:Binding(get:{reviewing != nil && composer == nil},set:{if !$0{reviewing=nil}}),presenting:reviewing){envelope in
            Button("Confirm online"){Task{await submit(envelope,draft:reviewedDraft)}}.accessibilityIdentifier("cloud.confirm")
            Button("Cancel",role:.cancel){reviewing=nil;reviewedDraft=nil}
        } message:{_ in Text(reviewText)}
        #endif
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
            let onUpdate:(FlutterReadProjection)->Void = { value in
                projection=value
                if value.owner == nil { drafts=[];draftStore=nil;draftEntry=false
                    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
                    gateway=nil;pending=[];composer=nil;reviewing=nil
                    #endif
                }
            }
            #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
            if source.sharedCommandDemoEnabled {
                try source.beginDemoSharedLedgerRead(onUpdate:onUpdate)
                let journal=LiveGatewayJournal(url:directory.appendingPathComponent("SmartPocketDemoCloudCommands",isDirectory:true).appendingPathComponent("journal.json"),owner:ownerUID)
                gateway=try source.demoCommandService(journal:journal)
                refreshPending()
            } else {throw FlutterCloudBackupError.sessionChanged}
            #else
            try source.beginSharedLedgerRead(onUpdate:onUpdate)
            #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
            if source.hostedGatewayCandidateConfigured {
                let journal=LiveGatewayJournal(url:directory.appendingPathComponent("SmartPocketHostedCloudCommands",isDirectory:true).appendingPathComponent("journal.json"),owner:ownerUID)
                gateway=try source.hostedCommandService(journal:journal)
                refreshPending()
            }
            #endif
            #endif
        } catch { errorMessage = "Could not verify the live ledger session. No financial data was changed." }
    }
    #if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
    private func refreshPending(){
        do { pending=try gateway?.journal.list(actor:source.currentUID) ?? [] }
        catch{pending=[];gateway=nil;commandNotice="Protected command journal unavailable. Cloud posting disabled."}
    }
    private func submit(_ envelope:GatewayEnvelope,draft:UUID?) async {
        guard !commandBusy,let gateway,verified else{return};commandBusy=true;reviewing=nil;defer{commandBusy=false;refreshPending()}
        let result=await gateway.execute(envelope,confirmed:true)
        guard verified else{return}
        switch result.outcome{
        case .accepted,.replay:
            if let draft{do{try draftStore?.remove(draft,verifiedUID:source.currentUID);refreshDrafts()}catch{errorMessage="Server confirmed; local draft retained. Do not repost."}}
            commandNotice="Server confirmed. Waiting for verified ledger update."
            if envelope.route.readOnly,let bytes=result.response,let data=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any] {
                if let state=data["status"] as? String{commandNotice="Backup integrity: "+state+". No restore was performed."}
                else if let amount=data["totalMinor"] as? NSNumber{commandNotice="Server asset total: "+ringgit(amount.intValue)}
            }
        case .unknown:commandNotice="Outcome uncertain. Verify the same saved operation only. Do not create a duplicate."
        case .rejected:commandNotice="Server rejected the reviewed command. Refresh and inspect current records before a new command."
        case .blocked:commandNotice="No confirmed change. Check connection, owner session, gateway authority and protected command journal. Never replace a pending operation with a new one."
        }
    }
    #endif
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
