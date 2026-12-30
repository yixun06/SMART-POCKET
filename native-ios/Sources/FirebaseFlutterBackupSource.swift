#if SMART_POCKET_FIREBASE_BACKUP
import Foundation
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
#if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
import FirebaseAppCheck
#endif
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
    #if SMART_POCKET_NATIVE_DO_UAT_ONLY
    private static let liveProject = NativeDOUATPolicy.projectID
    #else
    private static let liveProject = "smart-pocket-a58e0"
    #endif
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
        #if SMART_POCKET_NATIVE_DO_UAT_ONLY
        guard NativeDOUATPolicy.allowsFirebase(project:options.projectID,app:options.googleAppID,bundle:options.bundleID)
        else{return nil}
        #endif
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

    // The authority-fenced gateway test runs on its own fixed disposable
    // Firestore port. Independent read-only backup/identity test builds keep
    // their original 8080 fixture; no arbitrary caller-supplied host accepted.
    private static var emulatorFirestoreHost:String {
        #if SMART_POCKET_SHARED_GATEWAY_EMULATOR
        "127.0.0.1:18083"
        #else
        "127.0.0.1:8080"
        #endif
    }
    static func openEmulator(projectID: String = "demo-smart-pocket",
                             authHost: String = "127.0.0.1:9099",
                             firestoreHost: String? = nil) throws -> FirebaseFlutterBackupSource {
        #if DEBUG && targetEnvironment(simulator)
        guard projectID == demoProject, authHost == "127.0.0.1:9099",
              (firestoreHost ?? emulatorFirestoreHost) == emulatorFirestoreHost else { throw FlutterCloudBackupError.unavailable }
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
        #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
        AppCheck.setAppCheckProviderFactory(HostedAppAttestProviderFactory(approved:emulator ? nil:HostedGatewayRelease.approved(options:options)))
        #endif
        FirebaseApp.configure(name: name, options: options)
        guard let app = FirebaseApp.app(name: name) else { throw FlutterCloudBackupError.unavailable }
        let auth = Auth.auth(app: app)
        if emulator { auth.useEmulator(withHost: "127.0.0.1", port: 9099) }
        let firestore = Firestore.firestore(app: app)
        let settings = firestore.settings
        settings.cacheSettings = MemoryCacheSettings()
        if emulator {
            settings.host = emulatorFirestoreHost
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
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR && !SMART_POCKET_DO_AUTHORITY_CANDIDATE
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
        #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR && !SMART_POCKET_DO_AUTHORITY_CANDIDATE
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
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        throw FlutterCloudBackupError.unavailable
        #else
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
        #endif
    }

    /// Targeted server-only reads for already existing local account/category
    /// identities; no cloud scan, unknown entities, or overwrite of local icons.
    func downloadMissingIcons(_ assets: [Stage1IconAsset], ownerUID: String) async throws -> [String: Data] {
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        throw FlutterCloudBackupError.unavailable
        #else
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
        #endif
    }
    #endif

    #if SMART_POCKET_PERSONAL_IOS || (DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL)
    // Read-only subscriptions. Every callback revalidates owner and session generation.
    private var readProjection = FlutterReadProjection()
    private var readListeners: [ListenerRegistration] = []
    private var historyPager=FlutterHistoryPager()
    private var historyListener:ListenerRegistration?
    private var historySubject:String?
    private var historyObservedAt:Date?
    private var readAuthHandle: AuthStateDidChangeListenerHandle?
    private var readObserver: ((FlutterReadProjection) -> Void)?
    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    private var doState:DOReadState?
    private var doTask:Task<Void,Never>?
    private var foregroundPoll:Task<Void,Never>?
    private var doRequest=UUID()
    var doCurrentMode:HostedLedgerMode?{doState?.mode}
    #endif

    func endFlutterReadTrial() {
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        foregroundPoll?.cancel();foregroundPoll=nil;doTask?.cancel();doTask=nil;doRequest=UUID();doState=nil
        #endif
        readProjection.clear() // queued callbacks from old subscriptions are ignored
        for listener in readListeners { listener.remove() }
        readListeners.removeAll()
        historyListener?.remove();historyListener=nil;historyPager.clear();historySubject=nil;historyObservedAt=nil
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
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        try beginDORead(expectedUID:config.policy.expectedFirebaseUID,subject:config.policy.expectedGoogleProviderUID,onUpdate:onUpdate)
        #else
        try beginRead(expectedUID: config.policy.expectedFirebaseUID,
                      expectedGoogleSubject: config.policy.expectedGoogleProviderUID, onUpdate: onUpdate)
        #endif
    }
    #endif
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR && !SMART_POCKET_DO_AUTHORITY_CANDIDATE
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
    func readDemoGatewayEpoch() async -> Int64? {
        guard let before=verifiedDemoIdentity(),readProjection.owner==before.uid else{return nil}
        do {
            let control=try await firestore.collection("ledger_authority").document(before.uid).getDocument(source:.server)
            guard verifiedDemoIdentity()==before,control.exists,!control.metadata.isFromCache,
                  !control.metadata.hasPendingWrites,let fields=control.data() else{return nil}
            return GatewayAuthority.gatewayEpoch(fields)
        } catch {return nil}
    }
    func demoCommandService(journal: LiveGatewayJournal) throws -> LiveGatewayCommandService {
        guard verifiedDemoIdentity()?.uid == journal.owner else {throw FlutterCloudBackupError.sessionChanged}
        let client=SharedGatewayClient(identity:{ [weak self] in self?.verifiedDemoIdentity() },verifiedToken:{ [weak self] in
            guard let self, let before=self.verifiedDemoIdentity(),let user=self.auth.currentUser else {return nil}
            let token=try await user.getIDToken()
            guard self.verifiedDemoIdentity()==before else {return nil}
            return .init(identity:before,value:token)
        })
        return .init(client:client,journal:journal,actor:{ [weak self] in self?.verifiedDemoIdentity()?.uid },refreshVerified:{[weak self] envelope in
            guard let self,let before=self.verifiedDemoIdentity(),self.readProjection.owner==before.uid else {return false}
            do {
                // Fresh server reads (not listeners/cache) before an explicit submission.
                // Gateway transaction still performs authoritative revisions/invariants.
                let required:[FlutterReadCollection]
                if envelope.route.requiresEpoch {
                    guard let epoch=await self.readDemoGatewayEpoch(),epoch==envelope.authorityEpoch,
                          self.verifiedDemoIdentity()==before else{return false}
                }
                switch envelope.route {
                case .ledger,.lazyPreview,.lazyPost:required=[.accounts,.categories]
                case .shortcutLedger,.shortcutLazyLedger:required=[.accounts,.categories,.shortcuts]
                case .category,.categoryMetadata:required=[.categories]
                case .balance,.accountLifecycle,.accountMetadata,.assetProjection,.backupPreview:required=[.accounts]
                case .budget:required=[.budgets]
                case .shortcut:required=[.shortcuts,.categories,.accounts]
                case .recurringPlan,.recurringMigration,.recurringMigrationPreview:required=[.recurringPlans,.categories,.accounts]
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
                if envelope.route.requiresEpoch {
                    guard let fresh=await self.readDemoGatewayEpoch(),fresh==envelope.authorityEpoch else{return false}
                }
                return self.verifiedDemoIdentity()==before
            } catch {return false}
        })
    }
    #endif
    #if SMART_POCKET_PERSONAL_IOS && SMART_POCKET_HOSTED_GATEWAY_CANDIDATE && canImport(FirebaseAppCheck)
    private func hostedSession()->HostedGatewaySession?{
        guard !isolatedEmulator,let app=auth.app,let release=HostedGatewayRelease.approved(options:app.options),
              let owner=GoogleDeviceAcceptanceConfiguration.load(),release.bundleID==owner.bundleID,
              release.appID==owner.googleAppID else{return nil}
        return .init(release:release,auth:auth,firestore:firestore,expectedUID:owner.policy.expectedFirebaseUID,
            expectedGoogleUID:owner.policy.expectedGoogleProviderUID,currentReadIdentity:{[weak self] in
                guard let self,let uid=self.currentUID,self.readProjection.owner==uid else{return nil}
                return .init(uid:uid,generation:self.readProjection.generation.uuidString)
            })
    }
    var hostedGatewayCandidateConfigured:Bool{hostedSession()?.identity() != nil}
    // This compile-opt-in build is an explicit shared-ledger choice, even when
    // the bundled Worker approval is missing/invalid/disabled. No local fallback.
    var hostedUnifiedSelectionRequested:Bool{!isolatedEmulator}
    // Distinguish explicit bundled shared selection from a temporary frozen or
    // unavailable gateway. A selected shared build never falls back to old local writes.
    var hostedUnifiedSelectionApproved:Bool{
        guard !isolatedEmulator,let app=auth.app,let approved=HostedGatewayRelease.approved(options:app.options),
              let owner=GoogleDeviceAcceptanceConfiguration.load(),approved.appID==owner.googleAppID,
              approved.bundleID==owner.bundleID,currentUID==owner.policy.expectedFirebaseUID else{return false}
        return auth.currentUser?.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==owner.policy.expectedGoogleProviderUID})==true
    }
    func readHostedGatewayAccess()async->GatewayReviewAuthority?{
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        guard let session=hostedSession(),let before=session.identity(),let old=doState,let fresh=await session.doState(),session.identity()==before,fresh==old else{scheduleDORefresh();return nil}
        return .init(epoch:fresh.authorityEpoch,hostedBinding:session.release.binding(mode:fresh.mode))
        #else
        return await hostedSession()?.access()
        #endif
    }
    func hostedCommandService(journal:LiveGatewayJournal)throws->LiveGatewayCommandService{
        guard let session=hostedSession(),session.identity()?.uid==journal.owner else{throw FlutterCloudBackupError.sessionChanged}
        let client=SharedGatewayClient(identity:{session.identity()},verifiedToken:{try await session.token()},endpoint:.hosted(session.release))
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        return .init(client:client,journal:journal,actor:{session.identity()?.uid},refreshVerified:{[weak self] envelope in
            guard let self,let before=session.identity(),let old=self.doState,let fresh=await session.doState(),session.identity()==before,
                  fresh==old, envelope.hostedReviewedEpoch==fresh.authorityEpoch,
                  envelope.hostedBinding==session.release.binding(mode:fresh.mode) else{self?.scheduleDORefresh();return false}
            return true // exact command revisions are checked atomically by the sole DO authority
        },onConfirmed:{[weak self] in if let self {self.scheduleDORefresh()}})
        #else
        return .init(client:client,journal:journal,actor:{session.identity()?.uid},refreshVerified:{[weak self] envelope in
            guard let self,let before=session.identity(),let access=await session.access(),
                  access.matches(epoch:envelope.hostedReviewedEpoch,binding:envelope.hostedBinding) else{return false}
            do {
                let required:[FlutterReadCollection]
                switch envelope.route {
                case .ledger,.lazyPreview,.lazyPost:required=[.accounts,.categories]
                case .shortcutLedger,.shortcutLazyLedger:required=[.accounts,.categories,.shortcuts]
                case .category,.categoryMetadata:required=[.categories]
                case .balance,.accountLifecycle,.accountMetadata,.assetProjection,.backupPreview:required=[.accounts]
                case .budget:required=[.budgets]
                case .shortcut:required=[.shortcuts,.categories,.accounts]
                case .recurringPlan,.recurringMigration,.recurringMigrationPreview:required=[.recurringPlans,.categories,.accounts]
                }
                for collection in required {
                    let rows=try await self.firestore.collection("users").document(before.uid).collection(collection.rawValue)
                        .order(by:FieldPath.documentID()).limit(to:FlutterReadProjection.cap+1).getDocuments(source:.server)
                    guard session.identity()==before,!rows.metadata.isFromCache,!rows.metadata.hasPendingWrites,rows.documents.count<=FlutterReadProjection.cap else{return false}
                    let mapped=rows.documents.compactMap{FlutterReadRow(uid:before.uid,collection:collection,documentID:$0.documentID,fields:$0.data())}
                    guard mapped.count==rows.documents.count else{return false}
                    self.readProjection.accept(generation:self.readProjection.generation,currentUID:before.uid,collection:collection,
                        cache:false,pending:false,rows:mapped,observedAt:.now)
                }
                // Only targeted transaction read: never infer a ledger's total
                // from history pages, and never reject an exact replay merely
                // because the row now exists or was already deleted.
                if let id=envelope.transactionDocumentID{
                    let row=try await self.firestore.collection("users").document(before.uid).collection("transactions").document(id).getDocument(source:.server)
                    guard session.identity()==before,!row.metadata.isFromCache,!row.metadata.hasPendingWrites else{return false}
                    if row.exists {guard row.data()?["user_id"] as? String==before.uid else{return false}}
                }
                self.readObserver?(self.readProjection)
                guard let fresh=await session.access(),session.identity()==before else{return false}
                return fresh.matches(epoch:envelope.hostedReviewedEpoch,binding:envelope.hostedBinding)
            }catch{return false}
        })
        #endif
    }
    #endif
    #if DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL && !SMART_POCKET_DO_AUTHORITY_CANDIDATE
    func beginFlutterReadTrial(expectedUID: String, expectedGoogleSubject: String,
                               onUpdate: @escaping (FlutterReadProjection) -> Void) throws {
        endFlutterReadTrial()
        guard isolatedEmulator, expectedGoogleSubject.hasPrefix("fixture-google-") else { throw FlutterCloudBackupError.sessionChanged }
        try beginRead(expectedUID: expectedUID, expectedGoogleSubject: expectedGoogleSubject, onUpdate: onUpdate)
    }
    #endif


    #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
    func navigateHistory(next:Bool){
        guard let state=doState,currentUID==state.owner,let request=historyPager.navigate(next:next) else{return}
        let generation=readProjection.generation, ticket=UUID();doRequest=ticket;doTask?.cancel()
        readProjection.acceptHistoryPage(generation:generation,currentUID:state.owner,ordinal:request.ordinal,hasPrevious:historyPager.hasPrevious,hasNext:false,availability:.waiting,rows:[],observedAt:nil)
        readObserver?(readProjection)
        doTask=Task{[weak self] in
            guard let self,let session=self.hostedSession(),let identity=session.identity() else{return}
            let page=await session.doReader().page(state:state,collection:.transactions,after:request.after,limit:100,timestamp:{Timestamp(seconds:$0,nanoseconds:$1)})
            guard !Task.isCancelled,self.doRequest==ticket,self.readProjection.generation==generation,session.identity()==identity else{return}
            self.historyPager.acceptDO(request,currentOwner:self.currentUID,page:page)
            guard page != nil else{self.doInvalidate(generation:generation,owner:state.owner);return}
            self.readProjection.acceptHistoryPage(generation:generation,currentUID:state.owner,ordinal:request.ordinal,hasPrevious:self.historyPager.hasPrevious,hasNext:self.historyPager.hasNext,availability:.serverObserved,rows:self.historyPager.rows,observedAt:.now)
            self.readObserver?(self.readProjection)
        }
    }
    private func beginDORead(expectedUID:String,subject:String,onUpdate:@escaping(FlutterReadProjection)->Void)throws{
        endFlutterReadTrial()
        guard currentUID==expectedUID,auth.currentUser?.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==subject})==true,
              let generation=readProjection.start(owner:expectedUID) else{throw FlutterCloudBackupError.sessionChanged}
        readObserver=onUpdate
        readAuthHandle=auth.addStateDidChangeListener{[weak self] _,_ in
            DispatchQueue.main.async {
                guard let self,self.readProjection.generation==generation else{return}
                if self.currentUID != expectedUID || self.auth.currentUser?.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==subject}) != true{self.endFlutterReadTrial()}
            }
        }
        onUpdate(readProjection);scheduleDORefresh();setDOForeground(true)
    }
    // Free-tier conservative polling: one lightweight state read per 30s,
    // only while the original shared screen is active; full refresh only if
    // version changes. No background subscription or Firestore fallback.
    func setDOForeground(_ active:Bool){
        foregroundPoll?.cancel();foregroundPoll=nil
        guard active,readProjection.owner != nil else{return}
        foregroundPoll=Task{[weak self] in
            while !Task.isCancelled {
                do{try await Task.sleep(nanoseconds:30_000_000_000)}catch{return}
                guard !Task.isCancelled,let self else{return}
                guard let old=self.doState,let session=self.hostedSession(),let identity=session.identity() else{continue}
                let fresh=await session.doState()
                guard !Task.isCancelled,session.identity()==identity,self.doState==old else{continue}
                if let fresh,fresh != old {self.scheduleDORefresh()}
                else if fresh==nil {self.doInvalidate(generation:self.readProjection.generation,owner:old.owner)}
            }
        }
    }
    func scheduleDORefresh(){
        guard let owner=readProjection.owner,currentUID==owner else{return}
        let generation=readProjection.generation,ticket=UUID();doRequest=ticket;doTask?.cancel()
        doInvalidate(generation:generation,owner:owner)
        doTask=Task{[weak self] in guard let self else{return};await self.reloadDO(generation:generation,owner:owner,ticket:ticket)}
    }
    private func doInvalidate(generation:UUID,owner:String){
        guard readProjection.generation==generation,currentUID==owner else{return}
        doState=nil;historyPager.clear()
        for c in FlutterReadCollection.allCases{readProjection.accept(generation:generation,currentUID:owner,collection:c,cache:false,pending:false,rows:nil,observedAt:.now)}
        readObserver?(readProjection)
    }
    private func reloadDO(generation:UUID,owner:String,ticket:UUID)async{
        guard let session=hostedSession(),let identity=session.identity(),let state=await session.doState() else{if doRequest==ticket{doInvalidate(generation:generation,owner:owner)};return}
        let reader=session.doReader()
        func current()->Bool{!Task.isCancelled && doRequest==ticket && readProjection.generation==generation && session.identity()==identity}
        guard current(),state.owner==owner else{return}
        guard await reader.profile(state:state) != nil,current() else{if current(){doInvalidate(generation:generation,owner:owner)};return}
        var next=readProjection
        for c in FlutterReadCollection.allCases where c != .transactions {
            var all:[FlutterReadRow]=[],cursor:String?=nil
            repeat {
                guard current(),let page=await reader.page(state:state,collection:c,after:cursor,limit:100,timestamp:{Timestamp(seconds:$0,nanoseconds:$1)}),current() else{if current(){doInvalidate(generation:generation,owner:owner)};return}
                all+=page.rows;cursor=page.nextAfter
                if all.count>FlutterReadProjection.cap || (all.count==FlutterReadProjection.cap && cursor != nil){doInvalidate(generation:generation,owner:owner);return}
            }while cursor != nil
            next.accept(generation:generation,currentUID:owner,collection:c,cache:false,pending:false,rows:all,observedAt:.now)
        }
        guard current(),let first=await reader.page(state:state,collection:.transactions,after:nil,limit:100,timestamp:{Timestamp(seconds:$0,nanoseconds:$1)}),current(),
              await reader.state()==state,current() else{if current(){doInvalidate(generation:generation,owner:owner)};return}
        guard let page=historyPager.start(owner:owner) else{return}
        historyPager.acceptDO(page,currentOwner:owner,page:first)
        next.acceptHistoryPage(generation:generation,currentUID:owner,ordinal:1,hasPrevious:false,hasNext:historyPager.hasNext,availability:.serverObserved,rows:historyPager.rows,observedAt:.now)
        // Publish atomically only after every page shares the same snapshot and mode.
        doState=state;readProjection=next;readObserver?(next)
    }
    #else
    func navigateHistory(next:Bool) {
        guard let subject=historySubject,let owner=readProjection.owner,currentUID==owner,
              auth.currentUser?.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==subject})==true,
              let page=historyPager.navigate(next:next) else{return}
        historyObservedAt=nil
        readProjection.acceptHistoryPage(generation:readProjection.generation,currentUID:owner,ordinal:page.ordinal,
            hasPrevious:historyPager.hasPrevious,hasNext:false,availability:.waiting,rows:[],observedAt:nil)
        readObserver?(readProjection)
        attachHistoryPage(page,readGeneration:readProjection.generation,subject:subject)
    }
    private func attachHistoryPage(_ page:FlutterHistoryPager.Request,readGeneration:UUID,subject:String) {
        historyListener?.remove()
        var query=firestore.collection("users").document(page.owner).collection("transactions")
            .order(by:FieldPath.documentID()).limit(to:FlutterHistoryPager.pageSize+1)
        if let cursor=page.after{query=query.start(after:[cursor])}
        historyListener=query.addSnapshotListener(includeMetadataChanges:true){[weak self] snapshot,error in
            DispatchQueue.main.async {
                guard let self,self.readProjection.generation==readGeneration,self.historyPager.request==page else{return}
                guard self.currentUID==page.owner,self.auth.currentUser?.providerData.contains(where:{$0.providerID==GoogleAuthProvider.id && $0.uid==subject})==true else{self.endFlutterReadTrial();return}
                if let failure=error as NSError?,failure.code==7 || failure.code==16{self.endFlutterReadTrial();return}
                var rows:[FlutterReadRow]?
                if let snapshot,error==nil{
                    let mapped=snapshot.documents.compactMap{FlutterReadRow(uid:page.owner,collection:.transactions,documentID:$0.documentID,fields:$0.data())}
                    if mapped.count==snapshot.documents.count {rows=mapped}
                }
                self.historyPager.accept(page,currentOwner:self.currentUID,cache:snapshot?.metadata.isFromCache ?? false,
                    pending:snapshot?.metadata.hasPendingWrites ?? false,observed:rows)
                let state:FlutterReadAvailability
                switch self.historyPager.availability{
                case .waiting:state = .waiting
                case .verifiedPage:state = .serverObserved;self.historyObservedAt = .now
                case .stalePage:state = .cached
                case .unavailable:state = .unavailable;self.historyObservedAt=nil
                }
                self.readProjection.acceptHistoryPage(generation:readGeneration,currentUID:self.currentUID,ordinal:page.ordinal,
                    hasPrevious:self.historyPager.hasPrevious,hasNext:self.historyPager.hasNext,availability:state,
                    rows:self.historyPager.rows,observedAt:self.historyObservedAt)
                self.readObserver?(self.readProjection)
            }
        }
    }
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
        // Transaction history is intentionally independently paged. Other
        // bounded collections retain the existing complete-snapshot guard.
        historySubject=expectedGoogleSubject
        if let first=historyPager.start(owner:expectedUID){attachHistoryPage(first,readGeneration:generation,subject:expectedGoogleSubject)}
        for c in FlutterReadCollection.allCases where c != .transactions {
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
    #endif // DO candidate vs legacy Firestore adapter
    #endif

    func latestBackup() async throws -> FlutterCloudBackupDocument? {
        #if SMART_POCKET_DO_AUTHORITY_CANDIDATE
        throw FlutterCloudBackupError.unavailable
        #else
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
        #endif
    }
}
#endif
