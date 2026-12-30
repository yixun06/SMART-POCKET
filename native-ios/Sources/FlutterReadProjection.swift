import Foundation
import CoreFoundation

// Read-side mirror of the trusted legacy projection. Binary floating tails
// may be represented as exact cents; genuine subcent must remain Review.
enum FlutterLegacyProjection {
    static func minor(_ value:Any?) -> Int64? {
        guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else{return nil}
        let v=n.doubleValue
        guard v.isFinite else{return nil}
        let rounded=(v*100).rounded(.toNearestOrAwayFromZero)
        guard rounded.isFinite,abs(rounded)<=100_000_000_000 else{return nil}
        let exact=rounded/100
        guard abs(v-exact)<=4*max(v.ulp,exact.ulp) else{return nil}
        return Int64(rounded)
    }
    static func present(_ d:[String:Any],_ key:String)->Bool { d[key] != nil && !(d[key] is NSNull) }
    static func split(_ d:[String:Any],_ key:String)->[String:Int64]? {
        guard present(d,key) else{return [:]}
        guard let map=d[key] as? [String:Any],map.count<=10 else{return nil}
        var result=[String:Int64]()
        for (id,value) in map {
            guard !id.isEmpty,id.utf8.count<=512,!id.contains("/"),id != ".",id != "..",
                  let v=minor(value),v>0 else{return nil}
            result[id]=v
        }
        return result
    }
    // Trusted server balance commands emit read-only adjustment traces. This
    // parser accepts signed/zero deltas ONLY in that exact trace shape.
    static func correction(_ d:[String:Any])->(account:String,minor:Int64,investment:Bool)? {
        guard d["type"] as? String=="adjustment",d["source"] as? String=="manual_correction",
              d["category_id"] as? String=="adjustment",let kind=d["command_kind"] as? String,
              ["opening","adjustment","investment"].contains(kind),let account=d["account_id"] as? String,!account.isEmpty,
              let revision=d["command_revision"] as? String,!revision.isEmpty,let amount=minor(d["amount"]),
              (kind=="opening" ? amount>=0:amount != 0) else{return nil}
        for key in ["splits","split_details"] {
            guard let map=d[key] as? [String:Any],Set(map.keys)==[account],minor(map[account])==amount else{return nil}
        }
        return (account,amount,kind=="investment")
    }
    static func millis(seconds:Int64,nanoseconds:Int32)->Int64? {
        guard seconds>=0,seconds<=253_402_300_799,nanoseconds>=0,nanoseconds<1_000_000_000 else{return nil}
        let value=seconds*1000+Int64(nanoseconds/1_000_000)
        return value>0 ? value:nil
    }
}

// Read-only projection, deliberately independent of Stage1Ledger and its write commands.
// Composite IDs are the document path, not a UUID generated during backup import.
enum FlutterReadCollection: String, CaseIterable, Hashable {
    case accounts, transactions, categories, assetProfiles = "asset_profiles", budgets, shortcuts, recurringPlans = "recurring_plans"
}
struct FlutterReadKey: Hashable { let uid: String; let collection: FlutterReadCollection; let documentID: String }
struct FlutterReadRow {
    let key: FlutterReadKey
    // SDK-native immutable snapshot values. Preserve timestamps (including nanoseconds),
    // integer/double and unknown nested fields. No JSON round-trip or numeric default.
    let fields: [String: Any]
    let issues: [String]
    init?(uid: String, collection: FlutterReadCollection, documentID: String, fields: [String: Any]) {
        let valid: (String) -> Bool = { !$0.isEmpty && !$0.contains("/") && $0 != "." && $0 != ".." }
        guard valid(uid), valid(documentID) else { return nil }
        if let owner = fields["user_id"], (owner as? String) != uid { return nil }
        key = FlutterReadKey(uid: uid, collection: collection, documentID: documentID)
        self.fields = fields
        var problems = [String]()
        if FlutterLegacyProjection.present(fields,"_id"), (fields["_id"] as? String) != documentID { problems.append("embedded_id_conflict") }
        let monetary: [String]
        switch collection {
        case .accounts: monetary = ["balance"]
        case .transactions: monetary = ["amount"]
        case .assetProfiles: monetary = ["total_asset"]
        case .categories: monetary = []
        case .budgets, .shortcuts, .recurringPlans: monetary = ["amount"]
        }
        for field in monetary {
            guard let n = fields[field] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),n.doubleValue.isFinite else {
                problems.append("invalid_" + field); continue
            }
            if FlutterLegacyProjection.minor(n)==nil {problems.append("subcent_" + field)}
        }
        if collection == .transactions && fields["datetime"] == nil { problems.append("missing_datetime") }
        issues = problems
    }
}
enum FlutterReadAvailability: Equatable {
    case waiting, serverObserved, cached, pendingWrites, overLimit, unavailable
}
struct FlutterReadSlice {
    var availability: FlutterReadAvailability
    // Rows are intentionally withheld for cache, pending local writes and incomplete reads.
    var rows: [FlutterReadRow]
    var lastServerObservation: Date?
    // Trusted rows from this session only: explicitly read-only and stale.
    var lastServerRows: [FlutterReadRow] = []
    // If present this is one independently verified history page, never a
    // complete ledger or a snapshot suitable for total reconciliation.
    var pageOrdinal:Int? = nil
    var pageHasPrevious:Bool = false
    var pageHasNext:Bool = false
}
struct FlutterReadProjection {
    static let cap = 1000
    private(set) var generation = UUID()
    private(set) var owner: String?
    private(set) var slices: [FlutterReadCollection: FlutterReadSlice] = [:]
    mutating func clear() {
        generation = UUID()
        owner = nil
        slices = [:]
    }
    mutating func start(owner uid: String) -> UUID? {
        clear()
        guard !uid.isEmpty, !uid.contains("/"), uid != ".", uid != ".." else { return nil }
        owner = uid
        for c in FlutterReadCollection.allCases {
            slices[c] = .init(availability: .waiting, rows: [], lastServerObservation: nil)
        }
        return generation
    }
    mutating func accept(generation token: UUID, currentUID: String?, collection c: FlutterReadCollection,
                         cache: Bool, pending: Bool, rows: [FlutterReadRow]?, observedAt: Date) {
        guard token == generation, let uid = owner else { return }
        guard currentUID == uid else { clear(); return }
        var state: FlutterReadAvailability
        let previousTime = slices[c]?.lastServerObservation
        let previousRows = slices[c]?.lastServerRows ?? []
        if rows == nil { state = .unavailable }
        else if pending { state = .pendingWrites }
        else if cache { state = .cached }
        else if (rows?.count ?? 0) > Self.cap { state = .overLimit }
        else if let rows, rows.allSatisfy({ $0.key.uid == uid && $0.key.collection == c }),
                Set(rows.map(\.key)).count == rows.count { state = .serverObserved }
        else { state = .unavailable }
        slices[c] = .init(availability: state, rows: state == .serverObserved ? (rows ?? []) : [],
                          lastServerObservation: state == .serverObserved ? observedAt : previousTime,
                          lastServerRows: state == .serverObserved ? (rows ?? []) : previousRows)
    }
    mutating func acceptHistoryPage(generation token:UUID,currentUID:String?,ordinal:Int,hasPrevious:Bool,
                                    hasNext:Bool,availability:FlutterReadAvailability,rows:[FlutterReadRow],observedAt:Date?) {
        guard token==generation,let uid=owner else{return}
        guard currentUID==uid else{clear();return}
        guard ordinal>=1,rows.count<=Self.cap,
              rows.allSatisfy({$0.key.uid==uid && $0.key.collection == .transactions}),
              Set(rows.map(\.key)).count==rows.count else{
            slices[.transactions] = .init(availability:.unavailable,rows:[],lastServerObservation:nil,pageOrdinal:ordinal)
            return
        }
        slices[.transactions] = .init(availability:availability,rows:availability == .serverObserved ? rows:[],
            lastServerObservation:observedAt,lastServerRows:rows,pageOrdinal:ordinal,
            pageHasPrevious:hasPrevious,pageHasNext:availability == .serverObserved && hasNext)
    }

}
