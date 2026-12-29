import Foundation
@main struct RunChecks {
    struct Step: Decodable {
        let operation, transaction: String
        let expected: String?
        let desired: SharedLedgerPosting?
        let expect: [String:Int64]?
        let replay: Bool?
        let error, actor: String?
    }
    struct Fixture: Decodable { let owner: String; let initial: [String:Int64]; let steps: [Step]; let firstCanonicalHex, unicodeCanonicalHex: String }
    static func main() throws {
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var balances = fixture.initial, rows: [String:SharedLedgerRecord] = [:], history: [String:SharedLedgerRecord] = [:], receipts: [String:SharedLedgerCommand] = [:]
        for s in fixture.steps {
            let r = SharedLedgerCommand(owner:fixture.owner,operation:s.operation,transaction:s.transaction,expected:s.expected.flatMap{history[$0]},desired:s.desired)
            if s.operation == "create1" || (s.operation == "op1" && s.error == nil) { precondition(r.canonicalBytes().map { String(format:"%02x",$0) }.joined() == fixture.firstCanonicalHex) }
            if s.operation == "unicode" { precondition(r.canonicalBytes().map { String(format:"%02x",$0) }.joined() == fixture.unicodeCanonicalHex) }
            let oldBalance = balances
            do {
                let p = try SharedLedgerCommandPlanner.plan(r, actor:s.actor ?? fixture.owner, current:rows[s.transaction], receipt:receipts[s.operation], balances:balances)
                precondition(s.error == nil)
                precondition(p.replay == (s.replay ?? false))
                if !p.replay {
                    balances.merge(p.balances){_,next in next}; rows[s.transaction] = p.next; receipts[s.operation]=r
                    if let next = p.next { history[s.operation]=next }
                } else { precondition(p.balances.isEmpty && balances == oldBalance) }
                if let expected = s.expect { precondition(balances == expected) }
            } catch let e as SharedLedgerCommandError { precondition(e.rawValue == s.error && balances == oldBalance) }
        }
        precondition(rows["txn"] == nil && balances["cash"] == 8100 && balances["bank"] == 2500)
        print("PASS: \(fixture.steps.count) shared synthetic command steps")
    }
}
