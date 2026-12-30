import Foundation

// Preview acceptance only. The expected owner identity comes from a local,
// untracked resource, never a committed account ID.
enum GoogleDeviceAcceptanceError: Error, Equatable {
    case configuration, wrongGoogleAccount, unexpectedFirebaseIdentity, cancelled
}

struct GoogleDeviceAcceptancePolicy {
    let expectedFirebaseUID: String
    let expectedGoogleProviderUID: String

    init(expectedFirebaseUID: String, expectedGoogleProviderUID: String) throws {
        guard [expectedFirebaseUID, expectedGoogleProviderUID].allSatisfy({
            !$0.isEmpty && !$0.contains("/") && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }) else { throw GoogleDeviceAcceptanceError.configuration }
        self.expectedFirebaseUID = expectedFirebaseUID
        self.expectedGoogleProviderUID = expectedGoogleProviderUID
    }

    func checkGoogleSubject(_ googleSubject: String?) throws {
        guard googleSubject == expectedGoogleProviderUID else {
            throw GoogleDeviceAcceptanceError.wrongGoogleAccount
        }
    }

    func checkFirebaseIdentity(uid: String, isNewUser: Bool?, googleSubjects: [String]) throws {
        guard uid == expectedFirebaseUID, isNewUser == false,
              googleSubjects == [expectedGoogleProviderUID] else {
            throw GoogleDeviceAcceptanceError.unexpectedFirebaseIdentity
        }
    }
}
