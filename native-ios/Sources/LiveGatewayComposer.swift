#if (DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR) || (SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck))
import SwiftUI
import FirebaseFirestore
import CoreFoundation

// Converts exact server-observed Flutter documents to the reviewed gateway
// contract. Never manufactures revisions or edits a legacy adjustment trace.
enum LiveGatewayRows {
    static func minor(_ value:Any?) -> Int64? {FlutterLegacyProjection.minor(value)}
    static func millis(_ value:Any?) -> Int64? {
        guard let t=value as? Timestamp else{return nil}
        return FlutterLegacyProjection.millis(seconds:t.seconds,nanoseconds:Int32(t.nanoseconds))
    }
    static func posting(_ row: FlutterReadRow) -> SharedLedgerRecord? {
        let d=row.fields
        guard row.issues.isEmpty,!FlutterLegacyProjection.present(d,"_id") || d["_id"] as? String==row.key.documentID,
              d["user_id"] as? String==row.key.uid,
              let rev=d["command_revision"] as? String,SharedLedgerCommand.validID(rev),
              let kind=d["type"] as? String,["expense","income","transfer"].contains(kind),
              let amount=minor(d["amount"]),amount>0,let account=d["account_id"] as? String,
              let cat=d["category_id"] as? String,let when=millis(d["datetime"]),
              !FlutterLegacyProjection.present(d,"note") || d["note"] is String,
              !FlutterLegacyProjection.present(d,"to_account_id") || d["to_account_id"] is String else{return nil}
        for alias in ["categoryId","category"] where FlutterLegacyProjection.present(d,alias) {
            guard d[alias] as? String==cat else{return nil}
        }
        guard let a=FlutterLegacyProjection.split(d,"splits"),let b=FlutterLegacyProjection.split(d,"split_details"),
              !(FlutterLegacyProjection.present(d,"splits") && FlutterLegacyProjection.present(d,"split_details")) || a==b else{return nil}
        let allocations=FlutterLegacyProjection.present(d,"splits") ? a:b
        let p=SharedLedgerPosting(kind:kind,amount:amount,account:account,target:d["to_account_id"] as? String,
                                  category:cat,eventMillis:when,note:d["note"] as? String ?? "",allocations:allocations)
        // Trust only server-stored revision (including legacy_tx_*); the backend
        // checks raw fingerprint before writes. Never generate a legacy revision.
        guard (try? p.effect()) != nil else{return nil};return .init(revision:rev,posting:p)
    }
    static func accounts(_ rows:[FlutterReadRow]) -> SharedAccountChoiceProjection {
        let mapped=rows.compactMap { row -> SharedChoiceAccount? in
            let d=row.fields;guard row.issues.isEmpty,d["user_id"] as? String==row.key.uid,let amount=minor(d["balance"]) else{return nil}
            return .init(docID:row.key.documentID,storedID:d["_id"] as? String,label:d["name"] as? String ?? row.key.documentID,
                         tag:d["tag"] as? String ?? "",type:d["type"] as? String ?? "",kind:d["kind"] as? String ?? "",balanceMinor:amount,
                         archived:d["archived"] as? Bool == true,virtual:d["is_virtual"] as? Bool == true)
        }
        guard mapped.count==rows.count else{return .init(active:[],requiresReview:true,history:mapped)}
        return SharedAccountChoicePolicy.choices(mapped)
    }
}

enum LiveGatewayAction: String, CaseIterable, Identifiable {
    case addTransaction="Add transaction", editTransaction="Edit transaction", deleteTransaction="Delete transaction"
    case opening="Opening balance / new account", adjustment="Adjust balance", valuation="Investment valuation"
    case archiveAccount="Archive account", deleteAccount="Delete unused account"
    case addCategory="Add category", editCategory="Edit category", archiveCategory="Archive category", deleteCategory="Delete unused category", reassignCategory="Reassign then archive"
    case budget="Set budget", deleteBudget="Delete budget", shortcut="Save shortcut", deleteShortcut="Delete shortcut", executeShortcut="Run shortcut"
    case recurring="Save recurring plan", pauseRecurring="Pause recurring plan", pauseLegacyRecurring="Review and pause legacy plan", resumeRecurringFuture="Review future schedule", backup="Preview backup integrity", assets="Verify asset total"
    var id:String{rawValue}
    var needsConfirmation:Bool{true}
    static func additions(_ collection:FlutterReadCollection)->[Self]{ switch collection {
    case .transactions: [.addTransaction];case .accounts:[.opening];case .categories:[.addCategory];case .budgets:[.budget];case .shortcuts:[.shortcut];case .recurringPlans:[.recurring];case .assetProfiles:[.assets]
    }}
    static func actions(_ row:FlutterReadRow)->[Self] {
        let d=row.fields
        if row.key.collection == .recurringPlans {
            guard d["user_id"] as? String==row.key.uid,d["_id"] as? String==row.key.documentID,
                  GatewayAuthority.positive(d["version"]) != nil else{return []}
            let state=(d["recurring_migration"] as? [String:Any])?["state"] as? String
            if d["active"] as? Bool==false && (d["recurring_pause_review"] as? Bool==true || state=="pausedReview") {
                return [.resumeRecurringFuture]
            }
            if d["gateway_recurrence_reviewed"] as? Bool != true && (state==nil || state=="legacy") {return [.pauseLegacyRecurring]}
        }
        guard row.issues.isEmpty else{return []}
        switch row.key.collection {
        case .transactions: return LiveGatewayRows.posting(row) == nil ? []:[.editTransaction,.deleteTransaction]
        case .accounts:
            guard d["balance_revision"] is String, d["archived"] as? Bool  != true else{return []}
            let inv=d["type"] as? String=="investment" || d["kind"] as? String=="investment"
            return (inv ? [Self.valuation]:[Self.adjustment]) + (LiveGatewayRows.minor(d["balance"])==0 ? [.archiveAccount,.deleteAccount]:[])
        case .categories: return (d["mutation_revision"] is String && d["archived"] as? Bool  != true ? [Self.editCategory]:[]) + [.archiveCategory,.reassignCategory,.deleteCategory]
        case .budgets: return d["mutation_revision"] is String ? [.budget,.deleteBudget]:[]
        case .shortcuts: return d["mutation_revision"] is String ? [.executeShortcut,.shortcut,.deleteShortcut]:[]
        case .recurringPlans: return d["gateway_recurrence_reviewed"] as? Bool == true && GatewayAuthority.positive(d["version"]) != nil ? [.recurring,.pauseRecurring]:[]
        case .assetProfiles:return [.assets]
        }
    }
}
struct GatewayComposerRequest:Identifiable {
    let id=UUID();let action:LiveGatewayAction;let row:FlutterReadRow?;let draft:LiveLedgerDraft?
}
@MainActor struct LiveGatewayComposer:View {
    @Environment(\.dismiss) private var dismiss
    let request:GatewayComposerRequest;let projection:FlutterReadProjection;let owner:String
    let hostedCandidate:Bool
    let authority:() async -> GatewayReviewAuthority?
    @State private var observedAccess:GatewayReviewAuthority?
    @State private var reviewedAccess:GatewayReviewAuthority?
    let preview:(GatewayEnvelope) async -> GatewayResult
    let onReview:(GatewayEnvelope,String,UUID?)->Void
    @State private var operation:String;@State private var recordID:String
    @State private var kind="expense";@State private var label="";@State private var amount="";@State private var note=""
    @State private var account="";@State private var target="";@State private var category="";@State private var provider="";@State private var accountType="bank";@State private var tag="daily_use";@State private var liquid=true
    @State private var icon="";@State private var date=Date();@State private var start=Date();@State private var end=Date().addingTimeInterval(86400*365);@State private var interval="30";@State private var active=true
    @State private var lazy=false;@State private var pool="";@State private var busy=false;@State private var alert:String?
    @State private var confirmCancel=false
    @State private var reviewedEpoch:Int64?
    @FocusState private var keyboardFocus:Bool
    private var d:[String:Any]{request.row?.fields ?? [:]}
    private var old:SharedLedgerRecord?{request.row.flatMap(LiveGatewayRows.posting)}
    private var accounts:SharedAccountChoiceProjection{LiveGatewayRows.accounts(projection.slices[.accounts]?.rows ?? [])}
    private var categoryRows:[FlutterReadRow]{projection.slices[.categories]?.rows.filter {$0.issues.isEmpty && $0.fields["archived"] as? Bool  != true && $0.fields["type"] as? String == kind} ?? []}
    private var isTxn:Bool{[.addTransaction,.editTransaction,.deleteTransaction].contains(request.action)}
    private var isPlan:Bool{[.recurring,.pauseRecurring,.pauseLegacyRecurring,.resumeRecurringFuture].contains(request.action)}
    private var planFields:Bool{[.recurring,.resumeRecurringFuture].contains(request.action)}
    private var shortcutRun:Bool{request.action == .executeShortcut}
    private var legacyReview:Bool{[.pauseLegacyRecurring,.resumeRecurringFuture].contains(request.action)}
    private var amountMinor:Int64?{Stage1Ledger.parseMinor(amount)}
    private var oldSplit:Bool{!(old?.posting.allocations.isEmpty ?? true)}
    private var historicalRoute:Bool{
        guard let p=old?.posting else{return false}
        let refs=Set([p.account]+(p.target.map{[$0]} ?? [])+Array(p.allocations.keys))
        let active=Set(accounts.active.map{ $0.docID })
        return !refs.isSubset(of:active)
    }
    private var preserveFinancialFields:Bool{action == .editTransaction && (oldSplit || historicalRoute)}
    private var eventMillis:Int64{
        // Reuse the exact reviewed integer when the DatePicker has not changed.
        // Date stores a Double; round-tripping may otherwise move by one ms.
        if let p=old?.posting,date==Date(timeIntervalSince1970:Double(p.eventMillis)/1000){return p.eventMillis}
        return Int64((date.timeIntervalSince1970*1000).rounded(.down))
    }
    private var action:LiveGatewayAction{request.action}
    init(request:GatewayComposerRequest,projection:FlutterReadProjection,owner:String,hostedCandidate:Bool,authority:@escaping() async->GatewayReviewAuthority?,preview:@escaping(GatewayEnvelope) async->GatewayResult,onReview:@escaping(GatewayEnvelope,String,UUID?)->Void){
        self.request=request;self.projection=projection;self.owner=owner;self.hostedCandidate=hostedCandidate;self.authority=authority;self.preview=preview;self.onReview=onReview
        _operation=State(initialValue:request.draft?.id.uuidString ?? UUID().uuidString)
        _recordID=State(initialValue:request.action == .executeShortcut ? UUID().uuidString:(request.row?.key.documentID ?? UUID().uuidString))
    }
    private func string(_ key:String)->String{d[key] as? String ?? ""}
    private func nullable(_ s:String)->Any{s.isEmpty ? NSNull() as Any:s}
    private func timestamp(_ key:String)->Date?{(d[key] as? Timestamp)?.dateValue()}
    private func asDay(_ date:Date)->String{let f=DateFormatter();f.calendar=Calendar(identifier:.gregorian);f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur");f.dateFormat="yyyy-MM-dd";return f.string(from:date)}
    private func month(_ date:Date)->String{String(asDay(date).prefix(7))}
    private func moneyText(_ value:Int64)->String{NSDecimalNumber(decimal:Decimal(value)/100).stringValue}
    var body:some View{
        NavigationStack{Form{
            Section{Label(hostedCandidate ? "Shared cloud ledger candidate":"Synthetic cloud ledger",systemImage:"icloud");Text("Review this exact command before posting. Your imported iPhone ledger is separate. No offline automatic posting.").font(.caption)
                if hostedCandidate {
                    Text(observedAccess?.hostedBinding?.mode.rawValue.capitalized ?? "Server mode unavailable").font(.caption)
                }
            }
            typeAndMetadataFields
            amountAndRoutingFields
            noteAndScheduleFields
            reviewNotes
        }.scrollDismissesKeyboard(.interactively).disabled(busy).navigationTitle(action.rawValue).toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){confirmCancel=true}.disabled(busy)};ToolbarItem(placement:.confirmationAction){Button(lazy ? "Preview":"Review"){Task{await review()}}.disabled(busy).accessibilityIdentifier("cloud.review")};ToolbarItemGroup(placement:.keyboard){Spacer();Button("Done"){keyboardFocus=false}.accessibilityIdentifier("cloud.keyboard.done")}}
        .onAppear{load()}.task{
            if hostedCandidate {
                observedAccess=await authority()
                if (action == .addTransaction || shortcutRun),let mode=observedAccess?.hostedBinding?.mode {lazy=mode == .lazy}
            }
        }.alert("Discard changes?",isPresented:$confirmCancel){Button("Discard",role:.destructive){dismiss()};Button("Keep Editing",role:.cancel){}} message:{Text("No cloud change will be made.")}}
    }
    @ViewBuilder private var typeAndMetadataFields:some View {
            if [LiveGatewayAction.addTransaction,.editTransaction,.recurring,.resumeRecurringFuture,.shortcut].contains(action) {
                Picker("Type",selection:$kind){Text("Expense").tag("expense");Text("Income").tag("income");if action != .shortcut && !(hostedCandidate && action == .addTransaction && observedAccess?.hostedBinding?.mode != .detailed){Text("Transfer").tag("transfer")}}
                    .disabled(preserveFinancialFields).accessibilityIdentifier("cloud.kind")
            }
            if [.addCategory,.editCategory,.reassignCategory].contains(action){
                if action != .reassignCategory{TextField("Category name",text:$label);Picker("Type",selection:$kind){Text("Expense").tag("expense");Text("Income").tag("income")}.disabled(action == .editCategory);TextField("Icon key (optional)",text:$icon)}
                else{Picker("Reassign to",selection:$category){Text("Choose").tag("");ForEach(categoryRows.filter{$0.key.documentID != request.row?.key.documentID},id:\.key){row in Text(row.fields["name"] as? String ?? row.key.documentID).tag(row.key.documentID)}}}
            }
            if action == .opening {TextField("Account name",text:$label);TextField("Provider",text:$provider);Picker("Account type",selection:$accountType){ForEach(["cash","bank","ewallet","investment"],id:\.self){Text($0).tag($0)}};Picker("Pool tag",selection:$tag){ForEach(["daily_use","savings","investment"],id:\.self){Text($0).tag($0)}};Toggle("Liquid",isOn:$liquid).disabled(accountType == "investment")}
    }
    @ViewBuilder private var amountAndRoutingFields:some View {
            if [.addTransaction,.editTransaction,.opening,.adjustment,.valuation,.budget,.shortcut,.recurring,.resumeRecurringFuture].contains(action){TextField(action == .adjustment || action == .valuation ? "New total balance (MYR)":"Amount (MYR)",text:$amount).keyboardType(.decimalPad).focused($keyboardFocus).accessibilityIdentifier("cloud.amount").disabled(preserveFinancialFields)}
            if [.shortcut,.recurring,.resumeRecurringFuture].contains(action){TextField("Name",text:$label)}
            if shortcutRun {Text("Saved shortcut: "+label);Text("Amount: "+amount+" MYR");Text("Type: "+kind.capitalized)}
            if (action == .addTransaction || shortcutRun) && kind != "transfer" {if !hostedCandidate{Toggle("Lazy allocation",isOn:$lazy)};if lazy{Picker("Pool",selection:$pool){Text("Default").tag("");Text("Daily use").tag("daily_use");Text("Savings").tag("savings");if shortcutRun{Text("Investment").tag("investment")}}}}
            if [.addTransaction,.editTransaction,.recurring,.resumeRecurringFuture,.executeShortcut].contains(action) && !lazy {
                Picker("Account",selection:$account){Text("Choose").tag("");if historicalRoute,let prior=old?.posting.account,!accounts.ordinarySources.contains(where:{$0.docID==prior}){Text(accounts.history.first(where:{$0.docID==prior})?.label ?? prior).tag(prior)};ForEach(accounts.ordinarySources,id:\.docID){a in Text(a.label).tag(a.docID)}}.accessibilityIdentifier("cloud.account").disabled(preserveFinancialFields)
                if kind == "transfer" {Picker("To account",selection:$target){Text("Choose").tag("");if historicalRoute,let prior=old?.posting.target,!accounts.active.contains(where:{$0.docID==prior}){Text(accounts.history.first(where:{$0.docID==prior})?.label ?? prior).tag(prior)};ForEach(accounts.active.filter{$0.docID != account},id:\.docID){a in Text(a.label).tag(a.docID)}}.disabled(preserveFinancialFields)}
            }
            if [.addTransaction,.editTransaction,.shortcut,.recurring,.resumeRecurringFuture].contains(action) && kind != "transfer" {Picker("Category",selection:$category){Text("Choose").tag("");ForEach(categoryRows,id:\.key){row in Text(row.fields["name"] as? String ?? row.key.documentID).tag(row.key.documentID)}}.accessibilityIdentifier("cloud.category")}
    }
    @ViewBuilder private var noteAndScheduleFields:some View {
            if [.addTransaction,.editTransaction,.opening,.adjustment,.valuation,.recurring,.resumeRecurringFuture].contains(action){TextField("Note",text:$note).focused($keyboardFocus).accessibilityIdentifier("cloud.note")}
            if [.addTransaction,.editTransaction,.executeShortcut].contains(action){DatePicker("Date",selection:$date).disabled(historicalRoute);if preserveFinancialFields{Text("Historical routing or split is preserved; financial amounts and references cannot be changed here.").font(.caption)}}
            if action == .budget{DatePicker("Budget month",selection:$date,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!).disabled(request.row != nil)}
            if planFields{DatePicker("Start",selection:$start,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!);DatePicker("End",selection:$end,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!);TextField("Interval (days)",text:$interval).keyboardType(.numberPad);if action != .resumeRecurringFuture {Toggle("Active",isOn:$active)};Text("Malaysia business day. Native does not auto-run occurrences. Reviewed changes affect future days only.").font(.caption)}
    }
    @ViewBuilder private var reviewNotes:some View {
            if [.deleteTransaction,.archiveAccount,.deleteAccount,.archiveCategory,.deleteCategory,.deleteBudget,.deleteShortcut,.pauseRecurring].contains(action){Text("Server will verify current revision, references and business rules. This command cannot silently rewrite history.").font(.footnote)}
            if [.archiveCategory,.reassignCategory].contains(action){Text("Active or unreviewed recurring references must be paused or rebound first; archiving cannot reassign the recurrence or rewrite past postings.").font(.footnote)}
            if legacyReview{Text("The server checks historical receipts without changing them. Pausing or restarting a reviewed schedule never posts missed occurrences, and resuming begins in the future.").font(.footnote)}
            if action == .backup{Text("Integrity preview only; no backup export or restore. Maintenance restore is not available.")}
            if action == .assets{Text("Server-derived totals; no balance changes.")}
            if accounts.requiresReview {Text("Account structure needs review. Server may reject changes.").foregroundStyle(.red)}
            if let alert {Text(alert).foregroundStyle(.red)}
    }
    private func load(){
        if let draft=request.draft{kind=draft.kind;amount=moneyText(draft.minor);note=draft.note;date=draft.createdAt;return}
        if let old{let p=old.posting;kind=p.kind;amount=moneyText(p.amount);account=p.account;target=p.target ?? "";category=p.category;note=p.note;date=Date(timeIntervalSince1970:Double(p.eventMillis)/1000);return}
        guard request.row != nil else{return}
        label=string("name").isEmpty ? string("label"):string("name");if !string("type").isEmpty{kind=string("type")};note=string("note");icon=string("icon")
        if let v=LiveGatewayRows.minor(d["amount"] ?? d["balance"]){amount=moneyText(v)}
        account=string("accountId");target=string("toAccountId");category=isPlan ? string("categoryId"):string("category_id")
        if action == .budget,let dt=DateFormatter.cloudMonth.date(from:string("month")){date=dt}
        if isPlan{start=timestamp("startDate") ?? start;end=timestamp("endDate") ?? end;interval=(d["intervalDays"] as? NSNumber)?.stringValue ?? "";active=d["active"] as? Bool ?? false}
        if shortcutRun{note=label;account=string("default_account_id");pool=string("default_pool_tag")}
        if action == .resumeRecurringFuture {active=true}
    }
    private func envelope(_ route:GatewayRoute,_ extra:[String:Any])->GatewayEnvelope?{
        var fields=extra;fields["owner"]=owner;fields["operation"]=operation
        if route.requiresEpoch {guard let reviewedEpoch else{return nil};fields["authorityEpoch"]=reviewedEpoch}
        return try? .init(route:route,owner:owner,operation:operation,fields:fields,hostedBinding:reviewedAccess?.hostedBinding,hostedReviewedEpoch:reviewedAccess?.hostedBinding==nil ? nil:reviewedAccess?.epoch)
    }
    private func planPayload() -> [String:Any]? {
        guard let v=amountMinor,v>0,!account.isEmpty,!label.isEmpty,let days=Int(interval),days>0,
              asDay(start)<=asDay(end),(kind == "transfer" ? !target.isEmpty:!category.isEmpty) else{return nil}
        return ["type":kind,"label":label,"amount":v,"account":account,"target":kind == "transfer" ? nullable(target):NSNull(),"category":kind == "transfer" ? NSNull():nullable(category),"note":note,"intervalDays":days,"startDay":asDay(start),"endDay":asDay(end),"active":action == .pauseRecurring ? false:active]
    }
    private func build() -> GatewayEnvelope?{
        let id=recordID;let revision=nullable(string("mutation_revision"));let value=amountMinor
        switch action{
        case .addTransaction,.editTransaction,.deleteTransaction,.executeShortcut:
            guard let epoch=reviewedEpoch else{return nil}
            if action == .deleteTransaction{guard let old else{return nil};return try? .ledger(.init(owner:owner,operation:operation,transaction:id,expected:old,desired:nil),authorityEpoch:epoch,hostedBinding:reviewedAccess?.hostedBinding)}
            guard let value,value>0,account != "",(kind == "transfer" ? target != "":category != "") else{return nil}
            let p=SharedLedgerPosting(kind:kind,amount:value,account:account,target:kind == "transfer" ? target:nil,category:kind == "transfer" ? "transfer":category,eventMillis:eventMillis,note:note,allocations:old?.posting.allocations ?? [:])
            let cmd=SharedLedgerCommand(owner:owner,operation:operation,transaction:id,expected:old,desired:p)
            if shortcutRun {
                guard let shortcut=request.row?.key.documentID,let rev=d["mutation_revision"] as? String else{return nil}
                return try? .ledger(cmd,authorityEpoch:epoch,shortcut:(shortcut,rev),hostedBinding:reviewedAccess?.hostedBinding)
            }
            return try? .ledger(cmd,authorityEpoch:epoch,hostedBinding:reviewedAccess?.hostedBinding)
        case .opening:
            guard let value,value>=0,!label.trimmingCharacters(in:.whitespaces).isEmpty,!note.isEmpty else{return nil}
            let meta:[String:Any]=["name":label,"provider":provider,"type":accountType,"isLiquid":accountType == "investment" ? false:liquid,"accountNumber":"","tag":accountType == "investment" ? "investment":tag]
            return envelope(.balance,["account":id,"action":"opening","expected":NSNull(),"target":value,"metadata":meta,"note":note])
        case .adjustment,.valuation:
            guard let value,value>=0,let balance=LiveGatewayRows.minor(d["balance"]),let rev=d["balance_revision"] as? String,!note.isEmpty else{return nil}
            return envelope(.balance,["account":id,"action":action == .valuation ? "investment":"adjustment","expected":["minor":balance,"revision":rev] as [String:Any],"target":value,"metadata":NSNull(),"note":note])
        case .archiveAccount,.deleteAccount:
            guard let rev=d["balance_revision"] as? String else{return nil};return envelope(.accountLifecycle,["account":id,"action":action == .archiveAccount ? "archive":"deleteUnused","expectedBalanceRevision":rev])
        case .addCategory,.editCategory:
            guard !label.trimmingCharacters(in:.whitespaces).isEmpty else{return nil}
            return envelope(.categoryMetadata,["category":id,"expected":request.row == nil ? NSNull() as Any:revision,"desired":["name":label,"type":kind,"icon":nullable(icon)] as [String:Any]])
        case .archiveCategory,.deleteCategory,.reassignCategory:
            let name=action == .archiveCategory ? "archive":action == .deleteCategory ? "deleteUnused":"reassign"
            guard name != "reassign" || !category.isEmpty else{return nil};return envelope(.category,["category":id,"action":name,"target":name == "reassign" ? category as Any:NSNull()])
        case .budget,.deleteBudget:
            let monthID=request.row?.key.documentID ?? month(date)
            if action == .deleteBudget {return envelope(.budget,["month":monthID,"action":"delete","expected":revision,"amount":NSNull()])}
            guard let value,value>=0 else{return nil};return envelope(.budget,["month":monthID,"action":"upsert","expected":request.row == nil ? NSNull() as Any:revision,"amount":value])
        case .shortcut,.deleteShortcut:
            if action == .deleteShortcut{return envelope(.shortcut,["shortcut":id,"action":"delete","expected":revision,"desired":NSNull()])}
            guard let value,value>0,!label.isEmpty,!category.isEmpty else{return nil}
            let meta:[String:Any]=["label":label,"category":category,"amount":value,"type":kind,"useDefault":d["use_default_account"] as? Bool ?? false,
                "defaultAccount":nullable(string("default_account_id")),"poolTag":nullable(string("default_pool_tag")),"detailedAccount":nullable(string("detailed_default_account_id")),"reconfirm":d["require_detailed_reconfirm"] as? Bool ?? false,"icon":nullable(icon)]
            return envelope(.shortcut,["shortcut":id,"action":"upsert","expected":request.row == nil ? NSNull() as Any:revision,"desired":meta])
        case .recurring,.pauseRecurring:
            guard let plan=planPayload() else{return nil}
            let ver:Any=d["version"] ?? NSNull();return envelope(.recurringPlan,["plan":id,"expectedVersion":ver,"desired":plan])
        case .pauseLegacyRecurring,.resumeRecurringFuture:return nil // exact server preview required
        case .backup:return envelope(.backupPreview,[:]);case .assets:return envelope(.assetProjection,[:])
        }
    }
    private func review() async {
        guard !busy else{return};alert=nil
        busy=true;reviewedAccess=await authority();reviewedEpoch=reviewedAccess?.epoch;busy=false
        if hostedCandidate {
            guard let observedAccess,let reviewedAccess,observedAccess==reviewedAccess,reviewedAccess.hostedBinding != nil else{
                alert="Server authority or shared ledger mode changed. Close and reopen this review; no command was sent.";return
            }
        }
        if action != .backup && action != .assets && reviewedEpoch==nil {alert="Gateway is frozen, stale, or not verified. No write is available.";return}
        if legacyReview {
            guard let epoch=reviewedEpoch,let row=request.row,let version=GatewayAuthority.positive(d["version"]),
                  let check=envelope(.recurringMigrationPreview,["plan":row.key.documentID]) else{alert="Plan needs review.";return}
            busy=true;let result=await preview(check);busy=false
            guard result.outcome == .accepted,let bytes=result.response,
                  let values=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
                  let state=values["state"] as? String,GatewayAuthority.positive(values["authorityEpoch"])==epoch,
                  GatewayAuthority.positive(values["version"])==version,
                  let token=values["reviewToken"] as? String,
                  token.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
                  let today=values["throughDay"] as? String else{alert="Review changed; refresh this plan and inspect its history.";return}
            let pausing=action == .pauseLegacyRecurring
            guard pausing ? state=="legacy" : state=="pausedReview" else{alert="Plan state changed; refresh.";return}
            var desired:Any=NSNull()
            if !pausing {
                guard GatewayAuthority.nonnegative(values["future"])==0,let plan=planPayload() else{alert="Resolve future-history conflicts and complete the new schedule before resuming.";return}
                desired=plan
            }
            guard let command=envelope(.recurringMigration,["plan":row.key.documentID,"expectedVersion":version,"reviewToken":token,"action":pausing ? "pauseReview":"resumeFuture","desired":desired]) else{return}
            let keys=["success","failed","ambiguous","future","legacyLedgerRows"]
            guard keys.allSatisfy({GatewayAuthority.nonnegative(values[$0]) != nil}) else{alert="Incomplete migration review; refresh.";return}
            let counts=keys.map{"\($0): \(GatewayAuthority.nonnegative(values[$0])!)"}.joined(separator:"\n")
            var text=(pausing ? "Pause this legacy plan for review?":"Resume only future scheduled days?")+"\nServer review through "+today+"\n"+counts+"\nNo historic receipt, transaction, or balance will change."
            if values["scheduleRequiresReview"] as? Bool==true {text+="\nOriginal schedule requires review."}
            if !pausing {text+="\nNew schedule: "+asDay(start)+" to "+asDay(end)+", every "+interval+" days. "+amount+" MYR."}
            onReview(command,text,nil);dismiss();return
        }
        if (action == .addTransaction || shortcutRun) && lazy && kind != "transfer" {
            guard let value=amountMinor,value>0,!category.isEmpty else{alert="Select category and valid amount.";return}
            let fields:[String:Any]=["kind":kind,"amount":value,"category":category,"poolTag":nullable(pool),"note":note,"eventMillis":Int64((date.timeIntervalSince1970*1000).rounded(.down))]
            guard let command=envelope(.lazyPreview,fields) else{return};busy=true;let result=await preview(command);busy=false
            guard result.outcome == .accepted,let bytes=result.response,let allocation=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],let order=allocation["deductionOrder"] as? [String],let values=allocation["allocation"] as? [String:NSNumber] else{alert="Allocation needs review; no balance changed.";return}
            var post=fields;post["transaction"]=recordID;post["preview"]=allocation
            if shortcutRun{
                guard let id=request.row?.key.documentID,let rev=d["mutation_revision"] as? String else{alert="Shortcut needs review.";return}
                post["shortcut"]=id;post["shortcutRevision"]=rev
            }
            guard let exact=envelope(shortcutRun ? .shortcutLazyLedger:.lazyPost,post) else{return}
            let lines=order.map { id in (accounts.history.first(where:{$0.docID==id})?.label ?? id)+": "+ringgit(values[id]?.intValue ?? 0) }.joined(separator:"\n")
            let warnings=(allocation["fallbackWarnings"] as? [String] ?? []).joined(separator:"\n")
            onReview(exact,"Post exactly this allocation?\n"+lines+"\n"+warnings,request.draft?.id);dismiss();return
        }
        guard let command=build() else{alert="Complete the required fields. Legacy or invalid data must be reviewed first.";return}
        var lines=[action.rawValue+" on shared cloud ledger?"]
        if !label.isEmpty {lines.append(label)}
        if let amount=amountMinor {lines.append(ringgit(Int(amount)))}
        if let choice=accounts.history.first(where:{$0.docID==account}){lines.append("Account: "+choice.label)}
        if let choice=accounts.history.first(where:{$0.docID==target}){lines.append("To: "+choice.label)}
        if let selected=categoryRows.first(where:{$0.key.documentID==category}),let name=selected.fields["name"] as? String{lines.append("Category: "+name)}
        if !note.isEmpty{lines.append(note)}
        onReview(command,lines.joined(separator:"\n"),request.draft?.id);dismiss()
    }
}
private extension DateFormatter{
    static var cloudMonth:DateFormatter{let f=DateFormatter();f.dateFormat="yyyy-MM";f.calendar=Calendar(identifier:.gregorian);f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur");return f}
}
#endif
