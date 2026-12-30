#if SMART_POCKET_SHARED_GATEWAY_EMULATOR && canImport(FirebaseAuth) && canImport(FirebaseCore)
import FirebaseAuth
import FirebaseCore
/// Demo-only adapter for the installed SDK; no real app or cloud path is linked.
@MainActor func syntheticFirebaseGatewayClient(auth: Auth, generation: @escaping () -> String) throws -> SharedGatewayClient {
    guard auth.app?.options.projectID == "demo-smart-pocket" else { throw SharedLedgerCommandError.ownerMismatch }
    func current() -> GatewayIdentity? {
        auth.currentUser.map { GatewayIdentity(uid:$0.uid,generation:generation()) }
    }
    return SharedGatewayClient(identity:current,verifiedToken:{
        guard let before=current(),let user=auth.currentUser else { return nil }
        let value=try await user.getIDToken()
        guard current()==before else { return nil }
        return .init(identity:before,value:value)
    })
}
#endif