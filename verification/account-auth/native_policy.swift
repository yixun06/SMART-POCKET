import Foundation

@main struct VerifyNativeCredentialStatus {
    static func main() {
        func resolve(_ accepted: String? = "fixture-uid", _ uid: String? = "fixture-uid",
                     _ subjects: [String] = ["fixture-google"], _ providers: Set<String> = ["google.com"],
                     anonymous: Bool = false) -> NativeAccountCredentialStatus {
            .evaluate(acceptedUID: accepted, authUID: uid, anonymous: anonymous,
                      googleSubjects: subjects, providers: providers,
                      pinnedUID: "fixture-uid", pinnedGoogleSubject: "fixture-google")
        }
        precondition(resolve() == .googleManaged)
        precondition(resolve(nil) == .notVerified)
        precondition(resolve("fixture-uid", "other") == .notVerified)
        precondition(resolve("fixture-uid", "fixture-uid", ["other"]) == .notVerified)
        precondition(resolve("fixture-uid", "fixture-uid", ["fixture-google", "other"]) == .notVerified)
        precondition(resolve("fixture-uid", "fixture-uid", [], ["password"]) == .notVerified)
        precondition(resolve(anonymous: true) == .notVerified)
        precondition(resolve("fixture-uid", "fixture-uid", ["fixture-google"], ["google.com", "password"]) == .linkedPasswordRequiresSeparateFlow)
        print("PASS 8 synthetic native provider states; no auth mutation API")
    }
}
