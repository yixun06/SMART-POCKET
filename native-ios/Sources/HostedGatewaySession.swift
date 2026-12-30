#if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
import Foundation
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import FirebaseAppCheck
import DeviceCheck

// Only a signed app using the explicitly reviewed production App Attest
// entitlement may obtain hosted command authorization. No debug provider or
// DeviceCheck fallback is silently enabled.
final class HostedAppAttestProviderFactory:NSObject,AppCheckProviderFactory {
    let approved:HostedGatewayRelease?
    init(approved:HostedGatewayRelease?){self.approved=approved}
    func createProvider(with app:FirebaseApp)->AppCheckProvider? {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let approved,app.options.projectID==approved.projectID,app.options.googleAppID==approved.appID,
              Bundle.main.bundleIdentifier==approved.bundleID else{return nil}
        #if DEBUG && SMART_POCKET_NATIVE_DO_UAT_ONLY && SMART_POCKET_DO_UAT_DEBUG_APP_CHECK
        // Isolated synthetic test only. The official SDK generates a device-local
        // debug token; it must be explicitly registered for this exact UAT app.
        // No token is stored in project source, bundled plist or build arguments.
        // The isolated Worker still verifies real Firebase Auth and AppCheck JWTs.
        guard NativeDOUATPolicy.allowsRelease(project:approved.projectID,app:approved.appID,bundle:approved.bundleID,
                                             origin:approved.workerOrigin,release:approved.releaseID) else{return nil}
        return AppCheckDebugProvider(app:app)
        #else
        guard DCAppAttestService.shared.isSupported else{return nil}
        return AppAttestProvider(app:app)
        #endif
        #endif
    }
}

extension HostedGatewayRelease {
    static func approved(options:FirebaseOptions)->Self? {
        #if targetEnvironment(simulator)
        return nil
        #else
        guard let url=Bundle.main.url(forResource:"HostedLedgerGateway",withExtension:"plist"),
              let bytes=try? Data(contentsOf:url) else{return nil}
        return load(bytes,sdkProject:options.projectID,sdkAppID:options.googleAppID,actualBundleID:Bundle.main.bundleIdentifier)
        #endif
    }
}

/// This adapter never signs in an account, changes its mode, writes Firestore,
/// records tokens, or enables a deployed route. It only leases fresh evidence
/// for the already verified owner and current session generation.
@MainActor final class HostedGatewaySession {
    let release:HostedGatewayRelease
    let auth:Auth
    let firestore:Firestore
    let expectedUID:String
    let expectedGoogleUID:String
    let currentReadIdentity:()->GatewayIdentity?
    init(release:HostedGatewayRelease,auth:Auth,firestore:Firestore,expectedUID:String,expectedGoogleUID:String,currentReadIdentity:@escaping()->GatewayIdentity?){
        self.release=release;self.auth=auth;self.firestore=firestore;self.expectedUID=expectedUID
        self.expectedGoogleUID=expectedGoogleUID;self.currentReadIdentity=currentReadIdentity
    }
    func identity()->GatewayIdentity? {
        guard let current=currentReadIdentity(),current.uid==expectedUID,
              let app=auth.app,app.options.projectID==release.projectID,app.options.googleAppID==release.appID,
              Bundle.main.bundleIdentifier==release.bundleID,
              let user=auth.currentUser,!user.isAnonymous,user.uid==expectedUID,
              user.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==expectedGoogleUID})
        else{return nil}
        return current
    }
    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    func doReader()->DOHostedReadClient{
        .init(release:release,identity:{[weak self] in self?.identity()},verifiedToken:{[weak self] in try await self?.token()})
    }
    func doState()async->DOReadState?{await doReader().state()}
    #endif
    func access()async->GatewayReviewAuthority? {
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        guard let state=await doState() else{return nil}
        return .init(epoch:state.authorityEpoch,hostedBinding:release.binding(mode:state.mode))
        #else
        guard let before=identity() else{return nil}
        do {
            let authority=try await firestore.collection("ledger_authority").document(before.uid).getDocument(source:.server)
            guard identity()==before,authority.exists,!authority.metadata.isFromCache,!authority.metadata.hasPendingWrites,
                  let control=authority.data(),let epoch=GatewayAuthority.gatewayEpoch(control) else{return nil}
            let root=try await firestore.collection("users").document(before.uid).getDocument(source:.server)
            guard identity()==before,root.exists,!root.metadata.isFromCache,!root.metadata.hasPendingWrites,
                  let profile=root.data() else{return nil}
            return .verified(epoch:epoch,hostedRelease:release,profile:profile)
        } catch{return nil}
        #endif
    }
    func token()async throws->GatewayToken? {
        guard let before=identity(),let user=auth.currentUser,let app=auth.app,
              let check=AppCheck.appCheck(app:app) else{return nil}
        let authToken=try await user.getIDToken()
        guard identity()==before,!authToken.isEmpty else{return nil}
        let attested=try await check.token(forcingRefresh:false)
        guard identity()==before,!attested.token.isEmpty,attested.expirationDate>Date() else{return nil}
        return .init(identity:before,value:authToken,appCheck:attested.token)
    }
}
#endif
