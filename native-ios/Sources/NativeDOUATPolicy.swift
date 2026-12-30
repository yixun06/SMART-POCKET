#if SMART_POCKET_NATIVE_DO_UAT_ONLY
import Foundation
import CryptoKit

/// Isolated synthetic acceptance target. These hashes pin the reviewed exact
/// signed bundle and HTTPS origin without publishing their private identifiers.
/// All owner identity and Firebase credentials stay in locally signed resources.
enum NativeDOUATPolicy {
    static let projectID = "smart-pocket-uat-20261230"
    static let appID = "1:367370794379:ios:bcc4adc171a851476c6b8e"
    static let releaseID = "do-google-ios-uat-20261230"
    private static let bundleHash = "b569a0f1fe5b0d41893daede42d7d1ce2527b0eac1ffee432c79005cfe04a190"
    private static let originHash = "addf61c71b47b3044898fb3152eedd0e8c3375516193a603ed8bc39865a0d4a9"
    static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func allowsFirebase(project: String?, app: String?, bundle: String?) -> Bool {
        guard project == projectID, app == appID, let bundle,
              bundle.range(of:#"^XTL-[A-Z0-9]{10}\.com\.yixun\.smartpocket\.douatpreview$"#,
                           options:.regularExpression) != nil else{return false}
        return digest(bundle) == bundleHash
    }
    static func allowsRelease(project:String?,app:String?,bundle:String?,origin:String?,release:String?) -> Bool {
        guard allowsFirebase(project:project,app:app,bundle:bundle),
              let origin, release == releaseID else{return false}
        return digest(origin) == originHash
    }
}
#endif
