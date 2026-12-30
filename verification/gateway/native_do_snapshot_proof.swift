import Foundation
@main struct DOSnapshotProof {
    @MainActor static func main()throws{
        let raw:[String:Any]=["owner":"fixture-owner","authorityEpoch":4,"phase":"gateway","mode":"detailed","appMode":"lazy","snapshotRevision":11]
        let state=DOReadState.parse(raw,owner:"fixture-owner")!
        precondition(state.mode == .lazy && state.storageMode=="detailed")
        for bad:[String:Any] in [["owner":"foreign"],["authorityEpoch":true],["phase":"frozen"],["appMode":"bad"],["snapshotRevision":0],["snapshotRevision":true],["snapshotRevision":9007199254740992]]{
            var changed=raw;for(k,v) in bad{changed[k]=v};precondition(DOReadState.parse(changed,owner:"fixture-owner")==nil)
        }
        var missing=raw;missing.removeValue(forKey:"appMode");precondition(DOReadState.parse(missing,owner:"fixture-owner")==nil)
        func row(_ i:Int,owner:String="fixture-owner")->[String:Any]{["id":String(format:"tx-%04d",i),"data":["user_id":owner,"amount":1.25,"datetime":["__ts":1798510000123,"__ns":123456789],"command_revision":"revision"]]}
        func parse(_ rows:[[String:Any]],after:String?=nil,next:String?=nil,revision:Int=11)->DOReadPage?{
            DOReadPage.parse(["collection":"transactions","rows":rows,"nextAfter":next.map{$0 as Any} ?? NSNull(),"authorityEpoch":4,"snapshotRevision":revision],state:state,collection:.transactions,after:after,limit:100,timestamp:{["seconds":$0,"nanoseconds":Int64($1)]})
        }
        let rows=(0..<100).map{row($0)}
        let page=parse(rows,next:"tx-0099")!
        precondition(page.rows.count==100 && page.nextAfter=="tx-0099")
        let ts=page.rows[0].fields["datetime"] as! [String:Int64]
        precondition(ts["seconds"]==1798510000 && ts["nanoseconds"]==123456789)
        precondition(parse(rows,next:"wrong")==nil && parse(rows,next:"tx-0099",revision:12)==nil)
        precondition(parse([row(1),row(1)])==nil && parse([row(1),row(0)])==nil && parse([row(1,owner:"foreign")])==nil)
        precondition(parse([row(0)],after:"tx-0099")==nil)
        precondition(DOReadPage.parseValue(["__ts":1798510000123,"__ns":100],timestamp:{_,_ in ""})==nil)
        var pager=FlutterHistoryPager();let first=pager.start(owner:state.owner)!
        pager.acceptDO(first,currentOwner:state.owner,page:page);precondition(pager.actionsPermitted && pager.hasNext)
        let second=pager.navigate(next:true)!;precondition(second.after=="tx-0099")
        pager.acceptDO(first,currentOwner:state.owner,page:page);precondition(pager.request==second && !pager.actionsPermitted)
        let final=parse([row(100)],after:"tx-0099")!;pager.acceptDO(second,currentOwner:state.owner,page:final)
        precondition(pager.actionsPermitted && !pager.hasNext && pager.hasPrevious)
        pager.acceptDO(second,currentOwner:"foreign",page:final);precondition(!pager.actionsPermitted && pager.rows.isEmpty)
        let cfg:[String:Any]=["Schema":1,"Enabled":true,"Contract":"ledger-authority-do-v1","ProjectID":"fixture-project","WorkerOrigin":"https://fixture.example.invalid","FirebaseAppID":"fixture-app","BundleID":"fixture.bundle","ReleaseID":"fixture-release"]
        func release(_ config:[String:Any])->HostedGatewayRelease?{let bytes=try! PropertyListSerialization.data(fromPropertyList:config,format:.xml,options:0);return HostedGatewayRelease.load(bytes,sdkProject:"fixture-project",sdkAppID:"fixture-app",actualBundleID:"fixture.bundle")}
        let new=release(cfg)!;var old=cfg;old["Contract"]="ledger-authority-worker-v1";precondition(release(old)==nil)
        let prior=try JSONDecoder().decode(HostedLedgerBinding.self,from:Data("{\"projectID\":\"fixture-project\",\"appID\":\"fixture-app\",\"releaseID\":\"fixture-release\",\"mode\":\"lazy\",\"workerOrigin\":\"https://fixture.example.invalid\",\"contract\":\"ledger-authority-worker-v1\"}".utf8))
        precondition(prior.permits(route:"submitBudgetCommand",body:[:]) && prior != new.binding(mode:.lazy))
        print("PASS DO owner/epoch/UI mode/storage mode/snapshot revision, precise timestamp, stale/foreign/duplicate rows, exact cursor/page navigation, old Worker binding not adopted; no network.")
    }
}
