import Foundation

/// Read-only Settings state: this is not a way to change an identity or link a
/// provider. The private owner pin is a Firebase UID + Google provider subject,
/// never an email address. Password management is not enabled in this candidate.
enum NativeAccountCredentialStatus: Equatable {
    case notVerified, googleManaged, linkedPasswordRequiresSeparateFlow

    static func evaluate(acceptedUID: String?, authUID: String?, anonymous: Bool,
                         googleSubjects: [String], providers: Set<String>,
                         pinnedUID: String, pinnedGoogleSubject: String) -> Self {
        guard !pinnedUID.isEmpty, !pinnedGoogleSubject.isEmpty, !anonymous,
              acceptedUID == pinnedUID, authUID == pinnedUID,
              googleSubjects == [pinnedGoogleSubject], providers.contains("google.com")
        else { return .notVerified }
        return providers.contains("password") ? .linkedPasswordRequiresSeparateFlow : .googleManaged
    }
}

#if SMART_POCKET_FIREBASE_BACKUP && SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE && canImport(FirebaseAuth)
import FirebaseCore
import FirebaseAuth

extension FirebaseFlutterBackupSource {
    /// Future Settings UI can read this after its existing accepted Google login.
    /// No credentials, personal values, account linking, or data writes here.
    @MainActor
    var protectedCredentialStatus: NativeAccountCredentialStatus {
        guard let pin = GoogleDeviceAcceptanceConfiguration.load()?.policy,
              let app = FirebaseApp.app(name: "flutter-backup"),
              let user = Auth.auth(app: app).currentUser else { return .notVerified }
        let providers = user.providerData
        return .evaluate(acceptedUID: currentUID, authUID: user.uid,
                         anonymous: user.isAnonymous,
                         googleSubjects: providers.filter { $0.providerID == GoogleAuthProvider.id }.map { $0.uid },
                         providers: Set(providers.map { $0.providerID }),
                         pinnedUID: pin.expectedFirebaseUID, pinnedGoogleSubject: pin.expectedGoogleProviderUID)
    }
}
#endif
