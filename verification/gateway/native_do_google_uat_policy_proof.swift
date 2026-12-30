import Foundation

@main struct NativeDOUATPolicyProof {
    static func main() {
        let fakeBundle="XTL-AAAA000000.com.yixun.smartpocket.douatpreview"
        let fakeOrigin="https://fixture.example.invalid"
        precondition(NativeDOUATPolicy.digest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        precondition(!NativeDOUATPolicy.allowsFirebase(project:"smart-pocket-a58e0",app:NativeDOUATPolicy.appID,bundle:fakeBundle))
        precondition(!NativeDOUATPolicy.allowsFirebase(project:NativeDOUATPolicy.projectID,app:"fixture-app",bundle:fakeBundle))
        precondition(!NativeDOUATPolicy.allowsFirebase(project:NativeDOUATPolicy.projectID,app:NativeDOUATPolicy.appID,bundle:fakeBundle))
        precondition(!NativeDOUATPolicy.allowsFirebase(project:NativeDOUATPolicy.projectID,app:NativeDOUATPolicy.appID,bundle:"com.yixun.smartpocket.nativepreview"))
        precondition(!NativeDOUATPolicy.allowsRelease(project:NativeDOUATPolicy.projectID,app:NativeDOUATPolicy.appID,bundle:fakeBundle,origin:fakeOrigin,release:NativeDOUATPolicy.releaseID))
        // UAT target must never accept the generic DO release test fixture.
        let wrong:[String:Any]=["Schema":1,"Enabled":true,"Contract":"ledger-authority-do-v1","ProjectID":NativeDOUATPolicy.projectID,"WorkerOrigin":fakeOrigin,"FirebaseAppID":NativeDOUATPolicy.appID,"BundleID":fakeBundle,"ReleaseID":NativeDOUATPolicy.releaseID]
        let bytes=try! PropertyListSerialization.data(fromPropertyList:wrong,format:.xml,options:0)
        precondition(HostedGatewayRelease.load(bytes,sdkProject:NativeDOUATPolicy.projectID,sdkAppID:NativeDOUATPolicy.appID,actualBundleID:fakeBundle)==nil)
        print("PASS exact isolated UAT pin; wrong project/app/bundle/origin refused; no network or credential")
    }
}
