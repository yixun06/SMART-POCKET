import CoreFoundation
import Foundation
import XCTest
@testable import SmartPocketFirebaseEmulatorHost

final class FirebaseEmulatorPreflightTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    #if SMART_POCKET_SHARED_COMMAND_EMULATOR
    @MainActor
    func testSharedCommandSDKAtomicReceipt() async throws {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.yixun.smartpocket.firebaseemulatorhost")
        XCTAssertNil(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist"))
        let a = try await createUser("command")
        let prefix = "\(documents)/users/\(a.uid)"
        _ = try await request(prefix + "/accounts/default_cash", stage:"seed fixture cash", method:"PATCH", token:a.token, body:["fields":["user_id":["stringValue":a.uid],"type":["stringValue":"cash"],"balance":["doubleValue":100.0]]])
        _ = try await request(prefix + "/categories/food", stage:"seed fixture category", method:"PATCH", token:a.token, body:["fields":["user_id":["stringValue":a.uid],"type":["stringValue":"expense"]]])
        let source = try FirebaseFlutterBackupSource.openEmulator()
        defer { try? source.signOut() }
        _ = try await signIn(a, label:"command fixture", using:source)
        let original = SharedLedgerPosting(kind:"expense", amount:1250, account:"default_cash", target:nil, category:"food", eventMillis:1000, note:"fixture", allocations:[:])
        let create = SharedLedgerCommand(owner:a.uid, operation:"create1", transaction:"fixture_tx", expected:nil, desired:original)
        async let first = source.executeSharedCommand(create)
        async let second = source.executeSharedCommand(create)
        let outcomes = try await [first,second]
        XCTAssertEqual(outcomes.filter{$0}.count,1)
        let rowURL = prefix + "/transactions/fixture_tx"
        _ = try await request(rowURL+"?updateMask.fieldPaths=future_field",stage:"external unknown legacy field",method:"PATCH",token:a.token,body:["fields":["future_field":["stringValue":"preserve"]]])
        let revised = SharedLedgerPosting(kind:"expense",amount:1500,account:"default_cash",target:nil,category:"food",eventMillis:1000,note:"revised",allocations:[:])
        let expected = SharedLedgerRecord(revision:"create1",posting:original)
        let edit = SharedLedgerCommand(owner:a.uid, operation:"edit1", transaction:"fixture_tx", expected:expected, desired:revised)
        let editResult = try await source.executeSharedCommand(edit)
        XCTAssertFalse(editResult)
        do {
            _ = try await source.executeSharedCommand(.init(owner:a.uid,operation:"stale1",transaction:"fixture_tx",expected:expected,desired:original))
            XCTFail("Stale edit must fail")
        } catch {}
        let row = try await request(rowURL,stage:"read preserved unknown field",token:a.token)
        let raw = try XCTUnwrap(row["fields"] as? [String:Any])
        XCTAssertEqual((raw["future_field"] as? [String:Any])?["stringValue"] as? String,"preserve")
        let delete = SharedLedgerCommand(owner:a.uid,operation:"delete1",transaction:"fixture_tx",expected:.init(revision:"edit1",posting:revised),desired:nil)
        let deleteResult = try await source.executeSharedCommand(delete)
        XCTAssertFalse(deleteResult)
        let replay = try await source.executeSharedCommand(create)
        XCTAssertTrue(replay)
        _ = try await request(rowURL,stage:"deleted transaction not resurrected",token:a.token,status:404)
        let cash = try await request(prefix + "/accounts/default_cash",stage:"balance restored",token:a.token)
        let cashFields = try XCTUnwrap(cash["fields"] as? [String:Any])
        let value = try XCTUnwrap(cashFields["balance"] as? [String:Any])
        XCTAssertEqual((value["doubleValue"] as? NSNumber)?.doubleValue ?? Double(value["integerValue"] as? String ?? ""),100)
        let receipt = try await request(prefix + "/ledger_command_receipts/create1",stage:"receipt",token:a.token)
        let receiptFields = try XCTUnwrap(receipt["fields"] as? [String:Any])
        XCTAssertNil(receiptFields["note"])
        try source.signOut()
        do { _ = try await source.executeSharedCommand(create); XCTFail("Signed out write permitted") } catch {}
    }

    #endif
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
