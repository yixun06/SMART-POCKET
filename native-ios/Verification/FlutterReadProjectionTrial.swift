import Foundation
@main struct ProjectionChecks {
    static func main() {
        let uid = "fixture-reader"
        func row(_ id: String, _ balance: Any, more: [String: Any] = [:]) -> FlutterReadRow {
            var v = more; v["balance"] = balance
            return FlutterReadRow(uid: uid, collection: .accounts, documentID: id, fields: v)!
        }
        let a = row("default_cash", 120.50, more: ["future_field": ["nested": true]])
        precondition(a.key.documentID == "default_cash" && a.issues.isEmpty && a.fields["future_field"] != nil)
        precondition(row("other", true).issues == ["invalid_balance"])
        precondition(row("other", 0.125).issues == ["subcent_balance"])
        precondition(row("other", 0, more: ["_id":"mismatch"]).issues == ["embedded_id_conflict"])
        precondition(FlutterReadRow(uid: uid, collection: .accounts, documentID: "cash", fields: ["user_id":"wrong"]) == nil)
        var p = FlutterReadProjection()
        precondition(p.start(owner: "bad/owner") == nil)
        let g = p.start(owner: uid)!
        func accept(_ token: UUID, _ actor: String?, _ cache: Bool, _ pending: Bool, _ rows: [FlutterReadRow]?) {
            p.accept(generation: token, currentUID: actor, collection: .accounts, cache: cache,
                     pending: pending, rows: rows, observedAt: Date(timeIntervalSince1970: 100))
        }
        accept(g,uid,false,false,[a]); precondition(p.slices[.accounts]?.availability == .serverObserved)
        accept(g,uid,true,false,[a]); precondition(p.slices[.accounts]?.availability == .cached && p.slices[.accounts]?.rows.count == 0 && p.slices[.accounts]?.lastServerRows.count == 1)
        accept(g,uid,false,true,[a]); precondition(p.slices[.accounts]?.availability == .pendingWrites)
        accept(g,uid,false,false,[a,a]); precondition(p.slices[.accounts]?.availability == .unavailable)
        accept(g,uid,false,false,Array(repeating:a,count:1001)); precondition(p.slices[.accounts]?.availability == .overLimit)
        accept(g,uid,false,false,nil); precondition(p.slices[.accounts]?.availability == .unavailable)
        accept(g,uid,false,false,[]); precondition(p.slices[.accounts]?.availability == .serverObserved && p.slices[.accounts]?.rows.isEmpty == true)
        accept(g,nil,false,false,[a]); precondition(p.owner == nil && p.slices.isEmpty)
        _ = p.start(owner:"another-fixture"); accept(g,uid,false,false,[a])
        precondition(p.owner == "another-fixture" && p.slices[.accounts]?.availability == .waiting)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sp-drafts-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LiveLedgerDraftStore(fileURL: directory.appendingPathComponent("drafts.json"), ownerUID: uid)
        do {
            let draft = LiveLedgerDraft(id: UUID(), createdAt: Date(timeIntervalSince1970: 100), kind: "expense", minor: 1250, note: "synthetic")
            try store.append(draft, verifiedUID: uid)
            try store.append(draft, verifiedUID: uid)
            let initial = try store.load(verifiedUID: uid)
            precondition(initial == [draft])
            do { _ = try store.load(verifiedUID: "other"); preconditionFailure("Cross-owner draft access") }
            catch LiveLedgerDraftStore.Validation.ownerMismatch {}
            do { try store.append(.init(id: draft.id, createdAt: draft.createdAt, kind: "expense", minor: 1, note: "different"), verifiedUID: uid); preconditionFailure("Conflicting draft replaced") }
            catch LiveLedgerDraftStore.Validation.conflict {}
            try store.remove(draft.id, verifiedUID: uid)
            let final = try store.load(verifiedUID: uid)
            precondition(final.isEmpty)
        } catch { preconditionFailure("Synthetic draft checks failed") }
        print("PASS: synthetic projection & owner-scoped protected draft checks")
    }
}
