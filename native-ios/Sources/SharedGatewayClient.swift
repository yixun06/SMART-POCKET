import Foundation
import CoreFoundation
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
    let identity:GatewayIdentity
    let value:String
    let appCheck:String?
    init(identity:GatewayIdentity,value:String,appCheck:String?=nil){self.identity=identity;self.value=value;self.appCheck=appCheck}
}
private final class DenyGatewayRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
/// Wire format is shared by the old isolated emulator and approved Worker.
/// These functions are pure/generic to verify exact headers, URL and response
/// behavior without sending a token or contacting a service during tests.
enum GatewayWireProtocol {
    static func validBearer(_ value:String,hosted:Bool)->Bool {
        guard !value.isEmpty,value.utf8.count<=16_384,
              value.utf8.allSatisfy({$0>=33 && $0<=126}) else{return false}
        if hosted {
            // Token shape is not proof of authenticity. Production obtains
            // both tokens from Firebase SDK and Worker must verify signatures.
            return value.range(of:"^[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+$",options:.regularExpression) != nil
        }
        return true
    }
    static func request(_ envelope:GatewayEnvelope,endpoint:GatewayEndpoint,identity:GatewayIdentity,lease:GatewayToken)->URLRequest? {
        guard envelope.isValid,endpoint.accepts(envelope),let url=endpoint.url(for:envelope.route),
              identity.uid==envelope.owner,lease.identity==identity,validBearer(lease.value,hosted:endpoint.isHosted) else{return nil}
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:15)
        if endpoint.isHosted {
            guard let attestation=lease.appCheck,validBearer(attestation,hosted:true) else{return nil}
            request.setValue(attestation,forHTTPHeaderField:"X-Firebase-AppCheck")
        }
        request.httpMethod="POST";request.httpBody=envelope.body
        request.setValue("Bearer "+lease.value,forHTTPHeaderField:"Authorization")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        return request
    }
    static func decode(_ payload:Data,response:HTTPURLResponse,expectedURL:URL,readOnly:Bool,hosted:Bool)->GatewayResult{
        let uncertain=GatewayResult(outcome:.unknown,reason:"checkReceipt")
        let status=response.statusCode
        guard response.url==expectedURL,status<500,(status<300 || status>=400),payload.count<=1_000_000 else{return uncertain}
        if hosted {
            guard let content=response.value(forHTTPHeaderField:"Content-Type"),content.split(separator:";").first?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()=="application/json" else{return uncertain}
        }
        guard let json=(try? JSONSerialization.jsonObject(with:payload)) as? [String:Any] else{return uncertain}
        if status==200,Set(json.keys)==["result"],let result=json["result"] as? [String:Any],
           let bytes=try? JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]) {
            if let raw=result["replay"] {
                guard let n=raw as? NSNumber,CFGetTypeID(n)==CFBooleanGetTypeID() else{return uncertain}
                return .init(outcome:n.boolValue ? .replay:.accepted,reason:"serverConfirmed",response:bytes)
            }
            if readOnly{return .init(outcome:.accepted,reason:"serverConfirmed",response:bytes)}
            return uncertain
        }
        guard Set(json.keys)==["error"],let error=json["error"] as? [String:Any],
              Set(error.keys).isSubset(of:["status","message","details"]),
              let code=error["status"] as? String,let message=error["message"] as? String else{return uncertain}
        switch code {
        case "FAILED_PRECONDITION":
            if hosted || message=="authorityClosedOrStale" || message=="authorityEpochRequired" {
                return .init(outcome:.unknown,reason:"authorityChangedCheckReceipt")
            }
            if status==400 || status==412{return .init(outcome:.rejected,reason:"refreshAndReview")}
        case "INVALID_ARGUMENT":
            if status==400{return .init(outcome:.rejected,reason:"invalidCommand")}
        case "PERMISSION_DENIED":
            if status==403{return .init(outcome:.rejected,reason:"authorization")}
        case "UNAUTHENTICATED":
            if status==401{return .init(outcome:.rejected,reason:"authorization")}
        default: break // conflict, throttling, timeout and other uncertain results
        }
        return uncertain
    }
}

/// Approved Worker or isolated emulator callable transport. No direct Firestore
/// financial write or old Cloud Functions fallback. Unknown keeps the same ID.
@MainActor struct SharedGatewayClient {
    let identity: () -> GatewayIdentity?
    let verifiedToken: () async throws -> GatewayToken?
    // Only the signed, typed release config can select the hosted origin.
    private let endpoint:GatewayEndpoint
    #if SMART_POCKET_WORKER_E2E_TEST && os(Linux)
    // Linux-only test binary injection. Never compiled into any Apple target.
    private let syntheticExchange:((URLRequest) async throws -> (Data,URLResponse))?
    #endif
    init(identity:@escaping()->GatewayIdentity?,verifiedToken:@escaping() async throws->GatewayToken?,endpoint:GatewayEndpoint = .demoLoopback){
        self.identity=identity;self.verifiedToken=verifiedToken;self.endpoint=endpoint
        #if SMART_POCKET_WORKER_E2E_TEST && os(Linux)
        self.syntheticExchange=nil
        #endif
    }
    #if SMART_POCKET_WORKER_E2E_TEST && os(Linux)
    init(identity:@escaping()->GatewayIdentity?,verifiedToken:@escaping() async throws->GatewayToken?,endpoint:GatewayEndpoint,syntheticExchange:@escaping(URLRequest) async throws -> (Data,URLResponse)){
        self.identity=identity;self.verifiedToken=verifiedToken;self.endpoint=endpoint;self.syntheticExchange=syntheticExchange
    }
    #endif

    func submit(_ cmd: SharedLedgerCommand, authorityEpoch:Int64, onlineVerified: Bool, userConfirmed: Bool) async -> GatewayResult {
        guard onlineVerified,userConfirmed else { return .init(outcome:.blocked,reason:"reviewOnline") }
        guard cmd.expected != nil || cmd.desired != nil,
              SharedLedgerCommand.validID(cmd.transaction),
              let envelope=try? GatewayEnvelope.ledger(cmd,authorityEpoch:authorityEpoch) else {return .init(outcome:.blocked,reason:"invalidCommand")}
        return await submit(envelope,onlineVerified:onlineVerified,userConfirmed:userConfirmed)
    }

    func submit(_ envelope: GatewayEnvelope, onlineVerified: Bool, userConfirmed: Bool) async -> GatewayResult {
        guard onlineVerified,userConfirmed,envelope.isValid,endpoint.accepts(envelope),let url=endpoint.url(for:envelope.route),let original=identity(),original.uid==envelope.owner else {
            return .init(outcome: .blocked, reason: "reviewOnlineOrOwner")
        }
        let lease: GatewayToken?
        do { lease=try await verifiedToken() }
        catch { return .init(outcome:.blocked,reason:"authUnavailable") }
        guard let lease,!lease.value.isEmpty,lease.identity==original,identity()==original else {
            return .init(outcome:.blocked,reason:"sessionChanged")
        }
        if endpoint.isHosted,lease.appCheck.map({GatewayWireProtocol.validBearer($0,hosted:true)}) != true{return .init(outcome:.blocked,reason:"appCheckUnavailable")}
        guard let request=GatewayWireProtocol.request(envelope,endpoint:endpoint,identity:original,lease:lease) else{return .init(outcome:.blocked,reason:"credentialsOrEndpointUnavailable")}
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=15;config.timeoutIntervalForResource=30;config.httpShouldSetCookies=false
        config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.urlCache=nil;config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session=URLSession(configuration:config,delegate:DenyGatewayRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let payload:Data,response:URLResponse
            #if SMART_POCKET_WORKER_E2E_TEST && os(Linux)
            if let syntheticExchange {(payload,response)=try await syntheticExchange(request)}
            else {(payload,response)=try await session.data(for:request)}
            #else
            (payload,response)=try await session.data(for:request)
            #endif
            guard identity()==original else { return .init(outcome:.unknown,reason:"sessionChanged") }
            guard let response=response as? HTTPURLResponse else{return .init(outcome:.unknown,reason:"checkReceipt")}
            return GatewayWireProtocol.decode(payload,response:response,expectedURL:url,readOnly:envelope.route.readOnly,hosted:endpoint.isHosted)
        } catch { return .init(outcome:.unknown,reason:"checkReceipt") }
    }
}