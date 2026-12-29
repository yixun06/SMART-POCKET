#if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
import SwiftUI
import FirebaseFirestore
import CoreFoundation

// Converts exact server-observed Flutter documents to the reviewed gateway
// contract. Never manufactures revisions or edits a legacy adjustment trace.
enum LiveGatewayRows {
    static func minor(_ value: Any?) -> Int64? {
        guard let n=value as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),n.doubleValue.isFinite,
              let d=Decimal(string:n.stringValue,locale:Locale(identifier:"en_US_POSIX")) else {return nil}
        let scaled=d*100;var original=scaled,result=Decimal();NSDecimalRound(&result,&original,0,.plain)
        guard scaled==result,result>=(-100_000_000_000),result<=100_000_000_000 else {return nil}
        return NSDecimalNumber(decimal:result).int64Value
    }
    static func millis(_ value: Any?) -> Int64? {
        guard let t=value as? Timestamp,t.nanoseconds%1_000_000==0,t.seconds>0 || t.nanoseconds>0 else{return nil}
        return t.seconds*1000+Int64(t.nanoseconds/1_000_000)
    }
    static func posting(_ row: FlutterReadRow) -> SharedLedgerRecord? {
        let d=row.fields
        guard row.issues.isEmpty,d["_id"] as? String==row.key.documentID,d["user_id"] as? String==row.key.uid,
              let rev=d["command_revision"] as? String,SharedLedgerCommand.validID(rev),
              let kind=d["type"] as? String,["expense","income","transfer"].contains(kind),
              let amount=minor(d["amount"]),let account=d["account_id"] as? String,
              let cat=d["category_id"] as? String,let when=millis(d["datetime"]),let note=d["note"] as? String else{return nil}
        func split(_ x:Any?) -> [String:Int64]? {
            guard let x,!(x is NSNull) else{return [:]}
            guard let map=x as? [String:Any] else{return nil};var out=[String:Int64]()
            for (key,val) in map{guard let v=minor(val) else{return nil};out[key]=v};return out
        }
        guard let a=split(d["splits"]),let b=split(d["split_details"]),a==b else{return nil}
        let p=SharedLedgerPosting(kind:kind,amount:amount,account:account,target:d["to_account_id"] as? String,
                                  category:cat,eventMillis:when,note:note,allocations:a)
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
    case budget="Set budget", deleteBudget="Delete budget", shortcut="Save shortcut", deleteShortcut="Delete shortcut"
    case recurring="Save recurring plan", pauseRecurring="Pause recurring plan", backup="Preview backup integrity", assets="Verify asset total"
    var id:String{rawValue}
    var needsConfirmation:Bool{true}
    static func additions(_ collection:FlutterReadCollection)->[Self]{ switch collection {
    case .transactions: [.addTransaction];case .accounts:[.opening];case .categories:[.addCategory];case .budgets:[.budget];case .shortcuts:[.shortcut];case .recurringPlans:[.recurring];case .assetProfiles:[.assets]
    }}
    static func actions(_ row:FlutterReadRow)->[Self] {
        guard row.issues.isEmpty else{return []};let d=row.fields
        switch row.key.collection {
        case .transactions: return LiveGatewayRows.posting(row) == nil ? []:[.editTransaction,.deleteTransaction]
        case .accounts:
            guard d["balance_revision"] is String, d["archived"] as? Bool  != true else{return []}
            let inv=d["type"] as? String=="investment" || d["kind"] as? String=="investment"
            return (inv ? [Self.valuation]:[Self.adjustment]) + (LiveGatewayRows.minor(d["balance"])==0 ? [.archiveAccount,.deleteAccount]:[])
        case .categories: return (d["mutation_revision"] is String && d["archived"] as? Bool  != true ? [Self.editCategory]:[]) + [.archiveCategory,.reassignCategory,.deleteCategory]
        case .budgets: return d["mutation_revision"] is String ? [.budget,.deleteBudget]:[]
        case .shortcuts: return d["mutation_revision"] is String ? [.shortcut,.deleteShortcut]:[]
        case .recurringPlans: return d["gateway_recurrence_reviewed"] as? Bool == true && d["version"] is NSNumber ? [.recurring,.pauseRecurring]:[]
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
    let preview:(GatewayEnvelope) async -> GatewayResult
    let onReview:(GatewayEnvelope,String,UUID?)->Void
    @State private var operation:String;@State private var recordID:String
    @State private var kind="expense";@State private var label="";@State private var amount="";@State private var note=""
    @State private var account="";@State private var target="";@State private var category="";@State private var provider="";@State private var accountType="bank";@State private var tag="daily_use";@State private var liquid=true
    @State private var icon="";@State private var date=Date();@State private var start=Date();@State private var end=Date().addingTimeInterval(86400*365);@State private var interval="30";@State private var active=true
    @State private var lazy=false;@State private var pool="";@State private var busy=false;@State private var alert:String?
    @State private var confirmCancel=false
    @FocusState private var keyboardFocus:Bool
    private var d:[String:Any]{request.row?.fields ?? [:]}
    private var old:SharedLedgerRecord?{request.row.flatMap(LiveGatewayRows.posting)}
    private var accounts:SharedAccountChoiceProjection{LiveGatewayRows.accounts(projection.slices[.accounts]?.rows ?? [])}
    private var categoryRows:[FlutterReadRow]{projection.slices[.categories]?.rows.filter {$0.issues.isEmpty && $0.fields["archived"] as? Bool  != true && $0.fields["type"] as? String == kind} ?? []}
    private var isTxn:Bool{[.addTransaction,.editTransaction,.deleteTransaction].contains(request.action)}
    private var isPlan:Bool{[.recurring,.pauseRecurring].contains(request.action)}
    private var amountMinor:Int64?{Stage1Ledger.parseMinor(amount)}
    private var oldSplit:Bool{!(old?.posting.allocations.isEmpty ?? true)}
    private var action:LiveGatewayAction{request.action}
    init(request:GatewayComposerRequest,projection:FlutterReadProjection,owner:String,preview:@escaping(GatewayEnvelope) async->GatewayResult,onReview:@escaping(GatewayEnvelope,String,UUID?)->Void){
        self.request=request;self.projection=projection;self.owner=owner;self.preview=preview;self.onReview=onReview
        _operation=State(initialValue:request.draft?.id.uuidString ?? UUID().uuidString)
        _recordID=State(initialValue:request.row?.key.documentID ?? UUID().uuidString)
    }
    private func string(_ key:String)->String{d[key] as? String ?? ""}
    private func nullable(_ s:String)->Any{s.isEmpty ? NSNull() as Any:s}
    private func timestamp(_ key:String)->Date?{(d[key] as? Timestamp)?.dateValue()}
    private func asDay(_ date:Date)->String{let f=DateFormatter();f.calendar=Calendar(identifier:.gregorian);f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur");f.dateFormat="yyyy-MM-dd";return f.string(from:date)}
    private func month(_ date:Date)->String{String(asDay(date).prefix(7))}
    private func moneyText(_ value:Int64)->String{NSDecimalNumber(decimal:Decimal(value)/100).stringValue}
    var body:some View{
        NavigationStack{Form{
            Section{Label("Synthetic cloud ledger",systemImage:"icloud");Text("Review this exact command before posting. Your imported iPhone ledger is separate. No offline automatic posting.").font(.caption)}
            typeAndMetadataFields
            amountAndRoutingFields
            noteAndScheduleFields
            reviewNotes
        }.scrollDismissesKeyboard(.interactively).disabled(busy).navigationTitle(action.rawValue).toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){confirmCancel=true}.disabled(busy)};ToolbarItem(placement:.confirmationAction){Button(lazy ? "Preview":"Review"){Task{await review()}}.disabled(busy).accessibilityIdentifier("cloud.review")};ToolbarItemGroup(placement:.keyboard){Spacer();Button("Done"){keyboardFocus=false}.accessibilityIdentifier("cloud.keyboard.done")}}
        .onAppear{load()}.alert("Discard changes?",isPresented:$confirmCancel){Button("Discard",role:.destructive){dismiss()};Button("Keep Editing",role:.cancel){}} message:{Text("No cloud change will be made.")}}
    }
    @ViewBuilder private var typeAndMetadataFields:some View {
            if [LiveGatewayAction.addTransaction,.editTransaction,.recurring,.shortcut].contains(action) {
                Picker("Type",selection:$kind){Text("Expense").tag("expense");Text("Income").tag("income");if action != .shortcut{Text("Transfer").tag("transfer")}}
                    .disabled(action == .editTransaction && oldSplit).accessibilityIdentifier("cloud.kind")
            }
            if [.addCategory,.editCategory,.reassignCategory].contains(action){
                if action != .reassignCategory{TextField("Category name",text:$label);Picker("Type",selection:$kind){Text("Expense").tag("expense");Text("Income").tag("income")}.disabled(action == .editCategory);TextField("Icon key (optional)",text:$icon)}
                else{Picker("Reassign to",selection:$category){Text("Choose").tag("");ForEach(categoryRows.filter{$0.key.documentID != request.row?.key.documentID},id:\.key){row in Text(row.fields["name"] as? String ?? row.key.documentID).tag(row.key.documentID)}}}
            }
            if action == .opening {TextField("Account name",text:$label);TextField("Provider",text:$provider);Picker("Account type",selection:$accountType){ForEach(["cash","bank","ewallet","investment"],id:\.self){Text($0).tag($0)}};Picker("Pool tag",selection:$tag){ForEach(["daily_use","savings","investment"],id:\.self){Text($0).tag($0)}};Toggle("Liquid",isOn:$liquid).disabled(accountType == "investment")}
    }
    @ViewBuilder private var amountAndRoutingFields:some View {
            if [.addTransaction,.editTransaction,.opening,.adjustment,.valuation,.budget,.shortcut,.recurring].contains(action){TextField(action == .adjustment || action == .valuation ? "New total balance (MYR)":"Amount (MYR)",text:$amount).keyboardType(.decimalPad).focused($keyboardFocus).accessibilityIdentifier("cloud.amount").disabled(action == .editTransaction && oldSplit)}
            if [.shortcut,.recurring].contains(action){TextField("Name",text:$label)}
            if action == .addTransaction && kind != "transfer" {Toggle("Lazy allocation",isOn:$lazy);if lazy{Picker("Pool",selection:$pool){Text("Default").tag("");Text("Daily use").tag("daily_use");Text("Savings").tag("savings")}}}
            if [.addTransaction,.editTransaction,.recurring].contains(action) && !lazy {
                Picker("Account",selection:$account){Text("Choose").tag("");ForEach(accounts.ordinarySources,id:\.docID){a in Text(a.label).tag(a.docID)}}.accessibilityIdentifier("cloud.account").disabled(action == .editTransaction && oldSplit)
                if kind == "transfer" {Picker("To account",selection:$target){Text("Choose").tag("");ForEach(accounts.active.filter{$0.docID != account},id:\.docID){a in Text(a.label).tag(a.docID)}}}
            }
            if [.addTransaction,.editTransaction,.shortcut,.recurring].contains(action) && kind != "transfer" {Picker("Category",selection:$category){Text("Choose").tag("");ForEach(categoryRows,id:\.key){row in Text(row.fields["name"] as? String ?? row.key.documentID).tag(row.key.documentID)}}.accessibilityIdentifier("cloud.category")}
    }
    @ViewBuilder private var noteAndScheduleFields:some View {
            if [.addTransaction,.editTransaction,.opening,.adjustment,.valuation,.recurring].contains(action){TextField("Note",text:$note).focused($keyboardFocus).accessibilityIdentifier("cloud.note")}
            if [.addTransaction,.editTransaction].contains(action){DatePicker("Date",selection:$date);if oldSplit{Text("Existing split is preserved; amount/account cannot be changed here.").font(.caption)}}
            if action == .budget{DatePicker("Budget month",selection:$date,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!).disabled(request.row != nil)}
            if action == .recurring{DatePicker("Start",selection:$start,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!);DatePicker("End",selection:$end,displayedComponents:.date).environment(\.timeZone,TimeZone(identifier:"Asia/Kuala_Lumpur")!);TextField("Interval (days)",text:$interval).keyboardType(.numberPad);Toggle("Active",isOn:$active);Text("Malaysia business day. Native does not auto-run occurrences.").font(.caption)}
    }
    @ViewBuilder private var reviewNotes:some View {
            if [.deleteTransaction,.archiveAccount,.deleteAccount,.archiveCategory,.deleteCategory,.deleteBudget,.deleteShortcut,.pauseRecurring].contains(action){Text("Server will verify current revision, references and business rules. This command cannot silently rewrite history.").font(.footnote)}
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
        if isPlan{start=timestamp("startDate") ?? start;end=timestamp("endDate") ?? end;interval=(d["intervalDays"] as? NSNumber)?.stringValue ?? "30";active=d["active"] as? Bool ?? false}
    }
    private func envelope(_ route:GatewayRoute,_ extra:[String:Any])->GatewayEnvelope?{
        var fields=extra;fields["owner"]=owner;fields["operation"]=operation;return try? .init(route:route,owner:owner,operation:operation,fields:fields)
    }
    private func build() -> GatewayEnvelope?{
        let id=recordID;let revision=nullable(string("mutation_revision"));let value=amountMinor
        switch action{
        case .addTransaction,.editTransaction,.deleteTransaction:
            if action == .deleteTransaction{guard let old else{return nil};return try? .ledger(.init(owner:owner,operation:operation,transaction:id,expected:old,desired:nil))}
            guard let value,value>0,account != "",(kind == "transfer" ? target != "":category != "") else{return nil}
            let p=SharedLedgerPosting(kind:kind,amount:value,account:account,target:kind == "transfer" ? target:nil,category:kind == "transfer" ? "transfer":category,eventMillis:Int64((date.timeIntervalSince1970*1000).rounded(.down)),note:note,allocations:old?.posting.allocations ?? [:])
            return try? .ledger(.init(owner:owner,operation:operation,transaction:id,expected:old,desired:p))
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
            guard let v=value,v>0,!account.isEmpty,!label.isEmpty,let days=Int(interval),days>0 else{return nil}
            let plan:[String:Any]=["type":kind,"label":label,"amount":v,"account":account,"target":kind == "transfer" ? nullable(target):NSNull(),"category":kind == "transfer" ? NSNull():nullable(category),"note":note,"intervalDays":days,"startDay":asDay(start),"endDay":asDay(end),"active":action == .pauseRecurring ? false:active]
            let ver:Any=d["version"] ?? NSNull();return envelope(.recurringPlan,["plan":id,"expectedVersion":ver,"desired":plan])
        case .backup:return envelope(.backupPreview,[:]);case .assets:return envelope(.assetProjection,[:])
        }
    }
    private func review() async {
        guard !busy else{return};alert=nil
        if action == .addTransaction && lazy && kind != "transfer" {
            guard let value=amountMinor,value>0,!category.isEmpty else{alert="Select category and valid amount.";return}
            let fields:[String:Any]=["kind":kind,"amount":value,"category":category,"poolTag":nullable(pool),"note":note,"eventMillis":Int64((date.timeIntervalSince1970*1000).rounded(.down))]
            guard let command=envelope(.lazyPreview,fields) else{return};busy=true;let result=await preview(command);busy=false
            guard result.outcome == .accepted,let bytes=result.response,let allocation=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],let order=allocation["deductionOrder"] as? [String],let values=allocation["allocation"] as? [String:NSNumber] else{alert="Allocation needs review; no balance changed.";return}
            var post=fields;post["transaction"]=recordID;post["preview"]=allocation
            guard let exact=envelope(.lazyPost,post) else{return}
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
