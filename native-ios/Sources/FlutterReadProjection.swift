import Foundation
import CoreFoundation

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
        if let embedded = fields["_id"], (embedded as? String) != documentID { problems.append("embedded_id_conflict") }
        let monetary: [String]
        switch collection {
        case .accounts: monetary = ["balance"]
        case .transactions: monetary = ["amount"]
        case .assetProfiles: monetary = ["total_asset"]
        case .categories: monetary = []
        case .budgets, .shortcuts, .recurringPlans: monetary = ["amount"]
        }
        for field in monetary {
            guard let n = fields[field] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite,
                  let v = Decimal(string: n.stringValue, locale: Locale(identifier: "en_US_POSIX")) else {
                problems.append("invalid_" + field); continue
            }
            var value = v
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 2, .plain)
            if rounded != v { problems.append("subcent_" + field) }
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
}
