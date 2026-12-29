import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum GatewayOutcome: String { case accepted, replay, rejected, unknown, blocked }
struct GatewayResult: Equatable {
    let outcome: GatewayOutcome
    let reason: String
}
struct GatewayIdentity: Equatable {
    let uid: String
    let generation: String
}
struct GatewayToken {
    let identity: GatewayIdentity
    let value: String
}
private final class DenyGatewayRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
/// Emulator-only callable transport; never writes Firestore or the local ledger.
/// Unknown outcome keeps the same operation ID for explicit receipt verification.
struct SharedGatewayClient {
    let identity: () -> GatewayIdentity?
    let verifiedToken: () async throws -> GatewayToken?
    private static let endpoint = URL(string:"http://127.0.0.1:5001/demo-smart-pocket/us-central1/submitLedgerCommand")!
    private func posting(_ p: SharedLedgerPosting?) -> Any {
        guard let p else { return NSNull() }
        let target: Any = p.target.map { $0 as Any } ?? NSNull()
        return ["kind":p.kind,"amount":p.amount,"account":p.account,"target":target,
                "category":p.category,"eventMillis":p.eventMillis,"note":p.note,"allocations":p.allocations] as [String:Any]
    }
    func submit(_ cmd: SharedLedgerCommand, onlineVerified: Bool, userConfirmed: Bool) async -> GatewayResult {
        guard onlineVerified,userConfirmed else { return .init(outcome:.blocked,reason:"reviewOnline") }
        guard let original=identity(), original.uid==cmd.owner, SharedLedgerCommand.validID(cmd.owner),
              SharedLedgerCommand.validID(cmd.operation),SharedLedgerCommand.validID(cmd.transaction),
              cmd.expected != nil || cmd.desired != nil else { return .init(outcome:.blocked,reason:"ownerOrCommand") }
        do { _ = try cmd.expected?.posting.effect(); _ = try cmd.desired?.effect() }
        catch { return .init(outcome:.blocked,reason:"invalidCommand") }
        let expected: Any
        if let record=cmd.expected { expected=["revision":record.revision,"posting":posting(record.posting)] }
        else { expected=NSNull() }
        let data: [String:Any]=["owner":cmd.owner,"operation":cmd.operation,"transaction":cmd.transaction,
                               "expected":expected,"desired":posting(cmd.desired)]
        guard let body=try? JSONSerialization.data(withJSONObject:["data":data]) else {
            return .init(outcome:.blocked,reason:"invalidCommand")
        }
        let lease: GatewayToken?
        do { lease=try await verifiedToken() }
        catch { return .init(outcome:.blocked,reason:"authUnavailable") }
        guard let lease,!lease.value.isEmpty,lease.identity==original,identity()==original else {
            return .init(outcome:.blocked,reason:"sessionChanged")
        }
        var request=URLRequest(url:Self.endpoint,timeoutInterval:15)
        request.httpMethod="POST";request.httpBody=body
        request.setValue("Bearer \(lease.value)",forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=15;config.timeoutIntervalForResource=30;config.httpShouldSetCookies=false
        let session=URLSession(configuration:config,delegate:DenyGatewayRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (payload,response)=try await session.data(for:request)
            guard identity()==original else { return .init(outcome:.unknown,reason:"sessionChanged") }
            guard let response=response as? HTTPURLResponse,
                  let json=try JSONSerialization.jsonObject(with:payload) as? [String:Any] else {
                return .init(outcome:.unknown,reason:"checkReceipt")
            }
            if response.statusCode==200,let result=json["result"] as? [String:Any],let replay=result["replay"] as? Bool {
                return .init(outcome:replay ? .replay : .accepted,reason:"serverConfirmed")
            }
            if let error=json["error"] as? [String:Any],let code=error["status"] as? String {
                switch code {
                case "FAILED_PRECONDITION": return .init(outcome:.rejected,reason:"refreshAndReview")
                case "INVALID_ARGUMENT": return .init(outcome:.rejected,reason:"invalidCommand")
                case "PERMISSION_DENIED","UNAUTHENTICATED": return .init(outcome:.rejected,reason:"authorization")
                default: break
                }
            }
            return .init(outcome:.unknown,reason:"checkReceipt")
        } catch { return .init(outcome:.unknown,reason:"checkReceipt") }
    }
}