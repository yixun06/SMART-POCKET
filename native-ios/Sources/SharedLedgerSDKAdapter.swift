#if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_COMMAND_EMULATOR
import Foundation
import CoreFoundation
import CryptoKit
import FirebaseAuth
import FirebaseFirestore

// Emulator-only SDK adapter, not reachable from a personal/production IPA.
struct SharedLedgerSDKAdapter {
    let firestore: Firestore
    let auth: Auth
    private func verify(_ owner: String) throws {
        guard firestore.app.options.projectID == "demo-smart-pocket",
              firestore.settings.host == "127.0.0.1:8080", !firestore.settings.isSSLEnabled,
              auth.currentUser?.uid == owner, SharedLedgerCommand.validID(owner) else {
            throw SharedLedgerCommandError.ownerMismatch
        }
    }
    private func minor(_ raw: Any?) throws -> Int64 {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              n.doubleValue.isFinite else { throw SharedLedgerCommandError.invalid }
        let cents = n.doubleValue * 100
        guard abs(cents) <= 100_000_000_000, abs(cents.rounded()-cents) < 0.00001 else { throw SharedLedgerCommandError.invalid }
        return Int64(cents.rounded())
    }
    private func record(_ data: [String:Any]?, _ command: SharedLedgerCommand) throws -> SharedLedgerRecord? {
        guard let data else { return nil }
        // Never infer an old client's concurrency revision, or silently round legacy money.
        guard data["_id"] as? String == command.transaction, data["user_id"] as? String == command.owner,
              let revision = data["command_revision"] as? String, SharedLedgerCommand.validID(revision),
              let kind = data["type"] as? String, let account = data["account_id"] as? String,
              let category = data["category_id"] as? String, let stamp = data["datetime"] as? Timestamp,
              stamp.nanoseconds % 1_000_000 == 0, let note = data["note"] as? String else { throw SharedLedgerCommandError.conflict }
        func splits(_ value: Any?) throws -> [String:Int64] {
            if value == nil || value is NSNull { return [:] }
            guard let map = value as? [String:Any] else { throw SharedLedgerCommandError.invalid }
            return try map.mapValues { try minor($0) }
        }
        let split = try splits(data["splits"])
        guard split == (try splits(data["split_details"])) else { throw SharedLedgerCommandError.conflict }
        let posting = SharedLedgerPosting(kind: kind, amount: try minor(data["amount"]), account: account,
            target: data["to_account_id"] as? String, category: category,
            eventMillis: stamp.seconds*1000 + Int64(stamp.nanoseconds)/1_000_000, note: note, allocations: split)
        _ = try posting.effect()
        return SharedLedgerRecord(revision: revision, posting: posting)
    }

    func execute(_ command: SharedLedgerCommand) async throws -> Bool {
        try verify(command.owner)
        guard SharedLedgerCommand.validID(command.operation), SharedLedgerCommand.validID(command.transaction) else { throw SharedLedgerCommandError.invalid }
        let digest = SHA256.hash(data: command.canonicalBytes()).map { String(format:"%02x", $0) }.joined()
        let user = firestore.collection("users").document(command.owner)
        let receipt = user.collection("ledger_command_receipts").document(command.operation)
        let row = user.collection("transactions").document(command.transaction)
        let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            firestore.runTransaction({ (transaction, errorPointer) -> Any? in
                do {
                    try verify(command.owner)
                    let received = try transaction.getDocument(receipt)
                    if received.exists {
                        guard let data = received.data(), data["digest"] as? String == digest,
                              data["owner"] as? String == command.owner, data["transaction_id"] as? String == command.transaction
                        else { throw SharedLedgerCommandError.conflict }
                        return NSNumber(value: true)
                    }
                    let existing = try transaction.getDocument(row)
                    let current = try record(existing.data(), command)
                    let old = try current?.posting.effect() ?? [:]
                    let next = try command.desired?.effect() ?? [:]
                    if let p = command.desired, p.kind != "transfer" {
                        let category = try transaction.getDocument(user.collection("categories").document(p.category))
                        guard let data = category.data(), data["user_id"] as? String == command.owner,
                              data["type"] as? String == p.kind else { throw SharedLedgerCommandError.invalid }
                    }
                    var balances: [String:Int64] = [:]
                    let accounts = user.collection("accounts")
                    for accountID in Set(old.keys).union(next.keys) {
                        guard let data = try transaction.getDocument(accounts.document(accountID)).data() else { throw SharedLedgerCommandError.missingAccount }
                        guard data["user_id"] as? String == command.owner, data["type"] as? String != "investment" else { throw SharedLedgerCommandError.ownerMismatch }
                        balances[accountID] = try minor(data["balance"])
                    }
                    let planned = try SharedLedgerCommandPlanner.plan(command, actor: auth.currentUser?.uid, current: current, receipt: nil, balances: balances)
                    try verify(command.owner)
                    for (id,value) in planned.balances {
                        transaction.updateData(["balance": Double(value)/100, "updated_at": FieldValue.serverTimestamp()], forDocument:accounts.document(id))
                    }
                    if let p = planned.next?.posting {
                        let splits = p.allocations.mapValues { Double($0)/100 }
                        let time = Timestamp(seconds:p.eventMillis/1000, nanoseconds:Int32(p.eventMillis%1000)*1_000_000)
                        let replacement: [String:Any] = [
                            "_id": command.transaction, "user_id":command.owner,
                            "command_revision":command.operation, "account_id":p.account, "category_id":p.category,
                            "type":p.kind,"amount":Double(p.amount)/100,"note":p.note,"datetime":time,
                            "updated_at":FieldValue.serverTimestamp(),
                            "to_account_id":p.target.map{ $0 as Any } ?? FieldValue.delete(),
                            "splits":splits.isEmpty ? FieldValue.delete() : splits,
                            "split_details":splits.isEmpty ? FieldValue.delete() : splits
                        ]
                        if existing.exists { transaction.updateData(replacement, forDocument:row) }
                        else {
                            // set() cannot use delete transforms without merge: omit absent fields.
                            var data = replacement.filter { !["to_account_id","splits","split_details"].contains($0.key) }
                            if let target = p.target { data["to_account_id"]=target }
                            if !splits.isEmpty { data["splits"]=splits;data["split_details"]=splits }
                            data["created_at"]=FieldValue.serverTimestamp();data["source"]="manual"
                            transaction.setData(data, forDocument:row)
                        }
                    } else { transaction.deleteDocument(row) }
                    transaction.setData(["version":1,"owner":command.owner,"transaction_id":command.transaction,"digest":digest,
                        "created_at":FieldValue.serverTimestamp()], forDocument:receipt)
                    return NSNumber(value:false)
                } catch {
                    errorPointer?.pointee = error as NSError
                    return nil
                }
            }, completion: { value,error in
                if let error { continuation.resume(throwing:error) }
                else if let replay = value as? NSNumber { continuation.resume(returning:replay.boolValue) }
                else { continuation.resume(throwing:SharedLedgerCommandError.invalid) }
            })
        }
        return result
    }
}
#endif
