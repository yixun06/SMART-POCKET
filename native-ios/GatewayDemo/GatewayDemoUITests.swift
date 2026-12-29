import XCTest
import Foundation

@MainActor final class GatewayDemoUITests:XCTestCase {
    private let database="http://127.0.0.1:8080/v1/projects/demo-smart-pocket/databases/(default)/documents/users/"
    private func request(_ url:String,method:String="GET",body:[String:Any]?=nil,token:String?=nil) async throws -> [String:Any] {
        var req=URLRequest(url:try XCTUnwrap(URL(string:url)),timeoutInterval:30);req.httpMethod=method
        if let body{req.httpBody=try JSONSerialization.data(withJSONObject:body);req.setValue("application/json",forHTTPHeaderField:"Content-Type")}
        if let token{req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")}
        let (data,response)=try await URLSession.shared.data(for:req)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode,200,"Synthetic emulator request failed")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with:data) as? [String:Any])
    }
    private func fixture() async throws -> (uid:String,subject:String,google:String) {
        let subject="fixture-google-gateway-ui-"+UUID().uuidString.lowercased()
        let google=try XCTUnwrap(String(data:JSONSerialization.data(withJSONObject:["sub":subject,"email":subject+"@example.invalid","email_verified":true],options:.sortedKeys),encoding:.utf8))
        var post=URLComponents();post.queryItems=[.init(name:"id_token",value:google),.init(name:"providerId",value:"google.com")]
        let result=try await request("http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=demo-placeholder",method:"POST",body:["postBody":try XCTUnwrap(post.percentEncodedQuery),"requestUri":"http://localhost","returnSecureToken":true])
        let uid=try XCTUnwrap(result["localId"] as? String)
        func str(_ value:String)->[String:String]{["stringValue":value]}
        let root=database+uid
        _=try await request(root+"/accounts/cash",method:"PATCH",body:["fields":["_id":str("cash"),"user_id":str(uid),"name":str("Fixture Cash"),"type":str("cash"),"kind":str("standard"),"tag":str("daily_use"),"balance":["integerValue":"100"],"balance_revision":str("seed"),"is_liquid":["booleanValue":true]]],token:"owner")
        _=try await request(root+"/categories/food",method:"PATCH",body:["fields":["_id":str("food"),"user_id":str(uid),"name":str("Fixture Food"),"type":str("expense"),"mutation_revision":str("seed")]],token:"owner")
        return (uid,subject,google)
    }
    private func target(_ app:XCUIApplication,_ id:String)->XCUIElement{app.descendants(matching:.any).matching(identifier:id).firstMatch}
    private func choose(_ app:XCUIApplication,_ identifier:String,_ value:String){
        let picker=target(app,identifier);XCTAssertTrue(picker.waitForExistence(timeout:60));picker.tap()
        let option=app.buttons[value].firstMatch;XCTAssertTrue(option.waitForExistence(timeout:30));option.tap()
    }
    private func set(_ app:XCUIApplication,_ identifier:String,_ value:String,clear:Bool=false){
        let field=app.textFields[identifier];XCTAssertTrue(field.waitForExistence(timeout:60));field.tap()
        if clear,let previous=field.value as? String{field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:previous.count))}
        field.typeText(value)
        let expected=NSPredicate(format:"value == %@",value)
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:expected,object:field)],timeout:60),.completed)
        let done=app.buttons["cloud.keyboard.done"];if done.exists && done.isHittable{done.tap()}
    }
    private func attachScreen(_ app:XCUIApplication,_ name:String) {
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot)
    }
    // iOS 26+/XCTest exposes a SwiftUI alert action as accessibility wrapper
    // and nested button, both with identical identifier, label and rectangle.
    // Reject separate visible controls; then tap exactly one enabled leaf.
    private func uniqueAction(_ query:XCUIElementQuery,identifier:String?=nil,label:String,timeout:Double=60) throws -> XCUIElement {
        XCTAssertTrue(query.firstMatch.waitForExistence(timeout:timeout))
        let matches=query.allElementsBoundByIndex
        XCTAssertFalse(matches.isEmpty)
        let actionable=matches.filter {$0.exists && $0.isEnabled && $0.isHittable}
        let element=try XCTUnwrap(actionable.last)
        let frame=element.frame
        XCTAssertFalse(frame.isEmpty);XCTAssertEqual(element.label,label)
        if let identifier {XCTAssertEqual(element.identifier,identifier)}
        XCTAssertTrue(matches.allSatisfy {$0.label==label && $0.frame==frame && (identifier == nil || $0.identifier==identifier)},"Ambiguous action: distinct controls must not be tapped")
        return element
    }
    private func reviewedConfirm(_ app:XCUIApplication,uid:String,unchanged:Double,stage:String) async throws {
        let review=try uniqueAction(app.buttons.matching(identifier:"cloud.review"),identifier:"cloud.review",label:"Review")
        review.tap()
        let dialogs=app.alerts.matching(NSPredicate(format:"label == %@","Confirm cloud command"))
        XCTAssertTrue(dialogs.firstMatch.waitForExistence(timeout:60));XCTAssertEqual(dialogs.count,1)
        let alert=dialogs.firstMatch
        let confirm=try uniqueAction(alert.buttons.matching(identifier:"cloud.confirm"),identifier:"cloud.confirm",label:"Confirm online")
        let before=try await balance(uid);XCTAssertEqual(before,unchanged,"Opening the confirmation must not mutate the cloud balance")
        attachScreen(app,"gateway-synthetic-"+stage+"-review")
        confirm.tap()
    }
    private func balance(_ uid:String) async throws -> Double {
        let result=try await request(database+uid+"/accounts/cash",token:"owner")
        let fields=try XCTUnwrap(result["fields"] as? [String:Any]);let v=try XCTUnwrap(fields["balance"] as? [String:Any])
        if let d=v["doubleValue"] as? NSNumber{return d.doubleValue};return try XCTUnwrap(Double(v["integerValue"] as? String ?? ""))
    }
    private func checkBalance(_ uid:String,_ expected:Double) async throws{
        let deadline=Date().addingTimeInterval(30)
        while Date()<deadline{if try await balance(uid)==expected{return};try await Task.sleep(nanoseconds:300_000_000)}
        throw NSError(domain: "NativeGatewayAcceptance", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected server ledger balance after reviewed command; stopping before subsequent stage"])
    }
    func testActualSharedCloudCreateEditDelete() async throws {
        continueAfterFailure=false
        let f=try await fixture(),app=XCUIApplication();app.launchArguments=["-demo-gateway-owner",f.uid,"-demo-gateway-subject",f.subject,"-demo-gateway-google-fixture",f.google];app.launch()
        XCTAssertTrue(app.staticTexts["Fixture Cash"].waitForExistence(timeout:120));XCTAssertTrue(app.staticTexts["Server verified"].waitForExistence(timeout:60))
        choose(app,"cloud.collection","Transactions")
        let addButton=app.buttons["cloud.new.Add transaction"];XCTAssertTrue(addButton.waitForExistence(timeout:60));addButton.tap()
        set(app,"cloud.amount","12.50");choose(app,"cloud.account","Fixture Cash");choose(app,"cloud.category","Fixture Food");set(app,"cloud.note","Gateway expense")
        // Review is not yet posting; prove unchanged balance before confirmation.
        let before=try await balance(f.uid);XCTAssertEqual(before,100)
        try await reviewedConfirm(app,uid:f.uid,unchanged:100,stage:"create");try await checkBalance(f.uid,87.5)
        XCTAssertTrue(app.staticTexts["Gateway expense"].waitForExistence(timeout:90))
        attachScreen(app,"gateway-synthetic-after-create")
        let actions=try uniqueAction(app.buttons.matching(NSPredicate(format:"label == %@","Actions for Gateway expense")),label:"Actions for Gateway expense");actions.tap();app.buttons["Edit transaction"].tap()
        set(app,"cloud.amount","15.00",clear:true);set(app,"cloud.note","Reviewed edit",clear:true);try await reviewedConfirm(app,uid:f.uid,unchanged:87.5,stage:"edit");try await checkBalance(f.uid,85)
        XCTAssertTrue(app.staticTexts["Reviewed edit"].waitForExistence(timeout:90))
        attachScreen(app,"gateway-synthetic-after-edit")
        let editActions=try uniqueAction(app.buttons.matching(NSPredicate(format:"label == %@","Actions for Reviewed edit")),label:"Actions for Reviewed edit");editActions.tap();app.buttons["Delete transaction"].tap();try await reviewedConfirm(app,uid:f.uid,unchanged:85,stage:"delete");try await checkBalance(f.uid,100)
        let gone=NSPredicate(format:"exists == false");XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:gone,object:app.staticTexts["Reviewed edit"])],timeout:60),.completed)
        let data=try await request(database+f.uid+"/ledger_command_receipts",token:"owner")
        XCTAssertEqual((data["documents"] as? [Any])?.count,3)
        let tx=try await request(database+f.uid+"/transactions",token:"owner");XCTAssertTrue((tx["documents"] as? [Any] ?? []).isEmpty)
        attachScreen(app,"gateway-synthetic-after-delete")
    }
}
