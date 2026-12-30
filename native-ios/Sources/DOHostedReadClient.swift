import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Pure representation of the coordinated DO read protocol. UI app mode
/// and storage classification are separate; no inferred mode/defaults.
struct DOReadState:Equatable {
    let owner:String
    let authorityEpoch:Int64
    let snapshotRevision:Int64
    let mode:HostedLedgerMode
    let storageMode:String
    static func parse(_ value:[String:Any],owner:String)->Self? {
        guard Set(value.keys)==["owner","authorityEpoch","phase","mode","appMode","snapshotRevision"],
              value["owner"] as? String==owner,value["phase"] as? String=="gateway",
              let epoch=GatewayAuthority.positive(value["authorityEpoch"]),
              let revision=GatewayAuthority.positive(value["snapshotRevision"]),
              let appMode=value["appMode"] as? String,let mode=HostedLedgerMode(rawValue:appMode),
              let storage=value["mode"] as? String,["detailed","reviewedStandalone"].contains(storage),
              storage != "reviewedStandalone" || mode == .lazy else{return nil}
        return .init(owner:owner,authorityEpoch:epoch,snapshotRevision:revision,mode:mode,storageMode:storage)
    }
}

struct DOReadPage {
    let rows:[FlutterReadRow]
    let nextAfter:String?
    private static func validID(_ id:String)->Bool {!id.isEmpty && id.utf8.count<=512 && !id.contains("/") && id != "." && id != ".."}
    /// Timestamp tagged envelope matches exact backend milliseconds plus
    /// fraction nanoseconds. Never round legacy financial data.
    static func parseValue(_ value:Any,timestamp:(Int64,Int32)->Any,depth:Int=0)->Any? {
        guard depth<=24 else{return nil}
        if let map=value as? [String:Any] {
            if map["__ts"] != nil || map["__ns"] != nil {
                guard Set(map.keys)==["__ts","__ns"],let ms=GatewayAuthority.nonnegative(map["__ts"]),
                      let ns=GatewayAuthority.nonnegative(map["__ns"]),ns<1_000_000_000,
                      ms%1000==ns/1_000_000,ms/1000<=253_402_300_799 else{return nil}
                return timestamp(ms/1000,Int32(ns))
            }
            var out:[String:Any]=[:]
            for (k,v) in map {guard let parsed=parseValue(v,timestamp:timestamp,depth:depth+1) else{return nil};out[k]=parsed}
            return out
        }
        if let arr=value as? [Any] {
            var out:[Any]=[];for v in arr{guard let item=parseValue(v,timestamp:timestamp,depth:depth+1) else{return nil};out.append(item)}
            return out
        }
        if value is NSNull || value is String{return value}
        if let number=value as? NSNumber,number.doubleValue.isFinite{return number}
        return nil
    }
    static func parse(_ value:[String:Any],state:DOReadState,collection:FlutterReadCollection,after:String?,limit:Int,timestamp:(Int64,Int32)->Any)->Self? {
        guard (1...100).contains(limit),Set(value.keys)==["collection","rows","nextAfter","authorityEpoch","snapshotRevision"],
              value["collection"] as? String==collection.rawValue,GatewayAuthority.positive(value["authorityEpoch"])==state.authorityEpoch,
              GatewayAuthority.positive(value["snapshotRevision"])==state.snapshotRevision,
              let raw=value["rows"] as? [[String:Any]],raw.count<=limit else{return nil}
        var rows:[FlutterReadRow]=[],prior=after
        for item in raw {
            guard Set(item.keys)==["id","data"],let id=item["id"] as? String,validID(id),
                  prior==nil || prior!.utf8.lexicographicallyPrecedes(id.utf8),
                  let data=item["data"] as? [String:Any],
                  let mapped=parseValue(data,timestamp:timestamp) as? [String:Any],
                  let row=FlutterReadRow(uid:state.owner,collection:collection,documentID:id,fields:mapped) else{return nil}
            rows.append(row);prior=id
        }
        let next:String?
        if value["nextAfter"] is NSNull{next=nil}
        else {guard let cursor=value["nextAfter"] as? String,raw.count==limit,cursor==rows.last?.key.documentID else{return nil};next=cursor}
        return .init(rows:rows,nextAfter:next)
    }
}

#if SMART_POCKET_DO_AUTHORITY_CANDIDATE
/// Separate exact authenticated read surface, never a generic URL or
/// Firebase fallback. Read-only and no journal writes for these endpoints.
@MainActor struct DOHostedReadClient {
    let release:HostedGatewayRelease
    let identity:()->GatewayIdentity?
    let verifiedToken:() async throws->GatewayToken?
    #if SMART_POCKET_DO_E2E_TEST && os(Linux)
    var syntheticExchange:((URLRequest) async throws -> (Data,URLResponse))?=nil
    #endif
    private final class NoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){completionHandler(nil)}
    }
    private enum Route:String {case state="readLedgerState",page="readLedgerPage",profile="readLedgerProfile"}
    private func read(_ route:Route,body:[String:Any])async-> [String:Any]? {
        guard let original=identity(),body["owner"] as? String==original.uid,
              HostedGatewayRelease.validOrigin(release.workerOrigin),
              let url=URL(string:release.workerOrigin+"/v1/"+route.rawValue),
              let bytes=try? JSONSerialization.data(withJSONObject:["data":body],options:[.sortedKeys]) else{return nil}
        do{
            guard let token=try await verifiedToken(),token.identity==original,identity()==original,
                  GatewayWireProtocol.validBearer(token.value,hosted:true),let appCheck=token.appCheck,
                  GatewayWireProtocol.validBearer(appCheck,hosted:true) else{return nil}
            var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
            request.httpMethod="POST";request.httpBody=bytes
            request.setValue("Bearer "+token.value,forHTTPHeaderField:"Authorization")
            request.setValue(appCheck,forHTTPHeaderField:"X-Firebase-AppCheck")
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            let config=URLSessionConfiguration.ephemeral;config.httpShouldSetCookies=false;config.urlCache=nil;config.urlCredentialStorage=nil;config.httpCookieStorage=nil
            let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
            defer{session.finishTasksAndInvalidate()}
            let payload:Data,response:URLResponse
            #if SMART_POCKET_DO_E2E_TEST && os(Linux)
            if let syntheticExchange {(payload,response)=try await syntheticExchange(request)}else{(payload,response)=try await session.data(for:request)}
            #else
            (payload,response)=try await session.data(for:request)
            #endif
            guard identity()==original,let http=response as? HTTPURLResponse else{return nil}
            let decoded=GatewayWireProtocol.decode(payload,response:http,expectedURL:url,readOnly:true,hosted:true)
            guard decoded.outcome == .accepted,let data=decoded.response else{return nil}
            return (try JSONSerialization.jsonObject(with:data)) as? [String:Any]
        }catch{return nil}
    }
    func state()async->DOReadState? {
        guard let owner=identity()?.uid,let body=await read(.state,body:["owner":owner]) else{return nil}
        return DOReadState.parse(body,owner:owner)
    }
    func profile(state:DOReadState)async->[String:Any]?{
        guard identity()?.uid==state.owner,
              let body=await read(.profile,body:["owner":state.owner,"authorityEpoch":state.authorityEpoch,"expectedSnapshotRevision":state.snapshotRevision]),
              Set(body.keys)==["owner","data","authorityEpoch","snapshotRevision"],body["owner"] as? String==state.owner,
              GatewayAuthority.positive(body["authorityEpoch"])==state.authorityEpoch,GatewayAuthority.positive(body["snapshotRevision"])==state.snapshotRevision,
              let profile=body["data"] as? [String:Any],HostedLedgerMode.fromVerifiedProfile(profile)==state.mode else{return nil}
        return profile
    }
    // Bounded owner-only receipt page. Reconciliation of old journal rows
    // remains explicit; no implicit retry/deletion or whole-ledger scan.
    func receiptPage(state:DOReadState,after:String?=nil,limit:Int=100)async->[[String:Any]]?{
        guard identity()?.uid==state.owner,(1...100).contains(limit),
              let body=await read(.page,body:["owner":state.owner,"collection":"ledger_command_receipts","after":after.map{$0 as Any} ?? NSNull(),"limit":limit,"authorityEpoch":state.authorityEpoch,"expectedSnapshotRevision":state.snapshotRevision]),
              Set(body.keys)==["collection","rows","nextAfter","authorityEpoch","snapshotRevision"],body["collection"] as? String=="ledger_command_receipts",
              GatewayAuthority.positive(body["authorityEpoch"])==state.authorityEpoch,GatewayAuthority.positive(body["snapshotRevision"])==state.snapshotRevision,
              let rows=body["rows"] as? [[String:Any]],rows.count<=limit else{return nil}
        var prior=after
        for row in rows{
            guard Set(row.keys)==["id","data"],let id=row["id"] as? String,SharedLedgerCommand.validID(id),
                  prior==nil || prior!.utf8.lexicographicallyPrecedes(id.utf8),
                  let data=row["data"] as? [String:Any],data["owner"] as? String==state.owner else{return nil}
            prior=id
        }
        if !(body["nextAfter"] is NSNull){guard rows.count==limit,let cursor=body["nextAfter"] as? String,cursor==prior else{return nil}}
        return rows
    }
    func page(state:DOReadState,collection:FlutterReadCollection,after:String?,limit:Int,timestamp:(Int64,Int32)->Any)async->DOReadPage?{
        guard identity()?.uid==state.owner,(1...100).contains(limit),
              let body=await read(.page,body:["owner":state.owner,"collection":collection.rawValue,"after":after.map{$0 as Any} ?? NSNull(),"limit":limit,"authorityEpoch":state.authorityEpoch,"expectedSnapshotRevision":state.snapshotRevision]) else{return nil}
        return DOReadPage.parse(body,state:state,collection:collection,after:after,limit:limit,timestamp:timestamp)
    }
}
#endif
