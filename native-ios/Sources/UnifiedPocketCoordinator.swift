import Foundation
import SwiftUI

struct UnifiedPocketReview: Identifiable {
    let id=UUID()
    let detail:String
    let confirm:() async -> String?
}
@MainActor final class UnifiedPocketCoordinator:ObservableObject {
    @Published private(set) var selected=false
    @Published private(set) var presentation:UnifiedPocketPresentation?
    @Published private(set) var status="Shared ledger unavailable"
    @Published private(set) var lazy:Bool?=nil
    @Published private(set) var pendingCount=0
    @Published private(set) var offlineDraftCount=0
    @Published private(set) var offlineDrafts:[LiveLedgerDraft]=[]
    func blockUnrouted(){status="This shared action is pending authoritative gateway integration; no local change."}
    func markSelected(){selected=true;presentation=nil;status="Waiting for the verified shared ledger"}
    func markConfigurationBlocked(){markSelected();status="Approved Worker release unavailable. Shared ledger locked; old archive is not writable."}
    func reset(){
        #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
        source?.endFlutterReadTrial();source=nil;gateway=nil;drafts=nil;projection.clear()
        #endif
        selected=false;presentation=nil;lazy=nil;pendingCount=0;offlineDraftCount=0;offlineDrafts=[];status="Shared ledger locked"}
    #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
    private var source:FirebaseFlutterBackupSource?
    private var projection=FlutterReadProjection()
    private var gateway:LiveGatewayCommandService?
    private var drafts:LiveLedgerDraftStore?
    func start(source:FirebaseFlutterBackupSource,uid:String,directory:URL)async {
        markSelected();self.source=source
        do {
            try source.beginSharedLedgerRead{[weak self,weak source] p in
                guard let self else{return};self.projection=p
                self.presentation=p.owner==uid ? .project(p,owner:uid):nil
                #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
                self.lazy=source?.doCurrentMode.map{$0 == .lazy}
                self.status=source?.doCurrentMode==nil ? "DO snapshot unavailable; refresh before posting.":"Shared DO snapshot verified; confirm all commands online"
                #else
                self.status=p.owner==uid ? "Shared server page; confirm all commands online":"Shared ledger locked"
                #endif
            }
            gateway=try source.hostedCommandService(journal:.init(url:directory.appendingPathComponent("SmartPocketHostedCloudCommands",isDirectory:true).appendingPathComponent("journal.json"),owner:uid))
            drafts=LiveLedgerDraftStore(fileURL:directory.appendingPathComponent("SmartPocketUnifiedDrafts",isDirectory:true).appendingPathComponent("drafts.json"),ownerUID:uid)
            if let access=await source.readHostedGatewayAccess(),let mode=access.hostedBinding?.mode{lazy=mode == .lazy}else{lazy=nil;status="Gateway unavailable; local ledger is not used"}
            refreshPending()
        } catch {status="Shared authorization unavailable; local ledger is not used";lazy=nil}
    }
    func page(next:Bool){source?.navigateHistory(next:next)}
    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    func refreshDO(){source?.scheduleDORefresh()}
    func setDOForeground(_ active:Bool){source?.setDOForeground(active);if active{source?.scheduleDORefresh()}}
    #endif
    private func refreshPending(){
        guard let source else{return}
        do {
            pendingCount=try gateway?.journal.list(actor:source.currentUID).filter{$0.state == .unknown || $0.state == .prepared}.count ?? 0
            offlineDrafts=try drafts?.load(verifiedUID:source.currentUID) ?? [];offlineDraftCount=offlineDrafts.count
        }catch{pendingCount=1;status="Protected command journal needs review"}
    }
    func saveDraft(_ entry:PocketEntry)->String?{
        guard selected,let source,let uid=source.currentUID,let drafts,
              [.expense,.income].contains(entry.kind),entry.minorUnits>0,entry.title.utf8.count<=512 else{return "A new expense or income draft needs review."}
        do{try drafts.append(.init(id:entry.id,createdAt:entry.date,kind:entry.kind.rawValue.lowercased(),minor:Int64(entry.minorUnits),note:entry.title),verifiedUID:uid);refreshPending();status="Draft saved locally; not a cloud transaction";return nil}
        catch{return "Protected draft could not be saved."}
    }
    private func prepareMetadata(collection:FlutterReadCollection,document:String,editing:Bool,route:GatewayRoute,detail:String,fields:(Any,[String:Any]?)->[String:Any]?)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,source.currentUID==p.owner,pendingCount==0,
              let slice=projection.slices[collection],slice.availability == .serverObserved,slice.pageOrdinal==nil else{
            return .failure(.init("A complete verified shared metadata snapshot is required."))
        }
        let row=slice.rows.first(where:{$0.key.documentID==document})
        guard editing == (row != nil),row?.issues.isEmpty != false else{return .failure(.init("Record changed. Close and reopen review."))}
        let expected:Any
        if let row {
            guard let revision=row.fields["mutation_revision"] as? String,!revision.isEmpty else{return .failure(.init("Record revision needs migration review."))}
            expected=revision
        }else{expected=NSNull()}
        guard let extra=fields(expected,row?.fields),let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding else{
            return .failure(.init("Shared gateway or exact metadata review unavailable."))
        }
        do{
            let op=UUID().uuidString.lowercased();var body=extra
            body["owner"]=p.owner;body["operation"]=op;body["authorityEpoch"]=access.epoch
            let command=try GatewayEnvelope(route:route,owner:p.owner,operation:op,fields:body,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            return .success(.init(detail:detail,confirm:{[weak self] in
                guard let self,self.selected,self.source?.currentUID==p.owner else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay {self.status="Server confirmed; waiting for shared snapshot";return nil}
                return result.outcome == .unknown ? "Outcome unknown. Original operation retained; do not repeat.":"Server rejected or did not confirm this review."
            }))
        }catch{return .failure(.init("Command failed validation."))}
    }
    func prepareAccountOpening(_ account:PocketSecondaryAccount,note:String)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,pendingCount==0,source.currentUID==p.owner,
              let balance=account.enteredMinor,balance>=0,!account.isPrimary,account.providerLogoPNG==nil,
              !note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !account.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let slice=projection.slices[.accounts],slice.availability == .serverObserved,
              let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding,binding.mode == .detailed else{
            return .failure(.init("Detailed-mode opening requires an explicit note, verified account list and no primary or custom-logo change."))
        }
        let id=account.id.uuidString.lowercased(),kind=account.type.lowercased()
        let tags=["Daily Use":"daily_use","Savings":"savings","Investment":"investment"]
        guard ["cash","bank","ewallet","investment"].contains(kind),let tag=tags[account.bucket],
              kind != "investment" || (tag=="investment" && !account.liquid),
              !slice.rows.contains(where:{$0.key.documentID==id}) else{return .failure(.init("Choose valid account type and allocation; investment must be non-liquid."))}
        do{
            let owner=p.owner,op=UUID().uuidString.lowercased()
            let metadata:[String:Any]=["name":account.name,"provider":account.provider,"type":kind,"isLiquid":account.liquid,"accountNumber":"","tag":tag]
            let command=try GatewayEnvelope(route:.balance,owner:owner,operation:op,fields:["owner":owner,"operation":op,"authorityEpoch":access.epoch,"account":id,"action":"opening","expected":NSNull(),"target":balance,"metadata":metadata,"note":note],hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            return .success(.init(detail:"Open new "+account.type+" account: "+account.name+"\nOpening balance "+ringgit(Int(balance))+"\nServer records an explicit opening trace, including zero; not income.\n"+note,confirm:{[weak self] in
                guard let self,self.selected,self.source?.currentUID==owner else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown. Original opening retained; do not retry as a new account.":"Server did not confirm account opening."
            }))
        }catch{return .failure(.init("Opening needs review."))}
    }
    func prepareAccountMetadata(_ account:PocketSecondaryAccount,original:PocketSecondaryAccount)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,pendingCount==0,source.currentUID==p.owner,
              account.id==original.id,account.type==original.type,account.bucket==original.bucket,account.liquid==original.liquid,
              account.isPrimary==original.isPrimary,account.providerLogoPNG==original.providerLogoPNG,
              let raw=p.rawAccounts[account.id],!raw.hasPrefix("virtual_"),!raw.hasPrefix("lazy_"),
              let slice=projection.slices[.accounts],slice.availability == .serverObserved,
              let row=slice.rows.first(where:{$0.key.documentID==raw}),row.issues.isEmpty,
              let revision=row.fields["balance_revision"] as? String,!revision.isEmpty,
              row.fields["archived"] as? Bool != true,row.fields["is_virtual"] as? Bool != true,
              row.fields["name"] as? String == original.name,(row.fields["provider"] as? String ?? "")==original.provider,
              let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding,binding.mode == .detailed else{
            return .failure(.init("Only Detailed-mode name and provider changes on an unchanged, verified real account are supported."))
        }
        let metadata:Any
        if let stored=row.fields["metadata_revision"] {guard let revision=stored as? String,!revision.isEmpty else{return .failure(.init("Account metadata revision malformed."))};metadata=revision}else{metadata=NSNull()}
        var desired:[String:String]=[:]
        if account.name != original.name {desired["name"]=account.name}
        if account.provider != original.provider {desired["provider"]=account.provider}
        guard !desired.isEmpty,!account.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return .failure(.init("No reviewed metadata change."))}
        do {
            let op=UUID().uuidString.lowercased()
            let command=try GatewayEnvelope(route:.accountMetadata,owner:p.owner,operation:op,fields:["owner":p.owner,"operation":op,"authorityEpoch":access.epoch,"account":raw,"expectedBalanceRevision":revision,"expectedMetadataRevision":metadata,"desired":desired],hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            return .success(.init(detail:"Account metadata only: "+original.name+" → "+account.name+"\nProvider: "+original.provider+" → "+account.provider+"\nBalance and allocation are unchanged.",confirm:{[weak self] in
                guard let self,self.selected,self.source?.currentUID==p.owner else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown; original operation retained.":"Server did not confirm account metadata."
            }))
        }catch{return .failure(.init("Metadata requires review."))}
    }
    func prepareShortcut(_ shortcut:Stage1Shortcut,editing:Bool,delete:Bool=false,original:Stage1Shortcut?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard let p=presentation,!editing || p.shortcuts.first(where:{$0.id==shortcut.id})==(delete ? shortcut:original),let doc=editing ? p.rawShortcuts[shortcut.id]:shortcut.id.uuidString.lowercased(),let lazy else{return .failure(.init("Shortcut or ledger mode unavailable."))}
        if delete{return await prepareMetadata(collection:.shortcuts,document:doc,editing:true,route:.shortcut,detail:"Delete shortcut "+shortcut.label+"? Recorded transactions stay unchanged."){expected,_ in ["shortcut":doc,"action":"delete","expected":expected,"desired":NSNull()]}}
        guard let cat=p.rawCategories[shortcut.categoryID],shortcut.minor>0,!shortcut.label.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              [.expense,.income].contains(shortcut.kind) else{return .failure(.init("Choose a current category."))}
        let account=shortcut.detailedDefaultID.flatMap{p.rawAccounts[$0]}
        if shortcut.useDefaultAccount && !lazy && account==nil{return .failure(.init("Choose a real Detailed account."))}
        return await prepareMetadata(collection:.shortcuts,document:doc,editing:editing,route:.shortcut,detail:"Save shortcut "+shortcut.label+" "+ringgit(Int(shortcut.minor))+". No transaction is posted."){expected,old in
            let nilValue:Any=NSNull()
            let pool:String?=shortcut.useDefaultAccount ? shortcut.lazyPoolTag ?? (shortcut.kind == .income ? "savings":"daily_use"):nil
            let defaultAccount:Any
            if !shortcut.useDefaultAccount{defaultAccount=nilValue}
            else if lazy{defaultAccount=old?["default_account_id"] ?? nilValue}
            else{defaultAccount=account.map{$0 as Any} ?? nilValue}
            let desired:[String:Any]=["label":shortcut.label,"category":cat,"amount":shortcut.minor,"type":shortcut.kind.rawValue.lowercased(),"useDefault":shortcut.useDefaultAccount,"defaultAccount":defaultAccount,"poolTag":pool.map{$0 as Any} ?? nilValue,"detailedAccount":shortcut.useDefaultAccount ? (account.map{$0 as Any} ?? nilValue):nilValue,"reconfirm":shortcut.useDefaultAccount && lazy && shortcut.requiresDetailedReconfirmation,"icon":old?["icon"] ?? nilValue]
            return ["shortcut":doc,"action":"upsert","expected":expected,"desired":desired]
        }
    }
    func prepareShortcutExecution(_ shortcut:Stage1Shortcut,entryID:UUID,accountID:UUID?)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,pendingCount==0,source.currentUID==p.owner,
              p.shortcuts.first(where:{$0.id==shortcut.id})==shortcut,
              let shortcutID=p.rawShortcuts[shortcut.id],let cat=p.rawCategories[shortcut.categoryID],
              let slice=projection.slices[.shortcuts],slice.availability == .serverObserved,
              let row=slice.rows.first(where:{$0.key.documentID==shortcutID}),row.issues.isEmpty,
              let revision=row.fields["mutation_revision"] as? String,!revision.isEmpty,
              let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding else{return .failure(.init("Shortcut changed or needs revision review."))}
        let owner=p.owner,op=UUID().uuidString.lowercased(),id=entryID.uuidString.lowercased(),kind=shortcut.kind.rawValue.lowercased(),date=Int64((Date().timeIntervalSince1970*1000).rounded(.down))
        do {
            var command:GatewayEnvelope
            var detail=shortcut.label+" "+ringgit(Int(shortcut.minor))+"\nMonthly budget total not yet verified."
            if binding.mode == .lazy {
                let pool=shortcut.useDefaultAccount ? shortcut.lazyPoolTag:nil
                let fields:[String:Any]=["owner":owner,"operation":op,"kind":kind,"amount":shortcut.minor,"category":cat,"poolTag":pool.map{$0 as Any} ?? NSNull(),"note":shortcut.label,"eventMillis":date]
                let preview=try GatewayEnvelope(route:.lazyPreview,owner:owner,operation:op,fields:fields,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
                let result=await gateway.execute(preview,confirmed:true)
                guard result.outcome == .accepted,let bytes=result.response,let allocation=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],let order=allocation["deductionOrder"] as? [String],let values=allocation["allocation"] as? [String:NSNumber] else{return .failure(.init("Verified allocation unavailable."))}
                for raw in order{guard let value=values[raw],let display=p.rawAccounts.first(where:{$0.value==raw})?.key,let name=p.accounts.first(where:{$0.id==display})?.name else{return .failure(.init("Unverified allocation account."))};detail+="\n"+name+" "+ringgit(value.intValue)}
                detail+="\n"+((allocation["fallbackWarnings"] as? [String] ?? []).joined(separator:"\n"))
                var post=fields;post["authorityEpoch"]=access.epoch;post["transaction"]=id;post["preview"]=allocation;post["shortcut"]=shortcutID;post["shortcutRevision"]=revision
                command=try .init(route:.shortcutLazyLedger,owner:owner,operation:op,fields:post,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            }else{
                guard let selected=shortcut.useDefaultAccount ? shortcut.detailedDefaultID:accountID,
                      !shortcut.useDefaultAccount || !shortcut.requiresDetailedReconfirmation,
                      let account=p.rawAccounts[selected] else{return .failure(.init("Confirm the Detailed account in Manage Shortcuts first."))}
                let posting=SharedLedgerPosting(kind:kind,amount:shortcut.minor,account:account,target:nil,category:cat,eventMillis:date,note:shortcut.label,allocations:[:])
                command=try .ledger(.init(owner:owner,operation:op,transaction:id,expected:nil,desired:posting),authorityEpoch:access.epoch,shortcut:(shortcutID,revision),hostedBinding:binding)
                detail+="\nAccount: "+(p.accounts.first(where:{$0.id==selected})?.name ?? account)
            }
            return .success(.init(detail:detail,confirm:{[weak self] in
                guard let self,self.selected,self.source?.currentUID==owner else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown; original operation retained. Do not repeat.":"Server did not confirm this shortcut."
            }))
        }catch{return .failure(.init("Shortcut needs review."))}
    }
    func prepareRecurring(_ plan:Stage1RecurringPlan,editing:Bool,activeOverride:Bool?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,pendingCount==0,source.currentUID==p.owner,
              let slice=projection.slices[.recurringPlans],slice.availability == .serverObserved,slice.pageOrdinal==nil,
              let id=editing ? p.rawRecurring[plan.id]:plan.id.uuidString.lowercased(),
              let account=p.rawAccounts[plan.accountID],let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding else{return .failure(.init("Verified plan or account unavailable."))}
        let row=slice.rows.first(where:{$0.key.documentID==id})
        guard editing == (row != nil),row?.issues.isEmpty != false,
              !editing || GatewayAuthority.positive(row?.fields["version"])==Int64(plan.version) else{return .failure(.init("Plan changed. Reopen review."))}
        let active=activeOverride ?? plan.active
        let type=plan.kind.rawValue.lowercased(),target=plan.targetID.flatMap{p.rawAccounts[$0]},cat=plan.categoryID.flatMap{p.rawCategories[$0]}
        guard plan.minor>0,plan.intervalDays>0,plan.startDay<=plan.endDay,
              type == "transfer" ? target != nil:cat != nil else{return .failure(.init("Complete the reviewed schedule."))}
        let desired:[String:Any]=["type":type,"label":plan.label,"amount":plan.minor,"account":account,"target":type=="transfer" ? (target.map{$0 as Any} ?? NSNull()):NSNull(),"category":type=="transfer" ? NSNull():(cat.map{$0 as Any} ?? NSNull()),"note":plan.note ?? "","intervalDays":plan.intervalDays,"startDay":plan.startDay,"endDay":plan.endDay,"active":active]
        do{
            let owner=p.owner,op=UUID().uuidString.lowercased()
            var body:[String:Any]=["owner":owner,"operation":op,"authorityEpoch":access.epoch,"plan":id]
            var route=GatewayRoute.recurringPlan
            var detail="Recurring "+plan.label+" "+ringgit(Int(plan.minor))+"\n"+plan.startDay+" to "+plan.endDay+"; every "+String(plan.intervalDays)+" days."
            let isReviewed=row?.fields["gateway_recurrence_reviewed"] as? Bool == true
            let paused=row?.fields["recurring_pause_review"] as? Bool == true || (row?.fields["recurring_migration"] as? [String:Any])?["state"] as? String == "pausedReview"
            if editing && (!isReviewed || paused) {
                guard activeOverride != nil || (paused && active) else{return .failure(.init("Legacy plan must first pause for history review."))}
                let preview=try GatewayEnvelope(route:.recurringMigrationPreview,owner:owner,operation:op,fields:body,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
                let result=await gateway.execute(preview,confirmed:true)
                guard result.outcome == .accepted,let bytes=result.response,let r=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
                      GatewayAuthority.positive(r["authorityEpoch"])==access.epoch,GatewayAuthority.positive(r["version"])==Int64(plan.version),
                      let state=r["state"] as? String,let token=r["reviewToken"] as? String,token.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,
                      let through=r["throughDay"] as? String else{return .failure(.init("Server history review unavailable."))}
                let keys=["success","failed","ambiguous","future","legacyLedgerRows"]
                guard keys.allSatisfy({GatewayAuthority.nonnegative(r[$0]) != nil}),
                      active ? (state=="pausedReview" && GatewayAuthority.nonnegative(r["future"])==0 && plan.endDay>through):state=="legacy" else{return .failure(.init("Pause or resolve review conflicts; resume requires a future schedule."))}
                route = .recurringMigration;body["expectedVersion"]=plan.version;body["reviewToken"]=token
                body["action"]=active ? "resumeFuture":"pauseReview";body["desired"]=active ? desired as Any:NSNull()
                detail+=(active ? "\nResume future days only.":"\nPause for historical review.")+"\nServer through "+through+"\n"+keys.map{$0+": "+String(GatewayAuthority.nonnegative(r[$0])!)}.joined(separator:"\n")
            }else{
                body["expectedVersion"]=editing ? plan.version as Any:NSNull();body["desired"]=desired
                detail+=active ? "\nOnly verified schedule changes; no execution occurs now.":"\nPause plan; no historical transaction changes."
            }
            let command=try GatewayEnvelope(route:route,owner:owner,operation:op,fields:body,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            return .success(.init(detail:detail,confirm:{[weak self] in
                guard let self,self.selected,self.source?.currentUID==owner else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown; original operation retained.":"Server did not confirm schedule change."
            }))
        }catch{return .failure(.init("Schedule needs review."))}
    }
    func prepareCategory(_ category:Stage1Category,editing:Bool,original:Stage1Category?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard let p=presentation,!editing || (original != nil && p.categories.first(where:{$0.id==category.id})==original),category.customIconPNG==nil,!category.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              [.expense,.income].contains(category.kind) else{return .failure(.init("Use a supported default icon and category name; custom image sync is not yet available."))}
        guard let doc=editing ? p.rawCategories[category.id]:category.id.uuidString.lowercased() else{return .failure(.init("Category changed."))}
        let kind=category.kind.rawValue.lowercased()
        return await prepareMetadata(collection:.categories,document:doc,editing:editing,route:.categoryMetadata,detail:(editing ? "Edit":"Create")+" category: "+category.name+" ("+kind+")"){expected,old in
            if editing && (old?["type"] as? String != kind || old?["archived"] as? Bool==true){return nil}
            return ["category":doc,"expected":expected,"desired":["name":category.name,"type":kind,"icon":category.icon]]
        }
    }
    func prepareBudget(month:Date,minor:Int64,original:Int64?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard minor>=0,let original,presentation?.budgetMinor==original else{return .failure(.init("Budget changed or was not verified; reopen review."))}
        let f=DateFormatter();f.dateFormat="yyyy-MM";f.locale=Locale(identifier:"en_US_POSIX");f.calendar=Calendar(identifier:.gregorian);f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur")
        let id=f.string(from:month);guard id==f.string(from:Date()) else{return .failure(.init("Budget month changed; reopen the editor."))}
        let editing=projection.slices[.budgets]?.rows.contains(where:{$0.key.documentID==id}) == true
        if minor==0 && !editing{return .failure(.init("No monthly budget is set."))}
        return await prepareMetadata(collection:.budgets,document:id,editing:editing,route:.budget,detail:minor==0 ? "Remove monthly budget "+id:"Monthly budget "+id+": "+ringgit(Int(minor))){expected,_ in ["month":id,"action":minor==0 ? "delete":"upsert","expected":expected,"amount":minor==0 ? NSNull() as Any:minor]}
    }
    func prepareBalance(id:UUID,target:Int64,note:String,date:Date,investment:Bool)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,source.currentUID==p.owner,pendingCount==0,
              target>=0,!note.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              Calendar.current.isDateInToday(date),let raw=p.rawAccounts[id],
              let row=projection.slices[.accounts]?.rows.first(where:{$0.key.documentID==raw}),
              let revision=row.fields["balance_revision"] as? String,let prior=p.balances[id],
              let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding else{
            return .failure(.init("Verify account revision and supply today's date and an explicit note. No posting occurred."))
        }
        do{
            let op=UUID().uuidString.lowercased(),command=try GatewayEnvelope(route:.balance,owner:p.owner,operation:op,
                fields:["owner":p.owner,"operation":op,"authorityEpoch":access.epoch,"account":raw,
                    "action":investment ? "investment":"adjustment","expected":["minor":prior,"revision":revision] as [String:Any],
                    "target":target,"metadata":NSNull(),"note":note],hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            let detail="Current server balance: "+ringgit(Int(prior))+"\nTarget: "+ringgit(Int(target))+"\n"+note
            return .success(.init(detail:detail,confirm:{[weak self] in
                let result=await gateway.execute(command,confirmed:true);self?.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown; original operation retained. Do not repeat.":"Server has not confirmed the adjustment."
            }))
        }catch{return .failure(.init("Balance adjustment requires review."))}
    }
    func prepareDelete(_ entry:PocketEntry)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,source.currentUID==p.owner,pendingCount==0,
              let raw=p.rawTransactions[entry.id],let row=projection.slices[.transactions]?.rows.first(where:{$0.key.documentID==raw}),
              let original=LiveGatewayRows.posting(row),let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding else{
            return .failure(.init("The original transaction and reviewed revision are unavailable."))
        }
        do{
            let command=try GatewayEnvelope.ledger(.init(owner:p.owner,operation:UUID().uuidString.lowercased(),transaction:raw,expected:original,desired:nil),authorityEpoch:access.epoch,hostedBinding:binding)
            return .success(.init(detail:"Delete the reviewed shared transaction? The server verifies the original value and references.\n"+entry.title+" "+ringgit(entry.minorUnits),confirm:{[weak self] in
                let result=await gateway.execute(command,confirmed:true);self?.refreshPending()
                if result.outcome == .accepted || result.outcome == .replay{return nil}
                return result.outcome == .unknown ? "Outcome unknown; original deletion retained for receipt review.":"Deletion was not confirmed by the server."
            }))
        }catch{return .failure(.init("Deletion requires review."))}
    }
    func prepare(_ entry:PocketEntry,editing:Bool)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{
        guard selected,let source,let gateway,let p=presentation,source.currentUID==p.owner,
              let access=await source.readHostedGatewayAccess(),let binding=access.hostedBinding,
              pendingCount==0 else{return .failure(.init("Verify the shared gateway or reconcile the pending command first."))}
        let owner=p.owner,op=UUID().uuidString.lowercased(),document=editing ? p.rawTransactions[entry.id]:entry.id.uuidString.lowercased()
        guard let document,entry.minorUnits>0,[.expense,.income,.transfer].contains(entry.kind) else{return .failure(.init("Transaction needs review."))}
        let kind=entry.kind.rawValue.lowercased(),cat=kind=="transfer" ? "transfer":entry.categoryID.flatMap{p.rawCategories[$0]}
        guard let cat else{return .failure(.init("Choose a current shared category."))}
        let old=editing ? projection.slices[.transactions]?.rows.first(where:{$0.key.documentID==document}).flatMap(LiveGatewayRows.posting):nil
        if editing && old==nil{return .failure(.init("The reviewed transaction revision is unavailable."))}
        if editing,let old,!old.posting.allocations.isEmpty{return .failure(.init("Existing split requires dedicated reviewed editing; no change has been posted."))}
        let exactDate:Int64
        if let old,entry.date==Date(timeIntervalSince1970:Double(old.posting.eventMillis)/1000){exactDate=old.posting.eventMillis}
        else{exactDate=Int64((entry.date.timeIntervalSince1970*1000).rounded(.down))}
        do{
            var command:GatewayEnvelope
            var detail="\(entry.kind.rawValue) "+ringgit(entry.minorUnits)+"\n"+entry.title
            if binding.mode == .lazy && !editing {
                guard kind != "transfer" else{return .failure(.init("Transfers require Detailed mode."))}
                let body:[String:Any]=["owner":owner,"operation":op,"kind":kind,"amount":entry.minorUnits,"category":cat,"poolTag":NSNull(),"note":entry.title,"eventMillis":exactDate]
                let preview=try GatewayEnvelope(route:.lazyPreview,owner:owner,operation:op,fields:body,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
                let result=await gateway.execute(preview,confirmed:true)
                guard result.outcome == .accepted,let bytes=result.response,let allocation=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
                      let order=allocation["deductionOrder"] as? [String],let values=allocation["allocation"] as? [String:NSNumber] else{return .failure(.init("Unable to verify the server allocation."))}
                var post=body;post["authorityEpoch"]=access.epoch;post["transaction"]=document;post["preview"]=allocation
                for id in order{guard let raw=values[id],let account=p.rawAccounts.first(where:{$0.value==id}),let name=p.accounts.first(where:{$0.id==account.key})?.name else{return .failure(.init("Allocation references an unverified account."))};detail+="\n"+name+" "+ringgit(raw.intValue)}
                detail+="\n"+((allocation["fallbackWarnings"] as? [String] ?? []).joined(separator:"\n"))
                command=try .init(route:.lazyPost,owner:owner,operation:op,fields:post,hostedBinding:binding,hostedReviewedEpoch:access.epoch)
            }else{
                guard let account=p.rawAccounts[entry.account] else{return .failure(.init("Choose a verified account."))}
                let target=entry.target.flatMap{p.rawAccounts[$0]}
                let unchangedTitle=editing && p.entries.first(where:{$0.id==entry.id})?.title==entry.title
                let note=unchangedTitle ? (old?.posting.note ?? entry.title):entry.title
                let posting=SharedLedgerPosting(kind:kind,amount:Int64(entry.minorUnits),account:account,target:target,category:cat,eventMillis:exactDate,note:note,allocations:[:])
                command=try .ledger(.init(owner:owner,operation:op,transaction:document,expected:old,desired:posting),authorityEpoch:access.epoch,hostedBinding:binding)
            }
            return .success(.init(detail:detail,confirm:{[weak self] in
                guard let self else{return "Shared session closed."}
                let result=await gateway.execute(command,confirmed:true);self.refreshPending()
                switch result.outcome{
                case .accepted,.replay:
                    if self.offlineDrafts.contains(where:{$0.id==entry.id}){do{try self.drafts?.remove(entry.id,verifiedUID:source.currentUID)}catch{return "Server confirmed; draft cleanup failed. Do not repost."}}
                    self.refreshPending();self.status="Server confirmed; waiting for shared snapshot";return nil
                case .unknown:self.status="Outcome unknown; do not create another transaction";return "Original operation retained for receipt reconciliation."
                default:return "Server has not confirmed this command. Recheck shared state."
                }
            }))
        }catch{return .failure(.init("Command needs review; no posting occurred."))}
    }
    #else
    func page(next:Bool){}
    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    func refreshDO(){}
    func setDOForeground(_ active:Bool){}
    #endif
    func saveDraft(_ entry:PocketEntry)->String?{"Shared gateway disabled."}
    func prepareDelete(_ entry:PocketEntry)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareAccountOpening(_ account:PocketSecondaryAccount,note:String)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareAccountMetadata(_ account:PocketSecondaryAccount,original:PocketSecondaryAccount)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareShortcut(_ shortcut:Stage1Shortcut,editing:Bool,delete:Bool=false,original:Stage1Shortcut?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareShortcutExecution(_ shortcut:Stage1Shortcut,entryID:UUID,accountID:UUID?)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareRecurring(_ plan:Stage1RecurringPlan,editing:Bool,activeOverride:Bool?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareCategory(_ category:Stage1Category,editing:Bool,original:Stage1Category?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareBudget(month:Date,minor:Int64,original:Int64?=nil)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepareBalance(id:UUID,target:Int64,note:String,date:Date,investment:Bool)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    func prepare(_ entry:PocketEntry,editing:Bool)async->Result<UnifiedPocketReview,UnifiedPocketFailure>{.failure(.init("Shared gateway disabled."))}
    #endif
}
struct UnifiedPocketFailure:Error {
    let message:String
    init(_ message:String){self.message=message}
}

// Second explicit confirmation in the existing editor, never a different ledger.
struct UnifiedPocketReviewSheet:View {
    let review:UnifiedPocketReview
    let onFinish:(String?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy=false
    @State private var cancel=false
    var body:some View {
        NavigationStack {
            Form {
                Text(review.detail)
                Text("Only the reviewed operation will be sent to the shared ledger.").font(.caption)
            }
            .navigationTitle("Review shared change")
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("Cancel"){cancel=true}.disabled(busy)}
                ToolbarItem(placement:.confirmationAction){Button("Confirm"){busy=true;Task{@MainActor in let error=await review.confirm();busy=false;onFinish(error);dismiss()}}.disabled(busy)}
            }
            .confirmationDialog("Discard this unposted review?",isPresented:$cancel,titleVisibility:.visible){Button("Discard",role:.destructive){dismiss()};Button("Keep reviewing",role:.cancel){}}
        }.interactiveDismissDisabled()
    }
}
