import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum GatewayOutcome: String { case accepted, replay, rejected, unknown, blocked }
struct GatewayResult: Equatable {
    let outcome: GatewayOutcome
    let reason: String
    var response: Data? = nil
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
    // No production URL or caller-provided hostname; demo target is allowlisted.
    private let endpoint = GatewayEndpoint.demoLoopback

    func submit(_ cmd: SharedLedgerCommand, onlineVerified: Bool, userConfirmed: Bool) async -> GatewayResult {
        guard onlineVerified,userConfirmed else { return .init(outcome:.blocked,reason:"reviewOnline") }
        guard cmd.expected != nil || cmd.desired != nil,
              SharedLedgerCommand.validID(cmd.transaction),
              let envelope=try? GatewayEnvelope.ledger(cmd) else {return .init(outcome:.blocked,reason:"invalidCommand")}
        return await submit(envelope,onlineVerified:onlineVerified,userConfirmed:userConfirmed)
    }

    func submit(_ envelope: GatewayEnvelope, onlineVerified: Bool, userConfirmed: Bool) async -> GatewayResult {
        guard onlineVerified, userConfirmed, envelope.isValid, let original = identity(), original.uid == envelope.owner else {
            return .init(outcome: .blocked, reason: "reviewOnlineOrOwner")
        }
        let body = envelope.body
        let lease: GatewayToken?
        do { lease=try await verifiedToken() }
        catch { return .init(outcome:.blocked,reason:"authUnavailable") }
        guard let lease,!lease.value.isEmpty,lease.identity==original,identity()==original else {
            return .init(outcome:.blocked,reason:"sessionChanged")
        }
        var request=URLRequest(url:endpoint.url(for: envelope.route),timeoutInterval:15)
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
            guard payload.count <= 1_000_000, let response=response as? HTTPURLResponse,
                  let json=try JSONSerialization.jsonObject(with:payload) as? [String:Any] else {
                return .init(outcome:.unknown,reason:"checkReceipt")
            }
            if response.statusCode==200,let result=json["result"] as? [String:Any],let replay=result["replay"] as? Bool {
                return .init(outcome:replay ? .replay : .accepted,reason:"serverConfirmed",response: try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]))
            }
            if response.statusCode == 200, envelope.route.readOnly, let result = json["result"] as? [String:Any],
               let bytes = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) {
                return .init(outcome: .accepted, reason: "serverConfirmed", response: bytes)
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