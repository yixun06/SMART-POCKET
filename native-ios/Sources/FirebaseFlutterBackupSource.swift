#if SMART_POCKET_FIREBASE_BACKUP
import Foundation
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class FirebaseFlutterBackupSource: FlutterCloudBackupSource {
    private static var shared: FirebaseFlutterBackupSource?
    private static let liveProject = "smart-pocket-a58e0"
    private static let demoProject = "demo-smart-pocket"

    private static var emulatorRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-flutter-backup-emulator")
    }

    static var usesEmulators: Bool {
        #if DEBUG && targetEnvironment(simulator)
        emulatorRequested
        #else
        false
        #endif
    }

    static var isAvailable: Bool {
        emulatorRequested ? usesEmulators : liveOptions() != nil
    }

    private static func liveOptions() -> FirebaseOptions? {
        guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
              let options = FirebaseOptions(contentsOfFile: path),
              options.projectID == liveProject, options.bundleID == "com.yixun.smartpocket.nativepreview", Bundle.main.bundleIdentifier == options.bundleID, options.googleAppID == "1:992557937003:ios:d530dbee1b0d05dc095c2e" else { return nil }
        return options
    }

    static func open() throws -> FirebaseFlutterBackupSource {
        if emulatorRequested { return try openEmulator() }
        guard let options = liveOptions() else { throw FlutterCloudBackupError.unavailable }
        return try configure(options, name: "flutter-backup", emulator: false)
    }

    static func openEmulator(projectID: String = "demo-smart-pocket",
                             authHost: String = "127.0.0.1:9099",
                             firestoreHost: String = "127.0.0.1:8080") throws -> FirebaseFlutterBackupSource {
        #if DEBUG && targetEnvironment(simulator)
        guard projectID == demoProject, authHost == "127.0.0.1:9099",
              firestoreHost == "127.0.0.1:8080" else { throw FlutterCloudBackupError.unavailable }
        let options = FirebaseOptions(googleAppID: "1:1234567890:ios:0000000000000000", gcmSenderID: "1234567890")
        options.projectID = projectID
        options.apiKey = "demo-placeholder"
        return try configure(options, name: demoProject, emulator: true)
        #else
        throw FlutterCloudBackupError.unavailable
        #endif
    }

    private static func configure(_ options: FirebaseOptions, name: String, emulator: Bool) throws -> FirebaseFlutterBackupSource {
        if let shared, FirebaseApp.app(name: name) != nil { return shared }
        guard shared == nil else { throw FlutterCloudBackupError.unavailable }
        FirebaseApp.configure(name: name, options: options)
        guard let app = FirebaseApp.app(name: name) else { throw FlutterCloudBackupError.unavailable }
        let auth = Auth.auth(app: app)
        if emulator { auth.useEmulator(withHost: "127.0.0.1", port: 9099) }
        let firestore = Firestore.firestore(app: app)
        let settings = firestore.settings
        settings.cacheSettings = MemoryCacheSettings()
        if emulator {
            settings.host = "127.0.0.1:8080"
            settings.isSSLEnabled = false
        }
        firestore.settings = settings

        let source = FirebaseFlutterBackupSource(auth: auth, firestore: firestore, isolatedEmulator: emulator)
        shared = source
        return source
    }

    private let auth: Auth
    private let firestore: Firestore
    private let isolatedEmulator: Bool

    private init(auth: Auth, firestore: Firestore, isolatedEmulator: Bool) {
        self.auth = auth
        self.firestore = firestore
        self.isolatedEmulator = isolatedEmulator
    }

    var currentUID: String? {
        guard let user = auth.currentUser, !user.isAnonymous else { return nil }
        return user.uid
    }

    func signIn(email: String, password: String) async throws -> String {
        try signOut()
        let result = try await auth.signIn(withEmail: email, password: password)
        guard currentUID == result.user.uid else { throw FlutterCloudBackupError.sessionChanged }
        return result.user.uid
    }

    // Synthetic provider acceptance only. This cannot be used to authenticate
    // against the live Firebase project, and is excluded from device builds.
    #if DEBUG && targetEnvironment(simulator)
    func signInSeededGoogleFixture(idToken: String, expectedUID: String) async throws -> String {
        guard isolatedEmulator, !expectedUID.isEmpty, !expectedUID.contains("/"),
              let bytes = idToken.data(using: .utf8),
              let fixture = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              let subject = fixture["sub"] as? String, subject.hasPrefix("fixture-google-"),
              let email = fixture["email"] as? String, email.hasSuffix("@example.invalid"),
              fixture["email_verified"] as? Bool == true else {
            throw FlutterCloudBackupError.unavailable
        }
        try signOut()
        // The Auth emulator supports a mock Google ID token without an access token.
        // Use the pinned SDK's optional access-token initializer, not an empty token.
        let credential = OAuthProvider.credential(withProviderID: GoogleAuthProvider.id,
                                                  idToken: idToken, accessToken: nil)
        let result = try await auth.signIn(with: credential)
        guard result.additionalUserInfo?.isNewUser == false,
              result.user.uid == expectedUID, currentUID == expectedUID,
              result.user.providerData.contains(where: {
                  $0.providerID == GoogleAuthProvider.id && $0.uid == subject
              }) else {
            try signOut()
            throw FlutterCloudBackupError.sessionChanged
        }
        return result.user.uid
    }
    #endif

    func signOut() throws { try auth.signOut() }

    func latestBackup() async throws -> FlutterCloudBackupDocument? {
        guard let uid = currentUID, !uid.isEmpty, !uid.contains("/") else {
            throw FlutterCloudBackupError.sessionChanged
        }
        let result = try await firestore.collection("users").document(uid).collection("backups")
            .order(by: "created_at", descending: true).limit(to: 1).getDocuments(source: .server)
        guard currentUID == uid else { throw FlutterCloudBackupError.sessionChanged }
        guard !result.metadata.isFromCache, !result.metadata.hasPendingWrites else {
            throw FlutterCloudBackupError.invalidBackup
        }
        return result.documents.first.map { FlutterCloudBackupDocument(id: $0.documentID, fields: $0.data()) }
    }
}
#endif
