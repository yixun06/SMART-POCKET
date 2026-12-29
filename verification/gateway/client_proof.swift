import Foundation
@main struct SyntheticGatewaySwiftProof {
    static func main() async throws {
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
    }
}