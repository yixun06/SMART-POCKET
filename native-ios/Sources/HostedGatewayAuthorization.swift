import Foundation
import CoreFoundation

/// A separate, opt-in hosted build is required in addition to this exact bundle
/// release configuration. No default project/origin, arbitrary URL, stored
/// bearer/App Check token or remote-provided release configuration is accepted.
struct HostedGatewayRelease: Equatable {
    let projectID: String
    let workerOrigin: String
    let appID: String
    let bundleID: String
    let releaseID: String
    static var currentContract:String {
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        return "ledger-authority-do-v1"
        #else
        return "ledger-authority-worker-v1"
        #endif
    }
    static func load(_ data: Data?, sdkProject: String?, sdkAppID: String?, actualBundleID: String?) -> Self? {
        guard let data, data.count <= 8_192,
              let fields = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String:Any],
              Set(fields.keys) == ["Schema","Enabled","Contract","ProjectID","WorkerOrigin","FirebaseAppID","BundleID","ReleaseID"],
              let schema=fields["Schema"] as? NSNumber,CFGetTypeID(schema) != CFBooleanGetTypeID(),schema.doubleValue==1,
              let enabled=fields["Enabled"] as? NSNumber,CFGetTypeID(enabled)==CFBooleanGetTypeID(),enabled.boolValue,
              fields["Contract"] as? String == Self.currentContract,
              let project = fields["ProjectID"] as? String, project == sdkProject,
              project.range(of: "^[a-z][a-z0-9-]{4,28}[a-z0-9]$", options: .regularExpression) != nil,
              !project.hasPrefix("demo-"),
              let origin = fields["WorkerOrigin"] as? String, Self.validOrigin(origin),
              let appID = fields["FirebaseAppID"] as? String, appID == sdkAppID,!appID.isEmpty,
              let bundleID = fields["BundleID"] as? String,bundleID == actualBundleID,!bundleID.isEmpty,
              let release = fields["ReleaseID"] as? String,
              release.range(of: "^[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil
        else { return nil }
        #if SMART_POCKET_NATIVE_DO_UAT_ONLY
        guard NativeDOUATPolicy.allowsRelease(project:project,app:appID,bundle:bundleID,origin:origin,release:release)
        else{return nil}
        #endif
        return .init(projectID:project,workerOrigin:origin,appID:appID,bundleID:bundleID,releaseID:release)
    }
    // Signed bundled config only. A canonical HTTPS DNS origin, never a
    // URL template, query, user info, port, IP, local host or old Functions endpoint.
    static func validOrigin(_ value:String)->Bool {
        guard value.utf8.count<=261,value.hasPrefix("https://") else{return false}
        let host=String(value.dropFirst(8))
        let labels=host.split(separator:".",omittingEmptySubsequences:false)
        guard labels.count>=2,host.utf8.count<=253,
              labels.allSatisfy({$0.range(of:"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$",options:.regularExpression) != nil}),
              let last=labels.last,last.range(of:"^[a-z]{2,63}$",options:.regularExpression) != nil,
              !host.hasSuffix(".local"),!host.hasSuffix(".localhost"),!host.hasSuffix(".internal"),
              host != "cloudfunctions.net",!host.hasSuffix(".cloudfunctions.net"),
              let components=URLComponents(string:value),components.scheme=="https",components.host==host,
              components.user==nil,components.password==nil,components.port==nil,components.path.isEmpty,
              components.query==nil,components.fragment==nil else{return false}
        return components.url?.absoluteString==value
    }
    func destination(route: String) -> URL? {
        guard Self.validOrigin(workerOrigin),HostedLedgerBinding.allowedRoutes.contains(route) else{return nil}
        var components=URLComponents(string:workerOrigin)
        components?.path="/v1/"+route
        return components?.url
    }
    func binding(mode: HostedLedgerMode) -> HostedLedgerBinding {
        .init(projectID:projectID,region:nil,appID:appID,releaseID:releaseID,mode:mode,workerOrigin:workerOrigin,contract:Self.currentContract)
    }

}

enum HostedLedgerMode: String, Codable, Equatable {
    case detailed, lazy
    static func fromVerifiedProfile(_ profile:[String:Any]) -> Self? {
        guard let settings=profile["settings"] as? [String:Any],
              let raw=settings["app_mode"] as? String else{return nil}
        return .init(rawValue:raw)
    }
}

/// Sideband journal binding; never put this in the callable wire payload. The
/// approved deployment, epoch, owner and mode are re-observed before submission.
/// A stale mode/release cannot be patched into an already reviewed envelope.
struct HostedLedgerBinding: Codable,Equatable {
    let projectID:String
    // Optional only to decode pre-Worker journal rows for receipt review.
    let region:String?
    let appID:String
    let releaseID:String
    let mode:HostedLedgerMode
    let workerOrigin:String?
    let contract:String?
    static let allowedRoutes:Set<String>=[
        "submitLedgerCommand", "submitCategoryCommand", "submitCategoryMetadata", "submitBalanceCommand",
        "submitAccountMetadata", "submitAccountLifecycle", "submitBudgetCommand", "submitShortcutCommand", "submitShortcutLedger",
        "submitShortcutLazyLedger", "submitRecurringPlan", "previewRecurringMigration", "submitRecurringMigration",
        "previewLazyLedger", "submitLazyLedger", "previewBackupManifest", "readAssetProjection"
    ]
    func permits(route: String, body: [String:Any]) -> Bool {
        guard Self.allowedRoutes.contains(route) else{return false}
        // Old Functions journal rows remain valid for inspection but cannot
        // match the new Worker endpoint binding. New rows bind exact origin.
        if let workerOrigin {guard region==nil,["ledger-authority-worker-v1","ledger-authority-do-v1"].contains(contract ?? ""),HostedGatewayRelease.validOrigin(workerOrigin) else{return false}}
        else {guard let region,!region.isEmpty,contract==nil else{return false}}
        switch route {
        case "previewLazyLedger","submitLazyLedger","submitShortcutLazyLedger":return mode == .lazy
        case "submitShortcutLedger":return mode == .detailed
        case "submitLedgerCommand":
            // Flutter does not permit a new manual transfer in Lazy. Existing
            // history edit/delete retains the stored revision and source.
            guard let expected=body["expected"] else{return false}
            if expected is NSNull {return mode == .detailed}
            return true
        default:return true
        }
    }
}

struct GatewayReviewAuthority: Equatable {
    let epoch:Int64
    let hostedBinding:HostedLedgerBinding?
    static func verified(epoch:Int64?,hostedRelease:HostedGatewayRelease?,profile:[String:Any]?) -> Self? {
        guard let epoch,epoch>0,epoch<=9_007_199_254_740_991 else{return nil}
        if let release=hostedRelease {
            guard let profile,let mode=HostedLedgerMode.fromVerifiedProfile(profile) else{return nil}
            return .init(epoch:epoch,hostedBinding:release.binding(mode:mode))
        }
        return .init(epoch:epoch,hostedBinding:nil)
    }
    func matches(epoch:Int64?,binding:HostedLedgerBinding?) -> Bool {
        self.epoch==epoch && self.hostedBinding==binding
    }
}
