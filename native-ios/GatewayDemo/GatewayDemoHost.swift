#if DEBUG && targetEnvironment(simulator) && SMART_POCKET_SHARED_GATEWAY_EMULATOR
import Foundation
import SwiftUI
// The shared view's common presentation utilities; only the demo shell differs.
enum PocketPalette {static let positive=Color.green;static let negative=Color.red}
func ringgit(_ value:Int)->String {"RM " + (Decimal(value)/100).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier:"en_MY")))}
@main struct GatewayDemoHost:App {
    var body:some Scene{WindowGroup{GatewayDemoRoot()}}
}
@MainActor private struct GatewayDemoRoot:View {
    @State private var source:FirebaseFlutterBackupSource?;@State private var owner:String?;@State private var hasError=false
    var body:some View{
        if let source,let owner {LiveFlutterLedgerView(source:source,ownerUID:owner)}
        else if hasError {Text("Synthetic gateway sign-in failed").accessibilityIdentifier("demo.failure")}
        else{ProgressView("Synthetic Firebase session").task{await open()}}
    }
    private func open() async{
        do{
            let args=ProcessInfo.processInfo.arguments
            func value(_ key:String)->String?{guard let i=args.firstIndex(of:key),args.indices.contains(i+1) else{return nil};return args[i+1]}
            guard let uid=value("-demo-gateway-owner"),let subject=value("-demo-gateway-subject"),let token=value("-demo-gateway-google-fixture"),subject.hasPrefix("fixture-google-") else{hasError=true;return}
            let service=try FirebaseFlutterBackupSource.openEmulator()
            let confirmed=try await service.signInSeededGoogleFixture(idToken:token,expectedUID:uid,expectedGoogleSubject:subject)
            source=service;owner=confirmed
        }catch{hasError=true}
    }
}
#endif
