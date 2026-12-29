#if SMART_POCKET_FIREBASE_BACKUP
import Foundation
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
#if SMART_POCKET_PERSONAL_IOS
import CryptoKit
import ImageIO
#endif
#if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
import GoogleSignIn
#endif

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
              options.projectID == liveProject, Bundle.main.bundleIdentifier == options.bundleID else { return nil }
        #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
        guard let config = GoogleDeviceAcceptanceConfiguration.load(), config.bundleID == options.bundleID,
              config.googleAppID == options.googleAppID else { return nil }
        #else
        guard options.bundleID == "com.yixun.smartpocket.nativepreview",
              options.googleAppID == "1:992557937003:ios:d530dbee1b0d05dc095c2e" else { return nil }
        #endif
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

    #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
    private var acceptedDeviceUID: String?
    #endif
    private let auth: Auth
    private let firestore: Firestore
    private let isolatedEmulator: Bool
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
    private var fixtureOwner: String?
    private var fixtureGoogleSubject: String?
    #endif

    private init(auth: Auth, firestore: Firestore, isolatedEmulator: Bool) {
        self.auth = auth
        self.firestore = firestore
        self.isolatedEmulator = isolatedEmulator
    }

    var currentUID: String? {
        guard let user = auth.currentUser, !user.isAnonymous else { return nil }
        #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
        guard acceptedDeviceUID == user.uid else { return nil }
        #endif
        return user.uid
    }

    #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
    func signInGoogleForDeviceAcceptance() async throws -> String {
        guard !isolatedEmulator, let config = GoogleDeviceAcceptanceConfiguration.load(),
              let presenter = GoogleDeviceAcceptanceConfiguration.presentingController() else {
            throw GoogleDeviceAcceptanceError.configuration
        }
        try signOut()
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: config.clientID)
        do {
            let google = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            try config.policy.checkGoogleSubject(google.user.userID)
            guard let idToken = google.user.idToken?.tokenString, !idToken.isEmpty else {
                throw GoogleDeviceAcceptanceError.configuration
            }
            let credential = GoogleAuthProvider.credential(withIDToken: idToken,
                                                          accessToken: google.user.accessToken.tokenString)
            let result = try await auth.signIn(with: credential)
            try config.policy.checkFirebaseIdentity(uid: result.user.uid,
                isNewUser: result.additionalUserInfo?.isNewUser,
                googleSubjects: result.user.providerData.filter { $0.providerID == GoogleAuthProvider.id }.map { $0.uid })
            acceptedDeviceUID = result.user.uid
            guard currentUID == result.user.uid else { throw GoogleDeviceAcceptanceError.unexpectedFirebaseIdentity }
            return result.user.uid
        } catch {
            try signOut()
            let nsError = error as NSError
            if error is CancellationError || (nsError.domain == "com.google.GIDSignIn" && nsError.code == -5) {
                throw GoogleDeviceAcceptanceError.cancelled
            }
            throw error
        }
    }
    #endif

    func signIn(email: String, password: String) async throws -> String {
        #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
        throw GoogleDeviceAcceptanceError.configuration
        #else
        try signOut()
        let result = try await auth.signIn(withEmail: email, password: password)
        guard currentUID == result.user.uid else { throw FlutterCloudBackupError.sessionChanged }
        return result.user.uid
        #endif
    }

    // Synthetic provider acceptance only. This cannot be used to authenticate
    // against the live Firebase project, and is excluded from device builds.
    #if DEBUG && targetEnvironment(simulator)
    func signInSeededGoogleFixture(idToken: String, expectedUID: String, expectedGoogleSubject: String) async throws -> String {
        guard isolatedEmulator, !expectedUID.isEmpty, !expectedUID.contains("/"),
              let bytes = idToken.data(using: .utf8),
              let fixture = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any],
              let subject = fixture["sub"] as? String, subject.hasPrefix("fixture-google-"),
              let email = fixture["email"] as? String, email.hasSuffix("@example.invalid"),
              fixture["email_verified"] as? Bool == true else {
            throw FlutterCloudBackupError.unavailable
        }
        try signOut()
        let policy = try GoogleDeviceAcceptancePolicy(expectedFirebaseUID: expectedUID, expectedGoogleProviderUID: expectedGoogleSubject)
        try policy.checkGoogleSubject(subject)
        // The Auth emulator supports a mock Google ID token without an access token.
        // Use the pinned SDK's optional access-token initializer, not an empty token.
        let credential = OAuthProvider.credential(providerID: .google,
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
        #if SMART_POCKET_SHARED_GATEWAY_EMULATOR
        fixtureOwner = expectedUID; fixtureGoogleSubject = expectedGoogleSubject
        #endif
        return result.user.uid
    }
    #endif

    func signOut() throws {
        #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
        fixtureOwner = nil; fixtureGoogleSubject = nil
        #endif
        #if SMART_POCKET_PERSONAL_IOS || (DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL)
        endFlutterReadTrial()
        #endif
        #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
        acceptedDeviceUID = nil
        GIDSignIn.sharedInstance.signOut()
        #endif
        try auth.signOut()
    }

    #if SMART_POCKET_PERSONAL_IOS
    private static func iconDigest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private func iconReference(uid: String, asset: Stage1IconAsset) throws -> DocumentReference {
        guard !isolatedEmulator, GoogleDeviceAcceptanceConfiguration.load()?.nativeIconSyncEnabled == true,
              currentUID == uid, !uid.isEmpty, !uid.contains("/") else {
            throw FlutterCloudBackupError.sessionChanged
        }
        let id = Self.iconDigest(Data(asset.stableKey.utf8))
        return firestore.collection("users").document(uid).collection("native_icon_assets").document(id)
    }

    /// Only explicit icon uploads call this method. No account/transaction
    /// fields, Flutter payload, or display names are sent.
    func uploadCustomIcons(_ assets: [Stage1IconAsset], ownerUID: String) async throws -> Int {
        guard currentUID == ownerUID else { throw FlutterCloudBackupError.sessionChanged }
        let selected = assets.filter { $0.png != nil }
        guard selected.count <= 256, Set(selected.map(\.stableKey)).count == selected.count,
              selected.compactMap(\.png).reduce(0, { $0 + $1.count }) <= Stage1CustomIcon.maximumTotalBytes else {
            throw FlutterCloudBackupError.invalidBackup
        }
        if selected.isEmpty { return 0 }
        let batch = firestore.batch()
        for asset in selected {
            guard let png = asset.png, Stage1CustomIcon.valid(png),
                  let image = CGImageSourceCreateWithData(png as CFData, nil),
                  CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else { throw FlutterCloudBackupError.invalidBackup }
            let ref = try iconReference(uid: ownerUID, asset: asset)
            batch.setData([
                "version": 1,
                "kind": asset.kind.rawValue,
                "format": "png",
                "digest": Self.iconDigest(png),
                "png": png,
                "updated_at": FieldValue.serverTimestamp()
            ], forDocument: ref)
        }
        try Task.checkCancellation()
        guard currentUID == ownerUID else { throw FlutterCloudBackupError.sessionChanged }
        try await batch.commit()
        guard currentUID == ownerUID else { throw FlutterCloudBackupError.sessionChanged }
        return selected.count
    }

    /// Targeted server-only reads for already existing local account/category
    /// identities; no cloud scan, unknown entities, or overwrite of local icons.
    func downloadMissingIcons(_ assets: [Stage1IconAsset], ownerUID: String) async throws -> [String: Data] {
        guard currentUID == ownerUID else { throw FlutterCloudBackupError.sessionChanged }
        let targets = assets.filter { $0.png == nil }
        guard targets.count <= 256, Set(targets.map(\.stableKey)).count == targets.count else {
            throw FlutterCloudBackupError.invalidBackup
        }
        var result: [String: Data] = [:]
        var size = 0
        for asset in targets {
            try Task.checkCancellation()
            let ref = try iconReference(uid: ownerUID, asset: asset)
            let document = try await ref.getDocument(source: .server)
            guard currentUID == ownerUID, !document.metadata.isFromCache, !document.metadata.hasPendingWrites else {
                throw FlutterCloudBackupError.sessionChanged
            }
            if !document.exists { continue }
            guard let fields = document.data(),
                  Set(fields.keys) == Set(["version", "kind", "format", "digest", "png", "updated_at"]),
                  fields["version"] as? Int == 1,
                  fields["kind"] as? String == asset.kind.rawValue,
                  fields["format"] as? String == "png",
                  fields["updated_at"] is Timestamp,
                  let png = fields["png"] as? Data, Stage1CustomIcon.valid(png),
                  fields["digest"] as? String == Self.iconDigest(png),
                  let image = CGImageSourceCreateWithData(png as CFData, nil),
                  CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else {
                throw FlutterCloudBackupError.invalidBackup
            }
            size += png.count
            guard size <= Stage1CustomIcon.maximumTotalBytes else { throw FlutterCloudBackupError.invalidBackup }
            result[asset.stableKey] = png
        }
        return result
    }
    #endif

    #if SMART_POCKET_PERSONAL_IOS || (DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL)
    // Read-only subscriptions. Every callback revalidates owner and session generation.
    private var readProjection = FlutterReadProjection()
    private var readListeners: [ListenerRegistration] = []
    private var readAuthHandle: AuthStateDidChangeListenerHandle?
    private var readObserver: ((FlutterReadProjection) -> Void)?

    func endFlutterReadTrial() {
        readProjection.clear() // queued callbacks from old subscriptions are ignored
        for listener in readListeners { listener.remove() }
        readListeners.removeAll()
        if let handle = readAuthHandle { auth.removeStateDidChangeListener(handle) }
        readAuthHandle = nil
        let observer = readObserver
        readObserver = nil
        observer?(readProjection) // discard visible data even if no later callback arrives
    }

    #if SMART_POCKET_PERSONAL_IOS
    func beginSharedLedgerRead(onUpdate: @escaping (FlutterReadProjection) -> Void) throws {
        guard !isolatedEmulator, let config = GoogleDeviceAcceptanceConfiguration.load(),
              currentUID == config.policy.expectedFirebaseUID else { throw FlutterCloudBackupError.sessionChanged }
        try beginRead(expectedUID: config.policy.expectedFirebaseUID,
                      expectedGoogleSubject: config.policy.expectedGoogleProviderUID, onUpdate: onUpdate)
    }
    #endif
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
    /// Separate demo build only, using the very same shared collection listener.
    var sharedCommandDemoEnabled: Bool { verifiedDemoIdentity() != nil }
    private func verifiedDemoIdentity() -> GatewayIdentity? {
        guard isolatedEmulator, auth.app?.options.projectID == Self.demoProject,
              let uid=fixtureOwner, let subject=fixtureGoogleSubject, subject.hasPrefix("fixture-google-"),
              currentUID == uid, auth.currentUser?.providerData.contains(where:{ $0.providerID == GoogleAuthProvider.id && $0.uid == subject }) == true else { return nil }
        return .init(uid:uid,generation:readProjection.generation.uuidString)
    }
    func beginDemoSharedLedgerRead(onUpdate: @escaping (FlutterReadProjection) -> Void) throws {
        guard let identity=verifiedDemoIdentity(), let subject=fixtureGoogleSubject else {throw FlutterCloudBackupError.sessionChanged}
        try beginRead(expectedUID:identity.uid,expectedGoogleSubject:subject,onUpdate:onUpdate)
    }
    func demoCommandService(journal: LiveGatewayJournal) throws -> LiveGatewayCommandService {
        guard verifiedDemoIdentity()?.uid == journal.owner else {throw FlutterCloudBackupError.sessionChanged}
        let client=SharedGatewayClient(identity:{ [weak self] in self?.verifiedDemoIdentity() },verifiedToken:{ [weak self] in
            guard let self, let before=self.verifiedDemoIdentity(),let user=self.auth.currentUser else {return nil}
            let token=try await user.getIDToken()
            guard self.verifiedDemoIdentity()==before else {return nil}
            return .init(identity:before,value:token)
        })
        return .init(client:client,journal:journal,actor:{ [weak self] in self?.verifiedDemoIdentity()?.uid },refreshVerified:{[weak self] route in
            guard let self,let before=self.verifiedDemoIdentity(),self.readProjection.owner==before.uid else {return false}
            do {
                // Fresh server reads (not listeners/cache) before an explicit submission.
                // Gateway transaction still performs authoritative revisions/invariants.
                let required:[FlutterReadCollection]
                switch route {
                case .ledger,.lazyPreview,.lazyPost:required=[.accounts,.transactions,.categories]
                case .category,.categoryMetadata:required=[.categories]
                case .balance,.accountLifecycle,.assetProjection,.backupPreview:required=[.accounts]
                case .budget:required=[.budgets]
                case .shortcut:required=[.shortcuts,.categories,.accounts]
                case .recurringPlan:required=[.recurringPlans,.categories,.accounts]
                }
                for collection in required {
                    let rows=try await self.firestore.collection("users").document(before.uid).collection(collection.rawValue)
                        .order(by:FieldPath.documentID()).limit(to:FlutterReadProjection.cap+1).getDocuments(source:.server)
                    guard self.verifiedDemoIdentity()==before,!rows.metadata.isFromCache,!rows.metadata.hasPendingWrites,
                          rows.documents.count<=FlutterReadProjection.cap else {return false}
                    let mapped=rows.documents.compactMap {FlutterReadRow(uid:before.uid,collection:collection,documentID:$0.documentID,fields:$0.data())}
                    guard mapped.count==rows.documents.count else {return false}
                    self.readProjection.accept(generation:self.readProjection.generation,currentUID:before.uid,collection:collection,
                        cache:false,pending:false,rows:mapped,observedAt:.now)
                }
                self.readObserver?(self.readProjection)
                return self.verifiedDemoIdentity()==before
            } catch {return false}
        })
    }
    #endif
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL
    func beginFlutterReadTrial(expectedUID: String, expectedGoogleSubject: String,
                               onUpdate: @escaping (FlutterReadProjection) -> Void) throws {
        endFlutterReadTrial()
        guard isolatedEmulator, expectedGoogleSubject.hasPrefix("fixture-google-") else { throw FlutterCloudBackupError.sessionChanged }
        try beginRead(expectedUID: expectedUID, expectedGoogleSubject: expectedGoogleSubject, onUpdate: onUpdate)
    }
    #endif

    private func beginRead(expectedUID: String, expectedGoogleSubject: String,
                           onUpdate: @escaping (FlutterReadProjection) -> Void) throws {
        endFlutterReadTrial()
        guard currentUID == expectedUID, let user = auth.currentUser,
              user.providerData.contains(where: { $0.providerID == GoogleAuthProvider.id && $0.uid == expectedGoogleSubject }),
              let generation = readProjection.start(owner: expectedUID)
        else { throw FlutterCloudBackupError.sessionChanged }
        readObserver = onUpdate
        readAuthHandle = auth.addStateDidChangeListener { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.readProjection.generation == generation else { return }
                if self.currentUID != expectedUID || self.auth.currentUser?.providerData.contains(where: {
                    $0.providerID == GoogleAuthProvider.id && $0.uid == expectedGoogleSubject
                }) != true { self.endFlutterReadTrial() }
            }
        }
        for c in FlutterReadCollection.allCases {
            // ID ordering includes malformed legacy docs lacking datetime; limit+1 detects truncation.
            let query = firestore.collection("users").document(expectedUID).collection(c.rawValue)
                .order(by: FieldPath.documentID()).limit(to: FlutterReadProjection.cap + 1)
            readListeners.append(query.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                DispatchQueue.main.async {
                    guard let self, self.readProjection.generation == generation else { return }
                    guard self.currentUID == expectedUID,
                          self.auth.currentUser?.providerData.contains(where: {
                              $0.providerID == GoogleAuthProvider.id && $0.uid == expectedGoogleSubject
                          }) == true else { self.endFlutterReadTrial(); return }
                    // Permission or authentication failures invalidate all visible stale rows.
                    if let failure = error as NSError?, failure.code == 7 || failure.code == 16 {
                        self.endFlutterReadTrial(); return
                    }
                    var rows: [FlutterReadRow]?
                    if let snapshot, error == nil {
                        let mapped = snapshot.documents.compactMap {
                            FlutterReadRow(uid: expectedUID, collection: c, documentID: $0.documentID, fields: $0.data())
                        }
                        if mapped.count == snapshot.documents.count { rows = mapped }
                    }
                    self.readProjection.accept(generation: generation, currentUID: self.currentUID, collection: c,
                        cache: snapshot?.metadata.isFromCache ?? false,
                        pending: snapshot?.metadata.hasPendingWrites ?? false,
                        rows: rows, observedAt: Date())
                    self.readObserver?(self.readProjection)
                }
            })
        }
        onUpdate(readProjection)
    }
    #endif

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
