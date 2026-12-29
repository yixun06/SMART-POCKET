import Foundation

/// Explicit emulator transport only. Future hosted endpoints require a separate,
/// reviewed build/configuration; an arbitrary environment URL is never accepted.
enum GatewayEndpoint {
    case demoLoopback
    func url(for route: GatewayRoute) -> URL {
        URL(string: "http://127.0.0.1:5001/demo-smart-pocket/us-central1/" + route.rawValue)!
    }
}
enum GatewayRoute: String, Codable, CaseIterable {
    case ledger = "submitLedgerCommand"
    case category = "submitCategoryCommand"
    case categoryMetadata = "submitCategoryMetadata"
    case balance = "submitBalanceCommand"
    case accountLifecycle = "submitAccountLifecycle"
    case budget = "submitBudgetCommand"
    case shortcut = "submitShortcutCommand"
    case recurringPlan = "submitRecurringPlan"
    case lazyPreview = "previewLazyLedger"
    case lazyPost = "submitLazyLedger"
    case backupPreview = "previewBackupManifest"
    case assetProjection = "readAssetProjection"
    // Recurring occurrence execution remains on the designated Flutter service;
    // no native periodic execution or cloud restore endpoint is exposed.
    var readOnly: Bool { [.lazyPreview, .backupPreview, .assetProjection].contains(self) }
    var keys: Set<String> {
        switch self {
        case .ledger: return ["owner","operation","transaction","expected","desired"]
        case .category: return ["owner","operation","category","action","target"]
        case .categoryMetadata: return ["owner","operation","category","expected","desired"]
        case .balance: return ["owner","operation","account","action","expected","target","metadata","note"]
        case .accountLifecycle: return ["owner","operation","account","action","expectedBalanceRevision"]
        case .budget: return ["owner","operation","month","action","expected","amount"]
        case .shortcut: return ["owner","operation","shortcut","action","expected","desired"]
        case .recurringPlan: return ["owner","operation","plan","expectedVersion","desired"]
        case .lazyPreview: return ["owner","operation","kind","amount","category","poolTag","note","eventMillis"]
        case .lazyPost: return ["owner","operation","transaction","kind","amount","category","poolTag","note","eventMillis","preview"]
        case .backupPreview,.assetProjection: return ["owner","operation"]
        }
    }
}
struct GatewayEnvelope: Codable, Equatable, Identifiable {
    let route: GatewayRoute
    let owner: String
    let operation: String
    let body: Data
    var id: String { operation }
    enum Invalid: Error { case body, owner, conflict, capacity }
    init(route: GatewayRoute, owner: String, operation: String, fields: [String:Any]) throws {
        self.route = route; self.owner = owner; self.operation = operation
        guard JSONSerialization.isValidJSONObject(fields) else { throw Invalid.body }
        body = try JSONSerialization.data(withJSONObject: ["data": fields], options: [.sortedKeys])
        guard isValid else { throw Invalid.body }
    }
    var isValid: Bool {
        guard SharedLedgerCommand.validID(owner), SharedLedgerCommand.validID(operation), body.count <= 24_000,
              let wrapper = (try? JSONSerialization.jsonObject(with: body)) as? [String:Any],
              Set(wrapper.keys) == ["data"], let fields = wrapper["data"] as? [String:Any],
              Set(fields.keys) == route.keys, fields["owner"] as? String == owner,
              fields["operation"] as? String == operation else { return false }
        return true
    }
    static func ledger(_ command: SharedLedgerCommand) throws -> Self {
        // Codable omitOptional is not the server contract: explicitly encode nil
        // target/expected/desired as JSON null while preserving allocations.
        func post(_ p: SharedLedgerPosting?) -> Any {
            guard let p else { return NSNull() }
            return ["kind":p.kind,"amount":p.amount,"account":p.account,
                    "target":p.target.map { $0 as Any } ?? NSNull(),"category":p.category,
                    "eventMillis":p.eventMillis,"note":p.note,"allocations":p.allocations] as [String:Any]
        }
        _ = try command.expected?.posting.effect(); _ = try command.desired?.effect()
        let expected: Any
        if let old = command.expected { expected = ["revision":old.revision,"posting":post(old.posting)] as [String:Any] }
        else { expected = NSNull() }
        return try .init(route:.ledger,owner:command.owner,operation:command.operation,fields:[
            "owner":command.owner,"operation":command.operation,"transaction":command.transaction,"expected":expected,"desired":post(command.desired)])
    }
}

/// On-device command journal; never part of Flutter backup or the native local
/// ledger. Stage exact bytes before network. A killed app (even between server
/// commit and response) retains the same operation and payload for manual retry.
struct LiveGatewayPending: Codable, Equatable, Identifiable {
    enum State: String, Codable { case prepared, unknown, confirmed, rejected }
    let envelope: GatewayEnvelope
    var state: State
    var id: String { envelope.id }
    var createdAt: Date
}
struct LiveGatewayJournal {
    private struct Store: Codable { var version = 1; var owner: String; var rows: [LiveGatewayPending] }
    private static let lock = NSLock()
    let url: URL
    let owner: String
    private func read(_ actor: String?) throws -> Store {
        guard actor == owner, SharedLedgerCommand.validID(owner) else { throw GatewayEnvelope.Invalid.owner }
        guard FileManager.default.fileExists(atPath:url.path) else { return .init(owner: owner, rows: []) }
        let bytes = try Data(contentsOf: url)
        guard bytes.count <= 16_000_000 else { throw GatewayEnvelope.Invalid.capacity }
        let store = try JSONDecoder().decode(Store.self,from:bytes)
        guard store.version == 1, store.owner == owner, store.rows.count <= 500,
              Set(store.rows.map(\.id)).count == store.rows.count,
              store.rows.allSatisfy({$0.envelope.isValid && $0.envelope.owner == owner && !$0.envelope.route.readOnly}) else { throw GatewayEnvelope.Invalid.owner }
        return store
    }
    func list(actor: String?) throws -> [LiveGatewayPending] {
        Self.lock.lock();defer {Self.lock.unlock()};return try read(actor).rows
    }
    func stage(_ envelope: GatewayEnvelope, actor: String?) throws {
        Self.lock.lock();defer {Self.lock.unlock()};var store = try read(actor)
        guard envelope.isValid, envelope.owner == owner, !envelope.route.readOnly else {throw GatewayEnvelope.Invalid.body}
        if let old = store.rows.first(where:{$0.id == envelope.id}) {
            guard old.envelope == envelope, old.state == .prepared || old.state == .unknown else {throw GatewayEnvelope.Invalid.conflict};return
        }
        guard store.rows.count < 500 else {throw GatewayEnvelope.Invalid.capacity}
        store.rows.append(.init(envelope:envelope,state:.prepared,createdAt:.now));try write(store)
    }
    func mark(_ id: String, state: LiveGatewayPending.State, actor: String?) throws {
        Self.lock.lock();defer {Self.lock.unlock()};var store = try read(actor)
        guard let i=store.rows.firstIndex(where:{$0.id==id}), [.prepared,.unknown].contains(store.rows[i].state) else {throw GatewayEnvelope.Invalid.conflict}
        store.rows[i].state=state;try write(store)
    }
    func discardTerminal(_ id: String, actor: String?) throws {
        Self.lock.lock();defer {Self.lock.unlock()};var store = try read(actor)
        guard let i=store.rows.firstIndex(where:{$0.id==id}), [.confirmed,.rejected].contains(store.rows[i].state) else {throw GatewayEnvelope.Invalid.conflict}
        store.rows.remove(at:i);try write(store)
    }
    private func write(_ store: Store) throws {
        let bytes=try JSONEncoder().encode(store);guard bytes.count <= 16_000_000 else {throw GatewayEnvelope.Invalid.capacity}
        var directory=url.deletingLastPathComponent()
        #if os(iOS)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var attrs=URLResourceValues();attrs.isExcludedFromBackup=true;try directory.setResourceValues(attrs)
        try bytes.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true);try bytes.write(to:url,options:.atomic)
        #endif
    }
}

/// Per-view controller, shared by the actual demo UI and emulator tests. The
/// user must explicitly confirm online. Server response is authoritative; UI
/// never changes balances optimistically, even after accepted/replay.
@MainActor struct LiveGatewayCommandService {
    let client: SharedGatewayClient
    let journal: LiveGatewayJournal
    let actor: () -> String?
    let refreshVerified: (GatewayRoute) async -> Bool
    func execute(_ envelope: GatewayEnvelope, confirmed: Bool) async -> GatewayResult {
        guard confirmed, actor()==envelope.owner, envelope.isValid else {return .init(outcome:.blocked,reason:"reviewOnlineOrOwner")}
        guard await refreshVerified(envelope.route),actor()==envelope.owner else {return .init(outcome:.blocked,reason:"serverUnavailable")}
        if envelope.route.readOnly {return await client.submit(envelope,onlineVerified:true,userConfirmed:true)}
        do {
            try journal.stage(envelope,actor:actor())
            // Mark persisted unknown before the first possible HTTP send.
            try journal.mark(envelope.id,state:.unknown,actor:actor())
        } catch {return .init(outcome:.blocked,reason:"protectedJournalUnavailable")}
        let result=await client.submit(envelope,onlineVerified:true,userConfirmed:true)
        guard actor()==envelope.owner else {return .init(outcome:.unknown,reason:"sessionChanged")}
        if result.outcome == .accepted || result.outcome == .replay {
            do {try journal.mark(envelope.id,state:.confirmed,actor:actor())}
            catch {return .init(outcome:.unknown,reason:"checkReceipt")}
        } else if result.outcome == .rejected && result.reason != "authorization" {
            // A previously unknown request must not be blindly edited. Rejected
            // exact envelope is terminal only when server gave an explicit code;
            // old operation IDs remain tombstoned in the local journal.
            do {try journal.mark(envelope.id,state:.rejected,actor:actor())}
            catch {return .init(outcome:.unknown,reason:"checkReceipt")}
        }
        if result.outcome == .rejected && result.reason == "authorization" {
            return .init(outcome:.unknown,reason:"checkReceiptAfterReauthentication")
        }
        return result
    }
}
