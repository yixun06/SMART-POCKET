import CoreFoundation
import Foundation
import XCTest
@testable import SmartPocketFirebaseEmulatorHost

final class FirebaseEmulatorPreflightTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testLatestBackupOwnerRulesAndLocalRestore() async throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.yixun.smartpocket.firebaseemulatorhost")
        XCTAssertNil(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"))
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.openEmulator(projectID: "smart-pocket-a58e0"))
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.openEmulator(authHost: "192.0.2.1:9099"))
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.openEmulator(firestoreHost: "192.0.2.1:8080"))
        let a = try await createUser("a")
        let b = try await createUser("b")
        XCTAssertNotEqual(a.uid, b.uid)

        // Put the newer backup first and give it the earlier document ID.
        try await seed("a-latest", for: a, at: "2026-12-24T12:00:00Z", timeout: 30)
        try await seed("z-older", for: a, at: "2026-12-23T12:00:00Z")
        let before = try await snapshot(a)
        try await assertWrongOwnerDenied(owner: a, reader: b)

        let source = try FirebaseFlutterBackupSource.openEmulator()
        defer { try? source.signOut() }

        let uidB = try await signIn(b, label: "B", using: source)
        XCTAssertEqual(uidB, b.uid)
        let backupB = try await source.latestBackup()
        XCTAssertNil(backupB)

        let uidA = try await signIn(a, label: "A", using: source)
        XCTAssertEqual(uidA, a.uid)
        let latest = try await source.latestBackup()
        XCTAssertEqual(latest?.id, "a-latest")

        let suite = "FirebaseEmulatorPreflight." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Stage1Store(defaults: defaults)
        // Match SmartPocketApp.onAppear: a fresh persisted ledger must complete
        // its existing category/shortcut/budget/recurrence initialization
        // before the user can open the cloud backup and restore.
        var original = try store.load()
        if original.categories == nil { try original.initializeCategories() }
        if original.shortcuts == nil { try original.initializeShortcuts(seedPreviewExamples: true) }
        if original.monthlyBudgets == nil { try original.initializeBudgets() }
        if original.recurringPlans == nil { try original.initializeRecurrences() }
        try store.save(original)
        XCTAssertEqual(try store.load(), original)
        _ = try Stage1NativeBackup(ledger: original).validated()
        let originalBytes = try XCTUnwrap(defaults.data(forKey: Stage1Store.key))
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))

        // Cancel by discarding the review, without invoking the restore callback.
        do {
            let loaded = try await FlutterCloudBackupPreview.load(from: source, for: uidA, sourceTimeZone: utc)
            let review = try XCTUnwrap(loaded)
            XCTAssertEqual(review.summary.accountCount, 2)
            XCTAssertEqual(review.summary.transactionCount, 4)
            XCTAssertEqual(review.summary.totalMinor, 5700)
            XCTAssertEqual(review.summary.exportedAt, ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z"))
            let ids = try XCTUnwrap(review.backup.ledger.flutterMigrationArchive?.sourceIDs["accounts"])
            let cash = try XCTUnwrap(ids["cash"])
            let savings = try XCTUnwrap(ids["saving"])
            XCTAssertEqual(try review.backup.ledger.balances(), [cash: 1950, savings: 3750])
        }
        XCTAssertEqual(defaults.data(forKey: Stage1Store.key), originalBytes)
        XCTAssertNil(defaults.data(forKey: Stage1Store.preRestoreRecoveryKey))

        let loaded = try await FlutterCloudBackupPreview.load(from: source, for: uidA, sourceTimeZone: utc)
        let review = try XCTUnwrap(loaded)
        let result = try review.confirm(using: source, replacing: original) { backup, expected in
            do {
                _ = try store.restoreNativeBackup(backup, replacing: expected)
                return nil
            } catch {
                return String(describing: error)
            }
        }
        XCTAssertNil(result)
        XCTAssertEqual(try store.load(), review.backup.ledger)
        XCTAssertEqual(defaults.data(forKey: Stage1Store.preRestoreRecoveryKey), originalBytes)

        let after = try await snapshot(a)
        XCTAssertEqual(after, before, "Backup collection contents and update times changed")
    }

    @MainActor
    func testSeededGoogleProviderKeepsOriginalUIDAndOwnerBoundary() async throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.yixun.smartpocket.firebaseemulatorhost")
        XCTAssertNil(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"))
        let (a, aGoogleToken) = try await createGoogleFixture("a")
        let (b, bGoogleToken) = try await createGoogleFixture("b")
        XCTAssertNotEqual(a.uid, b.uid)
        try await seed("a-latest", for: a, at: "2026-12-24T12:00:00Z", timeout: 30)
        try await seed("z-older", for: a, at: "2026-12-23T12:00:00Z")
        let before = try await snapshot(a)
        try await assertWrongOwnerDenied(owner: a, reader: b)
        let source = try FirebaseFlutterBackupSource.openEmulator()
        defer { try? source.signOut() }

        func subject(_ token: String) throws -> String {
            let fields = try JSONSerialization.jsonObject(with: Data(token.utf8)) as? [String: Any]
            return try XCTUnwrap(fields?["sub"] as? String)
        }
        let aSubject = try subject(aGoogleToken)
        let bSubject = try subject(bGoogleToken)
        let uidA = try await source.signInSeededGoogleFixture(idToken: aGoogleToken, expectedUID: a.uid, expectedGoogleSubject: aSubject)
        XCTAssertEqual(uidA, a.uid)
        let latest = try await source.latestBackup()
        XCTAssertEqual(latest?.id, "a-latest")
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let loaded = try await FlutterCloudBackupPreview.load(from: source, for: uidA, sourceTimeZone: utc)
        let review = try XCTUnwrap(loaded)
        XCTAssertEqual(review.summary.totalMinor, 5700)
        XCTAssertEqual(review.summary.accountCount, 2)
        XCTAssertEqual(review.summary.transactionCount, 4)

        // Another existing Google identity must not be mistaken for A.
        do {
            _ = try await source.signInSeededGoogleFixture(idToken: bGoogleToken, expectedUID: a.uid, expectedGoogleSubject: aSubject)
            XCTFail("Wrong Google UID was accepted.")
        } catch GoogleDeviceAcceptanceError.wrongGoogleAccount {
            XCTAssertNil(source.currentUID)
        }
        let uidB = try await source.signInSeededGoogleFixture(idToken: bGoogleToken, expectedUID: b.uid, expectedGoogleSubject: bSubject)
        XCTAssertEqual(uidB, b.uid)
        let backupB = try await source.latestBackup()
        XCTAssertNil(backupB)
        try source.signOut()
        XCTAssertNil(source.currentUID)
        let after = try await snapshot(a)
        XCTAssertEqual(before, after, "Google fixture read changed owner backup contents or update times")
    }

    private func createGoogleFixture(_ label: String) async throws -> (User, String) {
        let subject = "fixture-google-" + label + "-" + UUID().uuidString.lowercased()
        let email = subject + "@example.invalid"
        let fixture: [String: Any] = ["sub": subject, "email": email, "email_verified": true]
        let tokenData = try JSONSerialization.data(withJSONObject: fixture, options: .sortedKeys)
        let googleToken = try XCTUnwrap(String(data: tokenData, encoding: .utf8))
        var post = URLComponents()
        post.queryItems = [
            URLQueryItem(name: "id_token", value: googleToken),
            URLQueryItem(name: "providerId", value: "google.com")
        ]
        let result = try await request(
            "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=demo-placeholder",
            stage: "Google provider demo fixture", method: "POST",
            body: ["postBody": try XCTUnwrap(post.percentEncodedQuery), "requestUri": "http://localhost", "returnSecureToken": true]
        )
        let uid = try XCTUnwrap(result["localId"] as? String)
        XCTAssertFalse(uid.isEmpty || uid.contains("/"))
        XCTAssertEqual(result["isNewUser"] as? Bool, true)
        let user = try User(uid: uid, email: email, password: "", token: XCTUnwrap(result["idToken"] as? String))
        return (user, googleToken)
    }

    private struct User {
        let uid: String
        let email: String
        let password: String
        let token: String
    }

    private let documents = "http://127.0.0.1:8080/v1/projects/demo-smart-pocket/databases/(default)/documents"
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    private func createUser(_ label: String) async throws -> User {
        let email = "fixture-\(label)-\(UUID().uuidString.lowercased())@example.invalid"
        let password = UUID().uuidString
        let json = try await request(
            "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-placeholder",
            stage: "Auth fixture signup", method: "POST",
            body: ["email": email, "password": password, "returnSecureToken": true]
        )
        let uid = try XCTUnwrap(json["localId"] as? String)
        XCTAssertFalse(uid.isEmpty || uid.contains("/"))
        return try User(uid: uid, email: email, password: password, token: XCTUnwrap(json["idToken"] as? String))
    }

    private func seed(_ id: String, for owner: User, at timestamp: String, timeout: TimeInterval = 15) async throws {
        var payload = flutterSchema2BackupFixture(uid: owner.uid)
        payload["exported_at"] = timestamp
        let fields: [String: Any] = [
            "_id": ["stringValue": id],
            "user_id": ["stringValue": owner.uid],
            "created_at": ["timestampValue": timestamp],
            "updated_at": ["timestampValue": timestamp],
            "schema_version": ["integerValue": "2"],
            "account_count": ["integerValue": "2"],
            "transaction_count": ["integerValue": "4"],
            "payload": try firestoreValue(payload)
        ]
        _ = try await request("\(documents)/users/\(owner.uid)/backups?documentId=\(id)",
                              stage: "Firestore fixture write \(id)", method: "POST",
                              token: owner.token, body: ["fields": fields], timeout: timeout)
    }

    private func assertWrongOwnerDenied(owner: User, reader: User) async throws {
        let response = try await request("\(documents)/users/\(owner.uid):runQuery",
                                         stage: "Firestore wrong-owner query", method: "POST", token: reader.token, body: ["structuredQuery": [
            "from": [["collectionId": "backups"]],
            "orderBy": [["field": ["fieldPath": "created_at"], "direction": "DESCENDING"]],
            "limit": 1
        ]], status: 403)
        XCTAssertEqual((response["error"] as? [String: Any])?["status"] as? String, "PERMISSION_DENIED")
    }

    private func snapshot(_ owner: User) async throws -> Data {
        let result = try await request("\(documents)/users/\(owner.uid)/backups?orderBy=__name__",
                                       stage: "Firestore owner snapshot", token: owner.token)
        let backups = try XCTUnwrap(result["documents"] as? [[String: Any]])
        XCTAssertEqual(backups.count, 2)
        for backup in backups { XCTAssertNotNil(backup["updateTime"]) }
        return try JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
    }

    @MainActor
    private func signIn(_ user: User, label: String, using source: FirebaseFlutterBackupSource) async throws -> String {
        do {
            let uid = try await source.signIn(email: user.email, password: user.password)
            print("Simulator Apple SDK sign-in \(label) succeeded")
            return uid
        } catch {
            let sdkError = error as NSError
            let missingEntitlement = sdkError.localizedFailureReason?.contains("(-34018)") == true
            XCTFail("Simulator Apple SDK sign-in \(label): \(sdkError.domain) \(sdkError.code), missing keychain entitlement: \(missingEntitlement)")
            throw NSError(domain: sdkError.domain, code: sdkError.code)
        }
    }

    private func request(_ address: String, stage: String, method: String = "GET", token: String? = nil,
                         body: [String: Any]? = nil, status: Int = 200,
                         timeout: TimeInterval = 15) async throws -> [String: Any] {
        let url = try XCTUnwrap(URL(string: address))
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let networkError = error as NSError
            XCTFail("Simulator REST \(stage): \(networkError.domain) \(networkError.code)")
            throw NSError(domain: networkError.domain, code: networkError.code)
        }
        let httpStatus = try XCTUnwrap((response as? HTTPURLResponse)?.statusCode)
        XCTAssertEqual(httpStatus, status, "Simulator REST \(stage)")
        print("Simulator REST \(stage): HTTP \(httpStatus)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func firestoreValue(_ value: Any) throws -> [String: Any] {
        switch value {
        case let map as [String: Any]:
            return ["mapValue": ["fields": try map.mapValues(firestoreValue)]]
        case let array as [Any]:
            return ["arrayValue": ["values": try array.map(firestoreValue)]]
        case let string as String:
            return ["stringValue": string]
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return ["booleanValue": number.boolValue]
            }
            if ["f", "d"].contains(String(cString: number.objCType)) {
                return ["doubleValue": number.doubleValue]
            }
            return ["integerValue": number.stringValue]
        default:
            throw FlutterCloudBackupError.invalidBackup
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

#if DEBUG && targetEnvironment(simulator) && SMART_POCKET_LIVE_READ_TRIAL
import FirebaseFirestore

extension FirebaseEmulatorPreflightTests {
    @MainActor
    func testLiveReadProjectionSyntheticOwnerSwitch() async throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.yixun.smartpocket.firebaselivereadtrial")
        XCTAssertNil(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"))
        XCTAssertNil(Bundle.main.url(forResource: "GoogleDeviceAcceptance", withExtension: "plist"))
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.open())
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.openEmulator(projectID: "smart-pocket-a58e0"))
        XCTAssertThrowsError(try FirebaseFlutterBackupSource.openEmulator(firestoreHost: "192.0.2.1:8080"))
        let (a, tokenA) = try await createGoogleFixture("read-a")
        let (b, tokenB) = try await createGoogleFixture("read-b")
        XCTAssertNotEqual(a.uid,b.uid)

        func subject(_ token: String) throws -> String {
            let value = try JSONSerialization.jsonObject(with: Data(token.utf8)) as? [String:Any]
            return try XCTUnwrap(value?["sub"] as? String)
        }
        let subjectA = try subject(tokenA), subjectB = try subject(tokenB)
        func url(_ user: User, _ path: String) -> String { "\(documents)/users/\(user.uid)/\(path)" }

        // REST writes seed only the isolated synthetic owners. The actual
        // Firebase iOS listener must never generate a financial write.
        let accountA = url(a,"accounts/default_cash"), accountB = url(b,"accounts/default_cash")
        func cash(_ owner: User, _ label: String, _ balance: Double) -> [String: Any] {
            ["fields": ["_id": ["stringValue":"default_cash"], "user_id": ["stringValue":owner.uid],
                        "name": ["stringValue":label], "balance":["doubleValue":balance],
                        "type":["stringValue":"cash"], "future_field":["mapValue":["fields":["version":["integerValue":"2"]]]]]]
        }
        _ = try await request(accountA,stage:"seed synthetic cash A",method:"PATCH",token:a.token,body:cash(a,"Fixture A",100.5),timeout:30)
        _ = try await request(accountB,stage:"seed synthetic cash B",method:"PATCH",token:b.token,body:cash(b,"Fixture B",3.25))
        _ = try await request(url(a,"categories/fixture-food"),stage:"seed synthetic category",method:"PATCH",token:a.token,body:[
            "fields":["_id":["stringValue":"fixture-food"],"name":["stringValue":"Fixture food"]]])
        _ = try await request(url(a,"asset_profiles/main"),stage:"seed synthetic asset mode",method:"PATCH",token:a.token,body:[
            "fields":["_id":["stringValue":"main"],"mode":["stringValue":"detailed"],"total_asset":["doubleValue":100.5]]])
        _ = try await request(url(a,"transactions/legacy_no_date"),stage:"seed synthetic legacy row",method:"PATCH",token:a.token,body:[
            "fields":["_id":["stringValue":"legacy_no_date"],"amount":["doubleValue":0.125]]])
        _ = try await request(accountA,stage:"reject synthetic wrong owner",token:b.token,status:403)
        func frozen(_ user: User) async throws -> Data {
            var snapshots = [String:Any]()
            for name in ["accounts","transactions","categories","asset_profiles"] {
                snapshots[name] = try await request(url(user,name+"?orderBy=__name__"),stage:"read-only fixture snapshot",token:user.token)
            }
            return try JSONSerialization.data(withJSONObject:snapshots,options:.sortedKeys)
        }
        let seededA = try await frozen(a)
        let seededB = try await frozen(b)
        let source = try FirebaseFlutterBackupSource.openEmulator()
        defer { try? source.signOut() }
        var latest = FlutterReadProjection()
        // Poll only UI-independent observed state, never a new Firestore request.
        func waitFor(_ label: String, _ predicate: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + 30
            while !predicate() {
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    XCTFail("Projection did not reach \(label)"); throw FlutterCloudBackupError.invalidBackup
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        func rows(_ c: FlutterReadCollection) -> [FlutterReadRow] {
            guard latest.slices[c]?.availability == .serverObserved else { return [] }
            return latest.slices[c]?.rows ?? []
        }
        XCTAssertThrowsError(try source.beginFlutterReadTrial(expectedUID:a.uid,expectedGoogleSubject:subjectA,onUpdate:{ _ in }))
        let uidA = try await source.signInSeededGoogleFixture(idToken:tokenA,expectedUID:a.uid,expectedGoogleSubject:subjectA)
        XCTAssertEqual(uidA,a.uid)
        XCTAssertThrowsError(try source.beginFlutterReadTrial(expectedUID:b.uid,expectedGoogleSubject:subjectB,onUpdate:{ _ in }))
        try source.beginFlutterReadTrial(expectedUID:a.uid,expectedGoogleSubject:subjectA,onUpdate:{ latest = $0 })
        try await waitFor("A account + legacy") {
            latest.owner == a.uid && rows(.accounts).count == 1 && rows(.transactions).count == 1
        }
        let keyA = try XCTUnwrap(rows(.accounts).first?.key)
        XCTAssertEqual(keyA.documentID,"default_cash")
        XCTAssertEqual((rows(.accounts).first?.fields["balance"] as? NSNumber)?.doubleValue,100.5)
        XCTAssertNotNil(rows(.accounts).first?.fields["future_field"])
        XCTAssertTrue(rows(.transactions).first?.issues.contains("missing_datetime") == true)
        XCTAssertTrue(rows(.transactions).first?.issues.contains("subcent_amount") == true)
        try await waitFor("categories and asset mode") { rows(.categories).count == 1 && rows(.assetProfiles).count == 1 }
        let afterInitialReads = try await frozen(a)
        XCTAssertEqual(seededA,afterInitialReads,"Initial SDK reads must not modify A.")
        // Simulate one external platform posting using one atomic Firestore
        // REST commit, authenticated as the synthetic owner.
        let prefix = "projects/demo-smart-pocket/databases/(default)/documents/users/\(a.uid)"
        _ = try await request("\(documents):commit",stage:"atomic synthetic posting",method:"POST",token:a.token,body:["writes":[
            ["update":["name":"\(prefix)/accounts/default_cash","fields":["balance":["doubleValue":95.5]]],
             "updateMask":["fieldPaths":["balance"]]],
            ["update":["name":"\(prefix)/transactions/synthetic_tx","fields":[
                "_id":["stringValue":"synthetic_tx"],"user_id":["stringValue":a.uid],"account_id":["stringValue":"default_cash"],
                "category_id":["stringValue":"fixture-food"],"type":["stringValue":"expense"],
                "amount":["doubleValue":5.0],"datetime":["timestampValue":"2026-12-19T09:01:00.123456Z"]]]]
        ]])
        let afterExternalPosting = try await frozen(a)
        try await waitFor("A balance 95.50 and posted transaction") {
            rows(.transactions).count == 2 && (rows(.accounts).first?.fields["balance"] as? NSNumber)?.doubleValue == 95.5
        }
        XCTAssertEqual(rows(.accounts).first?.key,keyA)
        let receipt = try XCTUnwrap(rows(.transactions).first(where: {$0.key.documentID == "synthetic_tx"}))
        XCTAssertEqual((receipt.fields["datetime"] as? Timestamp)?.nanoseconds,123456000)
        XCTAssertEqual((receipt.fields["amount"] as? NSNumber)?.doubleValue,5.0)

        let before = try await frozen(a)
        XCTAssertEqual(afterExternalPosting,before,"Receiving a live posting must not write anything.")
        let originalGeneration = latest.generation
        try source.signOut()
        XCTAssertNil(latest.owner)
        XCTAssertTrue(latest.slices.isEmpty)
        XCTAssertNotEqual(latest.generation,originalGeneration)
        XCTAssertThrowsError(try source.beginFlutterReadTrial(expectedUID:a.uid,expectedGoogleSubject:subjectA,onUpdate:{ _ in }))
        let uidB = try await source.signInSeededGoogleFixture(idToken:tokenB,expectedUID:b.uid,expectedGoogleSubject:subjectB)
        XCTAssertEqual(uidB,b.uid)
        XCTAssertThrowsError(try source.beginFlutterReadTrial(expectedUID:a.uid,expectedGoogleSubject:subjectA,onUpdate:{ _ in }))
        try source.beginFlutterReadTrial(expectedUID:b.uid,expectedGoogleSubject:subjectB,onUpdate:{ latest = $0 })
        try await waitFor("B account and confirmed empty transactions") {
            latest.owner == b.uid && rows(.accounts).count == 1 &&
                latest.slices[.transactions]?.availability == .serverObserved
        }
        let keyB = try XCTUnwrap(rows(.accounts).first?.key)
        XCTAssertEqual(keyB.documentID,keyA.documentID)
        XCTAssertNotEqual(keyB,keyA)
        XCTAssertTrue(rows(.transactions).isEmpty)
        XCTAssertEqual((rows(.accounts).first?.fields["balance"] as? NSNumber)?.doubleValue,3.25)
        let afterSwitchB = try await frozen(b)
        XCTAssertEqual(seededB,afterSwitchB,"Owner switch must never mutate B.")
        // Mutation of A while B is observing must never surface as B.
        _ = try await request(accountA+"?updateMask.fieldPaths=name",stage:"rename A as original owner",method:"PATCH",token:a.token,
                              body:["fields":["name":["stringValue":"Fixture A renamed"]]])
        try await Task.sleep(nanoseconds:1_000_000_000)
        XCTAssertEqual(latest.owner,b.uid)
        XCTAssertEqual(rows(.accounts).first?.fields["name"] as? String,"Fixture B")
        try source.signOut()
        XCTAssertTrue(latest.slices.isEmpty)
        _ = try await source.signInSeededGoogleFixture(idToken:tokenA,expectedUID:a.uid,expectedGoogleSubject:subjectA)
        try source.beginFlutterReadTrial(expectedUID:a.uid,expectedGoogleSubject:subjectA,onUpdate:{ latest = $0 })
        try await waitFor("A reconnected after switch") {
            rows(.accounts).first?.fields["name"] as? String == "Fixture A renamed" && rows(.transactions).count == 2
        }
        XCTAssertEqual(rows(.accounts).first?.key,keyA)
        let afterRename = try await frozen(a)
        XCTAssertNotEqual(before,afterRename,"Only expected synthetic external rename should change fixture.")
        try source.signOut()
        let final = try await frozen(a)
        XCTAssertEqual(afterRename,final,"Listener or sign-out must not mutate fixture data/updateTime.")
        let finalB = try await frozen(b)
        XCTAssertEqual(seededB,finalB,"B must be untouched throughout.")
        XCTAssertTrue(latest.slices.isEmpty)
    }
}
#endif
