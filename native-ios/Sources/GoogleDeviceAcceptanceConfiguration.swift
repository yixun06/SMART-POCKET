#if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
import Foundation
import UIKit
import GoogleSignIn

struct GoogleDeviceAcceptanceConfiguration {
    let clientID: String
    let callbackScheme: String
    let googleAppID: String
    let bundleID: String
    let policy: GoogleDeviceAcceptancePolicy
    // False for existing Preview configs. Enable only after the matching
    // Firestore rules have been reviewed and deployed to the intended project.
    let nativeIconSyncEnabled: Bool

    static func load() -> Self? {
        func plist(_ name: String) -> [String: Any]? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "plist"),
                  let bytes = try? Data(contentsOf: url) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: bytes, format: nil)) as? [String: Any]
        }
        guard let firebase = plist("GoogleService-Info"), let acceptance = plist("GoogleDeviceAcceptance"),
              let bundleID = Bundle.main.bundleIdentifier,
              let projectID = firebase["PROJECT_ID"] as? String,
              firebase["BUNDLE_ID"] as? String == bundleID,
              acceptance["BundleID"] as? String == bundleID,
              acceptance["ProjectID"] as? String == projectID,
              let appID = firebase["GOOGLE_APP_ID"] as? String,
              !appID.isEmpty, acceptance["GoogleAppID"] as? String == appID,
              let clientID = firebase["CLIENT_ID"] as? String, clientID.hasSuffix(".apps.googleusercontent.com"),
              let scheme = firebase["REVERSED_CLIENT_ID"] as? String,
              scheme == clientID.split(separator: ".").reversed().joined(separator: "."),
              let urls = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]],
              urls.compactMap({ $0["CFBundleURLSchemes"] as? [String] }).flatMap({ $0 }).filter({ $0 == scheme }).count == 1,
              let uid = acceptance["ExpectedFirebaseUID"] as? String,
              let subject = acceptance["ExpectedGoogleProviderUID"] as? String,
              let policy = try? GoogleDeviceAcceptancePolicy(expectedFirebaseUID: uid, expectedGoogleProviderUID: subject)
        else { return nil }
        #if SMART_POCKET_NATIVE_DO_UAT_ONLY
        guard NativeDOUATPolicy.allowsFirebase(project:projectID,app:appID,bundle:bundleID),
              acceptance["EnableNativeIconSync"] as? Bool != true else{return nil}
        return Self(clientID:clientID,callbackScheme:scheme,googleAppID:appID,bundleID:bundleID,policy:policy,
                    nativeIconSyncEnabled:false)
        #else
        guard projectID == "smart-pocket-a58e0",
              (bundleID == "com.yixun.smartpocket.nativepreview" ||
               bundleID.range(of:#"^XTL-[A-Z0-9]{10}\.com\.yixun\.smartpocket\.nativepreview$"#,options:.regularExpression) != nil)
        else{return nil}
        return Self(clientID: clientID, callbackScheme: scheme, googleAppID: appID, bundleID: bundleID, policy: policy,
                    nativeIconSyncEnabled: acceptance["EnableNativeIconSync"] as? Bool == true)
        #endif
    }

    @MainActor static func presentingController() -> UIViewController? {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
            var controller = window.rootViewController else { return nil }
        while let presented = controller.presentedViewController { controller = presented }
        return controller
    }

    @MainActor static func handle(_ url: URL) {
        guard let config = load(), url.scheme == config.callbackScheme else { return }
        _ = GIDSignIn.sharedInstance.handle(url)
    }
}
#endif
