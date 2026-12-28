import XCTest
@testable import LedgerCore

final class GoogleDeviceAcceptancePolicyTests: XCTestCase {
    func testRejectWrongOrMissingGoogleAccountBeforeExchange() throws {
        let p = try GoogleDeviceAcceptancePolicy(expectedFirebaseUID: "existing", expectedGoogleProviderUID: "fixture-owner")
        XCTAssertNoThrow(try p.checkGoogleSubject("fixture-owner"))
        XCTAssertThrowsError(try p.checkGoogleSubject("fixture-other"))
        XCTAssertThrowsError(try p.checkGoogleSubject(nil))
    }
    func testRejectNewOrUnknownFirebaseAccountAndProvider() throws {
        let p = try GoogleDeviceAcceptancePolicy(expectedFirebaseUID: "existing", expectedGoogleProviderUID: "fixture-owner")
        XCTAssertNoThrow(try p.checkFirebaseIdentity(uid: "existing", isNewUser: false, googleSubjects: ["fixture-owner"]))
        XCTAssertThrowsError(try p.checkFirebaseIdentity(uid: "new", isNewUser: false, googleSubjects: ["fixture-owner"]))
        XCTAssertThrowsError(try p.checkFirebaseIdentity(uid: "existing", isNewUser: true, googleSubjects: ["fixture-owner"]))
        XCTAssertThrowsError(try p.checkFirebaseIdentity(uid: "existing", isNewUser: nil, googleSubjects: ["fixture-owner"]))
        XCTAssertThrowsError(try p.checkFirebaseIdentity(uid: "existing", isNewUser: false, googleSubjects: []))
        XCTAssertThrowsError(try p.checkFirebaseIdentity(uid: "existing", isNewUser: false, googleSubjects: ["fixture-other"]))
    }
    func testInvalidPrivateConfiguration() {
        for value in ["", " ", "bad/id", " trailing "] {
            XCTAssertThrowsError(try GoogleDeviceAcceptancePolicy(expectedFirebaseUID: value, expectedGoogleProviderUID: "owner"))
            XCTAssertThrowsError(try GoogleDeviceAcceptancePolicy(expectedFirebaseUID: "uid", expectedGoogleProviderUID: value))
        }
    }
}
