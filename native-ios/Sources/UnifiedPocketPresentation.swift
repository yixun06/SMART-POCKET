import Foundation
import SwiftUI
import CryptoKit

// Presentation identifiers are not new cloud identities. Only the retained
// exact source path may be used in a command. Never serialize this projection
// into Stage1PersonalStore, Flutter backups, or an authoritative balance.
enum UnifiedPocketIDs {
    static func displayID(owner:String,collection:String,document:String)->UUID {
        var b=Array(SHA256.hash(data:Data([owner,collection,document].map{"\($0.utf8.count):"+$0}.joined().utf8)).prefix(16))
        b[6]=(b[6]&0x0f)|0x50;b[8]=(b[8]&0x3f)|0x80
        return UUID(uuid:(b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]))
    }
}
struct UnifiedPocketPresentation {
    var owner:String
    var accounts:[Stage1Account]=[]
    var categories:[Stage1Category]=[]
    var entries:[PocketEntry]=[]
    var balances:[UUID:Int64]=[:]
    var rawAccounts:[UUID:String]=[:]
    var rawCategories:[UUID:String]=[:]
    var rawTransactions:[UUID:String]=[:]
    var recurringPlans:[Stage1RecurringPlan]=[]
    var rawRecurring:[UUID:String]=[:]
    var shortcuts:[Stage1Shortcut]=[]
    var rawShortcuts:[UUID:String]=[:]
    var budgetMinor:Int64?
    var serverPage:Int?
    var accountBalancesVerified=false
    var historyComplete=false
    var dataReview=false
    var nextPage=false
    var previousPage=false
    // UI selectors need this in-memory metadata only; no financial effects or
    // original imported data are assigned to opening balances.
    var selectorOnlyLedger:Stage1Ledger {
        .init(accounts:accounts,entries:[],categories:categories,shortcuts:shortcuts,recurringPlans:recurringPlans)
    }
    var liquidMinor:Int? {
        guard accountBalancesVerified,!dataReview else{return nil}
        var total:Int64=0
        for account in accounts where account.liquid {
            guard let minor=balances[account.id] else{return nil}
            let (next,overflow)=total.addingReportingOverflow(minor)
            guard !overflow else{return nil};total=next
        }
        return Int(exactly:total)
    }
}
#if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
import FirebaseFirestore

extension UnifiedPocketPresentation {
    static func project(_ p:FlutterReadProjection,owner:String)->Self {
        var a=Self(owner:owner)
        guard p.owner==owner else {a.dataReview=true;return a}
        func id(_ c:String,_ r:String)->UUID{UnifiedPocketIDs.displayID(owner:owner,collection:c,document:r)}
        let accountSlice=p.slices[.accounts]
        a.accountBalancesVerified=accountSlice?.availability == .serverObserved
        let rawAccountRows=accountSlice?.rows ?? []
        let choices=LiveGatewayRows.accounts(rawAccountRows)
        if choices.requiresReview {a.dataReview=true}
        for r in choices.active {
            let key=id("accounts",r.docID)
            guard a.rawAccounts.updateValue(r.docID,forKey:key)==nil else{a.dataReview=true;continue}
            let row=rawAccountRows.first(where:{$0.key.documentID==r.docID})
            let liquid=(row?.fields["is_liquid"] as? Bool) ?? false
            if row?.fields["is_liquid"] as? Bool == nil {a.dataReview=true}
            let displayTypes=["cash":"Cash","bank":"Bank","ewallet":"Ewallet","investment":"Investment"]
            let displayTags=["daily_use":"Daily Use","savings":"Savings","investment":"Investment"]
            let type=displayTypes[r.type.lowercased()] ?? r.type,tag=displayTags[r.tag.lowercased()] ?? r.tag
            a.accounts.append(.init(id:key,name:r.label,liquid:liquid,openingMinor:0,
                 provider:row?.fields["provider"] as? String ?? "",type:type,bucket:tag))
            a.balances[key]=r.balanceMinor
        }
        if p.slices[.categories]?.availability == .serverObserved {
            for row in p.slices[.categories]?.rows ?? [] {
                let d=row.fields
                guard row.issues.isEmpty,d["archived"] as? Bool != true,let name=d["name"] as? String,
                      let type=d["type"] as? String,let kind=Stage1Kind(rawValue:type.capitalized),[Stage1Kind.expense,.income].contains(kind) else{continue}
                let key=id("categories",row.key.documentID)
                guard a.rawCategories.updateValue(row.key.documentID,forKey:key)==nil else{a.dataReview=true;continue}
                a.categories.append(.init(id:key,name:name,kind:kind,icon:d["icon"] as? String ?? "tag"))
            }
        }
        if let slice=p.slices[.shortcuts],slice.availability == .serverObserved,slice.pageOrdinal==nil {
            for row in slice.rows {
                let d=row.fields
                guard row.issues.isEmpty,let label=d["label"] as? String,let amount=LiveGatewayRows.minor(d["amount"]),amount>0,
                      let type=d["type"] as? String,let kind=Stage1Kind(rawValue:type.capitalized),[.expense,.income].contains(kind),
                      let cat=d["category_id"] as? String,let category=a.rawCategories.first(where:{$0.value==cat})?.key else{continue}
                let key=id("shortcuts",row.key.documentID)
                let use=d["use_default_account"] as? Bool ?? true
                let defaultRaw=(d["detailed_default_account_id"] as? String) ?? (d["default_account_id"] as? String)
                let account=defaultRaw.flatMap{raw in a.rawAccounts.first(where:{$0.value==raw})?.key}
                a.rawShortcuts[key]=row.key.documentID
                a.shortcuts.append(.init(id:key,label:label,minor:amount,kind:kind,categoryID:category,useDefaultAccount:use,
                    detailedDefaultID:account,lazyPoolTag:d["default_pool_tag"] as? String,requiresDetailedReconfirmation:d["require_detailed_reconfirm"] as? Bool == true || (use && account==nil)))
            }
        }
        if let slice=p.slices[.recurringPlans],slice.availability == .serverObserved,slice.pageOrdinal==nil {
            let f=DateFormatter();f.dateFormat="yyyy-MM-dd";f.locale=Locale(identifier:"en_US_POSIX");f.calendar=Calendar(identifier:.gregorian);f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur")
            func day(_ value:Any?)->String?{guard let t=value as? Timestamp else{return nil};let date=t.dateValue(),day=f.string(from:date);guard f.date(from:day)==date else{return nil};return day}
            for row in slice.rows {
                let d=row.fields
                guard row.issues.isEmpty,let label=d["label"] as? String,let minor=LiveGatewayRows.minor(d["amount"]),minor>0,
                      let type=d["type"] as? String,let kind=Stage1Kind(rawValue:type.capitalized),[.expense,.income,.transfer].contains(kind),
                      let raw=d["accountId"] as? String,let account=a.rawAccounts.first(where:{$0.value==raw})?.key,
                      let version=GatewayAuthority.positive(d["version"]),let interval=GatewayAuthority.positive(d["intervalDays"]),
                      let start=day(d["startDate"]),let end=day(d["endDate"]),let next=day(d["nextRunAt"]),let active=d["active"] as? Bool else{continue}
                let cat=(d["categoryId"] as? String).flatMap{raw in a.rawCategories.first(where:{$0.value==raw})?.key}
                let target=(d["toAccountId"] as? String).flatMap{raw in a.rawAccounts.first(where:{$0.value==raw})?.key}
                guard kind == .transfer ? target != nil:cat != nil else{continue}
                let key=id("recurring_plans",row.key.documentID);a.rawRecurring[key]=row.key.documentID
                a.recurringPlans.append(.init(id:key,label:label,minor:minor,kind:kind,accountID:account,targetID:target,categoryID:cat,note:d["note"] as? String,intervalDays:Int(interval),startDay:start,endDay:end,nextDay:next,active:active,version:Int(version)))
            }
        }
        if let budget=p.slices[.budgets],budget.availability == .serverObserved,budget.pageOrdinal==nil {
            let f=DateFormatter();f.dateFormat="yyyy-MM";f.locale=Locale(identifier:"en_US_POSIX");f.calendar=Calendar(identifier:.gregorian);f.timeZone=TimeZone(identifier:"Asia/Kuala_Lumpur")
            let month=f.string(from:Date())
            if let row=budget.rows.first(where:{$0.key.documentID==month}) {
                if row.issues.isEmpty {a.budgetMinor=LiveGatewayRows.minor(row.fields["amount"])}
            }else{a.budgetMinor=0}
        }
        guard let tx=p.slices[.transactions],tx.availability == .serverObserved else{return a}
        a.serverPage=tx.pageOrdinal;a.historyComplete=tx.pageOrdinal==nil // page never means entire ledger
        a.previousPage=tx.pageHasPrevious;a.nextPage=tx.pageHasNext
        for row in tx.rows {
            let d=row.fields
            if row.issues.isEmpty,let correction=FlutterLegacyProjection.correction(d),let date=LiveGatewayRows.millis(d["datetime"]),let amount=Int(exactly:correction.minor),let note=d["note"] as? String {
                let key=id("transactions",row.key.documentID)
                // Read only: deliberately no rawTransactions entry and no editor action.
                a.entries.append(.init(id:key,title:note,minorUnits:amount,kind:correction.investment ? .investment:.adjustment,account:id("accounts",correction.account),date:Date(timeIntervalSince1970:Double(date)/1000)))
                continue
            }
            guard let current=LiveGatewayRows.posting(row),let kind=EntryKind(rawValue:current.posting.kind.capitalized),
                  let amount=Int(exactly:current.posting.amount) else{a.dataReview=true;continue}
            let v=current.posting,key=id("transactions",row.key.documentID)
            guard a.rawTransactions.updateValue(row.key.documentID,forKey:key)==nil else{a.dataReview=true;continue}
            let catKey=id("categories",v.category)
            let category=a.categories.first(where:{$0.id==catKey})
            a.entries.append(.init(id:key,title:v.note.isEmpty ? (category?.name ?? kind.rawValue):v.note,
                minorUnits:amount,kind:kind,account:id("accounts",v.account),target:v.target.map{id("accounts",$0)},
                category:category.flatMap{PocketCategory(rawValue:$0.name)},date:Date(timeIntervalSince1970:Double(v.eventMillis)/1000),
                categoryID:category?.id,categoryName:category?.name,categoryIcon:category?.icon))
        }
        return a
    }
}
#endif
