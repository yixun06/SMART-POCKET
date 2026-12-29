import Foundation

// Pure contract -- no SDK or live write path. Feed fresh transaction/receipt/account
// snapshots read under a single Firestore transaction; apply the entire returned plan
// atomically, or none. Currency calculations use integer minor units throughout.
enum SharedLedgerCommandError: String, Error { case ownerMismatch, invalid, conflict, insufficient, missingAccount }
struct SharedLedgerPosting: Codable, Equatable {
    let kind: String
    let amount: Int64
    let account: String
    let target: String?
    let category: String
    let eventMillis: Int64
    let note: String
    let allocations: [String:Int64]
    private static let maxMinor: Int64 = 100_000_000_000
    func effect() throws -> [String:Int64] {
        guard amount > 0, amount <= Self.maxMinor, SharedLedgerCommand.validID(account),
              eventMillis > 0, note.utf8.count <= 512 else { throw SharedLedgerCommandError.invalid }
        if kind == "transfer" {
            guard let target, SharedLedgerCommand.validID(target), target != account, allocations.isEmpty,
                  category == "transfer" else { throw SharedLedgerCommandError.invalid }
            return [account:-amount, target:amount]
        }
        guard ["income","expense"].contains(kind), target == nil, SharedLedgerCommand.validID(category),
              allocations.count <= 10 else { throw SharedLedgerCommandError.invalid }
        let split = allocations.isEmpty ? [account:amount] : allocations
        guard split[account] != nil, split.allSatisfy({ SharedLedgerCommand.validID($0.key) && $0.value > 0 && $0.value <= Self.maxMinor }),
              split.values.reduce(0,+) == amount else { throw SharedLedgerCommandError.invalid }
        return split.mapValues { kind == "income" ? $0 : -$0 }
    }
}

struct SharedLedgerRecord: Codable, Equatable { let revision: String; let posting: SharedLedgerPosting }
struct SharedLedgerCommand: Codable, Equatable {
    let owner: String
    let operation: String    // immutable stable id retained on retry, distinct from transaction document id
    let transaction: String
    let expected: SharedLedgerRecord? // including original values, not just revision
    let desired: SharedLedgerPosting? // nil means delete
    static func validID(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 512 && !value.contains("/") && value != "." && value != ".." }
}
struct SharedLedgerCommandPlan: Equatable {
    var replay: Bool
    var balances: [String:Int64]
    var next: SharedLedgerRecord?
}
enum SharedLedgerCommandPlanner {
    static func plan(_ request: SharedLedgerCommand, actor: String?, current: SharedLedgerRecord?,
                     receipt: SharedLedgerCommand?, balances: [String:Int64]) throws -> SharedLedgerCommandPlan {
        guard actor == request.owner, SharedLedgerCommand.validID(request.owner) else { throw SharedLedgerCommandError.ownerMismatch }
        guard SharedLedgerCommand.validID(request.operation), SharedLedgerCommand.validID(request.transaction),
              request.expected != nil || request.desired != nil else { throw SharedLedgerCommandError.invalid }
        // Receipt is independent of the live row, so retry after an edit/delete cannot resurrect a transaction.
        if let receipt {
            guard receipt == request else { throw SharedLedgerCommandError.conflict }
            return .init(replay:true, balances:[:], next:current)
        }
        guard current == request.expected else { throw SharedLedgerCommandError.conflict }
        let old = try current?.posting.effect() ?? [:]
        let new = try request.desired?.effect() ?? [:]
        var updates: [String:Int64] = [:]
        for id in Set(old.keys).union(new.keys) {
            guard let balance = balances[id] else { throw SharedLedgerCommandError.missingAccount }
            guard balance >= 0, balance <= 100_000_000_000 else { throw SharedLedgerCommandError.invalid }
            let next = balance + (new[id] ?? 0) - (old[id] ?? 0)
            guard next >= 0 else { throw SharedLedgerCommandError.insufficient }
            guard next <= 100_000_000_000 else { throw SharedLedgerCommandError.invalid }
            updates[id] = next
        }
        // On commit store full immutable receipt + live row/effects in one atomic unit.
        let next = request.desired.map { SharedLedgerRecord(revision: request.operation, posting: $0) }
        return .init(replay:false,balances:updates,next:next)
    }
}

extension SharedLedgerCommand {
    // Deterministic length-prefixed UTF-8 fields; nil and empty are distinct.
    // Keep allocation keys sorted by raw UTF-8 bytes (not locale or UTF16).
    func canonicalBytes() -> Data {
        var output = Data()
        func field(_ value: String?) {
            guard let value else { output.append(Data("-1:".utf8)); return }
            let bytes = Data(value.utf8)
            output.append(Data("\(bytes.count):".utf8)); output.append(bytes)
        }
        func posting(_ value: SharedLedgerPosting?) {
            guard let value else { field(nil); return }
            field(value.kind); field(String(value.amount)); field(value.account); field(value.target)
            field(value.category); field(String(value.eventMillis)); field(value.note)
            field(String(value.allocations.count))
            for key in value.allocations.keys.sorted(by: { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }) {
                field(key); field(String(value.allocations[key]!))
            }
        }
        field("v1"); field(owner); field(operation); field(transaction)
        field(expected?.revision); posting(expected?.posting); posting(desired)
        return output
    }
}
