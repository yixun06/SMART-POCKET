import Foundation
@main struct NativeJournalProof {
    static func main() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("sp-journal-proof-"+UUID().uuidString,isDirectory:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let journal=LiveGatewayJournal(url:dir.appendingPathComponent("journal.json"),owner:"fixture-owner")
        let owner="fixture-owner",id="fixture-command"
        func envelope(_ amount:Int64)throws->GatewayEnvelope {
            try .ledger(.init(owner:owner,operation:id,transaction:"fixture-row",expected:nil,desired:.init(kind:"expense",amount:amount,account:"fixture-cash",target:nil,category:"fixture-food",eventMillis:1000,note:"synthetic fixture",allocations:[:])))
        }
        func mustFail(_ f:()throws->Void){do{try f();preconditionFailure("Expected failure")}catch{}}
        let command=try envelope(1250)
        precondition(command.isValid)
        mustFail{try journal.stage(command,actor:"foreign")}
        try journal.stage(command,actor:owner)
        let prepared=try journal.list(actor:owner);precondition(prepared.count==1&&prepared[0].state == .prepared)
        try journal.mark(id,state:.unknown,actor:owner)
        let reopened=LiveGatewayJournal(url:journal.url,owner:owner)
        let unknown=try reopened.list(actor:owner);precondition(unknown[0].state == .unknown&&unknown[0].envelope == command)
        mustFail{try reopened.discardTerminal(id,actor:owner)}
        mustFail{try reopened.stage(envelope(2000),actor:owner)}
        try reopened.stage(command,actor:owner)
        let retry=try reopened.list(actor:owner);precondition(retry.count==1&&retry[0].envelope.body==command.body)
        mustFail{_ = try LiveGatewayJournal(url:journal.url,owner:"foreign").list(actor:"foreign")}
        let read=try GatewayEnvelope(route:.backupPreview,owner:owner,operation:"read",fields:["owner":owner,"operation":"read"])
        mustFail{try reopened.stage(read,actor:owner)}
        mustFail{_ = try GatewayEnvelope(route:.budget,owner:owner,operation:"wrong",fields:["owner":owner,"operation":"wrong","amount":1])}
        try reopened.mark(id,state:.confirmed,actor:owner)
        mustFail{try reopened.stage(command,actor:owner)}
        try reopened.discardTerminal(id,actor:owner)
        let done=try reopened.list(actor:owner);precondition(done.isEmpty)
        print("PASS: native command journal survives relaunch, exact payload, unauthorized owner, unknown cannot discard, no read-only write, terminal status dismissal only")
    }
}
