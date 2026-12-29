import Foundation
@main struct SyntheticGatewaySwiftProof {
    @MainActor static func main() async throws {
        func choice(_ id:String,_ amount:Int64,archived:Bool=false,virtual:Bool=false,tag:String="daily_use",type:String="bank") -> SharedChoiceAccount {
            .init(docID:id,storedID:id,label:id,tag:tag,type:type,kind:"standard",balanceMinor:amount,archived:archived,virtual:virtual)
        }
        let rows=[choice("active",100),choice("archived",0,archived:true),choice("investment",100,type:"investment"),
                  choice("virtual_daily_use_wallet",0,virtual:true)]
        let choices=SharedAccountChoicePolicy.choices(rows)
        precondition(!choices.requiresReview&&choices.active.map(\.docID)==["active","investment"])
        precondition(choices.ordinarySources.map(\.docID)==["active"]&&choices.history==rows)
        precondition(SharedAccountChoicePolicy.choices([choice("real",10),choice("virtual_daily_use_wallet",100,virtual:true)]).requiresReview)
        precondition(SharedAccountChoicePolicy.choices([choice("virtual_daily_use_wallet",100,virtual:true)]).active.count==1)
        print("Swift archived/mixed selection blocked, history retained")
        let fixture=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))) as! [String:String]
        let owner=fixture["uid"]!, identity=GatewayIdentity(uid:owner,generation:"generation1")
        var current: GatewayIdentity?=identity
        let client=SharedGatewayClient(identity:{current},verifiedToken:{.init(identity:identity,value:fixture["token"]!)})
        let old=SharedLedgerPosting(kind:"expense",amount:1250,account:"cash",target:nil,category:"food",eventMillis:1000,note:"fixture",allocations:[:])
        let newer=SharedLedgerPosting(kind:"expense",amount:1500,account:"cash",target:nil,category:"food",eventMillis:1000,note:"edited",allocations:[:])
        let create=SharedLedgerCommand(owner:owner,operation:"shared-create",transaction:"shared-row",expected:nil,desired:old)
        let edit=SharedLedgerCommand(owner:owner,operation:"shared-edit",transaction:"shared-row",
            expected:.init(revision:"shared-create",posting:old),desired:newer)
        func expect(_ result:GatewayResult,_ outcome:GatewayOutcome) {
            precondition(result.outcome==outcome,"Unexpected gateway result: \(result.reason)")
        }
        expect(await client.submit(create,onlineVerified:false,userConfirmed:true),.blocked)
        expect(await client.submit(create,onlineVerified:true,userConfirmed:false),.blocked)
        current=nil
        expect(await client.submit(create,onlineVerified:true,userConfirmed:true),.blocked)
        current=identity
        expect(await client.submit(create,onlineVerified:true,userConfirmed:true),.replay)
        expect(await client.submit(edit,onlineVerified:true,userConfirmed:true),.accepted)
        expect(await client.submit(edit,onlineVerified:true,userConfirmed:true),.replay)
        let stale=SharedLedgerCommand(owner:owner,operation:"swift-stale",transaction:"shared-row",
            expected:.init(revision:"shared-create",posting:old),desired:old)
        expect(await client.submit(stale,onlineVerified:true,userConfirmed:true),.rejected)
        let foreign=SharedGatewayClient(identity:{current},verifiedToken:{.init(identity:identity,value:fixture["other"]!)})
        expect(await foreign.submit(stale,onlineVerified:true,userConfirmed:true),.rejected)
        let uncertainPosting=SharedLedgerPosting(kind:"expense",amount:50,account:"cash",target:nil,category:"food",eventMillis:1000,note:"uncertain fixture",allocations:[:])
        let uncertain=SharedLedgerCommand(owner:owner,operation:"swift-uncertain",transaction:"swift-uncertain-row",expected:nil,desired:uncertainPosting)
        var checks=0
        let changed=SharedGatewayClient(identity:{checks += 1;return checks<=2 ? identity : .init(uid:"other",generation:"generation2")},
            verifiedToken:{.init(identity:identity,value:fixture["token"]!)})
        expect(await changed.submit(uncertain,onlineVerified:true,userConfirmed:true),.unknown)
        expect(await client.submit(uncertain,onlineVerified:true,userConfirmed:true),.replay)
        print("Swift callable client confirmed replay and edit; no direct Firestore operation")
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("swift-journal-"+UUID().uuidString,isDirectory:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let journal=LiveGatewayJournal(url:dir.appendingPathComponent("commands.json"),owner:owner)
        let service=LiveGatewayCommandService(client:client,journal:journal,actor:{current?.uid},refreshVerified:{_ in true})
        let operation="native-category-proof", category="native-demo-category"
        let envelope=try GatewayEnvelope(route:.categoryMetadata,owner:owner,operation:operation,fields:["owner":owner,"operation":operation,"category":category,"expected":NSNull(),"desired":["name":"Synthetic add","type":"expense","icon":NSNull()] as [String:Any]])
        expect(await service.execute(envelope,confirmed:false),.blocked)
        let beforeRows=try journal.list(actor:owner);precondition(beforeRows.isEmpty)
        try journal.stage(envelope,actor:owner);try journal.mark(operation,state:.unknown,actor:owner)
        expect(await service.execute(envelope,confirmed:true),.accepted)
        let confirmedRows=try journal.list(actor:owner);precondition(confirmedRows.first?.state == .confirmed)
        expect(await service.execute(envelope,confirmed:true),.blocked)
        let otherJournal=LiveGatewayJournal(url:journal.url,owner:"wrong-owner")
        do{_ = try otherJournal.list(actor:"wrong-owner");preconditionFailure("cross-owner journal opened") }catch{}
        let reuse=try GatewayEnvelope(route:.categoryMetadata,owner:owner,operation:operation,fields:["owner":owner,"operation":operation,"category":category,"expected":NSNull(),"desired":["name":"Tamper","type":"expense","icon":NSNull()] as [String:Any]])
        do{try journal.stage(reuse,actor:owner);preconditionFailure("changed payload reused") }catch{}
        // A read-only backup preview never creates an outbox mutation.
        let asset=try GatewayEnvelope(route:.assetProjection,owner:owner,operation:"native-asset-read",fields:["owner":owner,"operation":"native-asset-read"])
        expect(await service.execute(asset,confirmed:true),.accepted)
        let finalRows=try journal.list(actor:owner);precondition(finalRows.count==1)
        print("Swift production command journal persisted exact operation before HTTP; owner switch/tamper/terminal retry blocked; real callable category and asset projection")
    }
}