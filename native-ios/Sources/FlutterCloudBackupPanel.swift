#if SMART_POCKET_FIREBASE_BACKUP
import SwiftUI

@MainActor
struct FlutterCloudBackupPanel: View {
    @Environment(\.dismiss) private var dismiss
    let snapshot: () -> Stage1Ledger?
    let restore: (Stage1NativeBackup, Stage1Ledger) -> String?

    @State private var source: (any FlutterCloudBackupSource)?
    @State private var uid: String?
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var preview: FlutterCloudBackupPreview?
    @State private var expectedLedger: Stage1Ledger?
    @State private var notice: String?
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                if FirebaseFlutterBackupSource.usesEmulators {
                    Text("Demo emulators. Use synthetic credentials and backups.")
                }
                if uid == nil {
                    #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
                    Text("Device acceptance only. Use the verified existing Google account; no new account or ledger writes are intended.")
                    Button("Sign in with Google") { signInGoogle() }
                    #else
                    Text("Sign in with your existing Flutter email and password.")
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(.password)
                    Button("Sign In") { signIn() }
                        .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    #endif
                } else {
                    Button("Preview Latest Backup") { loadPreview() }
                    Button("Sign Out") { signOut() }

                    if let summary = preview?.summary {
                        Section("Backup Preview") {
                            LabeledContent("Accounts", value: String(summary.accountCount))
                            LabeledContent("Transactions", value: String(summary.transactionCount))
                            LabeledContent("Total balance", value: ringgit(Int(summary.totalMinor)))
                            LabeledContent("Exported", value: summary.exportedAt.formatted(date: .abbreviated, time: .shortened))
                            Text("Source time zone: " + TimeZone.current.identifier)
                            #if !SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
                            Button("Replace Local Ledger", role: .destructive) { confirming = true }
                            #endif
                        }
                    }
                }
                if busy { ProgressView() }
                if let notice { Text(notice).font(.footnote) }
            }
            .disabled(busy)
            .navigationTitle("Flutter Cloud Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        if signOut() { dismiss() }
                    }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy || uid != nil)
        .alert("Replace the local ledger?", isPresented: $confirming) {
            Button("Replace Ledger", role: .destructive) { replace() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This imports the reviewed backup into this app. Imported recurring plans are paused. A recovery copy is retained. Imported data stays on this device after sign-out.")
        }
    }

    #if SMART_POCKET_GOOGLE_DEVICE_ACCEPTANCE
    private func signInGoogle() {
        busy = true
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let adapter = try FirebaseFlutterBackupSource.open()
                source = adapter
                uid = try await adapter.signInGoogleForDeviceAcceptance()
                notice = "Existing Firebase identity verified."
            } catch GoogleDeviceAcceptanceError.cancelled {
                notice = "Google sign-in cancelled."
            } catch GoogleDeviceAcceptanceError.wrongGoogleAccount {
                notice = "This is not the verified Google account. No Firebase exchange was attempted."
            } catch {
                notice = "Google acceptance failed. Check the private device configuration and existing account."
            }
        }
    }
    #endif

    private func signIn() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = password
        password = ""
        busy = true
        notice = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                let adapter = try FirebaseFlutterBackupSource.open()
                source = adapter
                uid = try await adapter.signIn(email: address, password: secret)
            } catch {
                notice = "Sign-in failed. Check your account details and connection."
            }
        }
    }

    @discardableResult
    private func signOut() -> Bool {
        clearPreview()
        do {
            try source?.signOut()
            uid = nil
            source = nil
            email = ""
            password = ""
            notice = nil
            return true
        } catch {
            notice = "Sign-out failed. Try again."
            return false
        }
    }

    private func clearPreview() {
        preview = nil
        expectedLedger = nil
        notice = nil
    }

    private func loadPreview() {
        clearPreview()
        guard let source, let uid else { return }
        guard let current = snapshot() else {
            notice = "The local ledger is unavailable."
            return
        }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                preview = try await FlutterCloudBackupPreview.load(from: source, for: uid, sourceTimeZone: .current)
                if preview == nil { notice = "No cloud backup was found." }
                else { expectedLedger = current }
            } catch FlutterCloudBackupError.sessionChanged {
                notice = "The Firebase session changed. Sign out and sign in again."
            } catch is Stage1FlutterMigrationError {
                notice = "The backup could not be reconciled by the Flutter importer."
            } catch {
                notice = "Unable to preview the cloud backup. Check your connection and backup."
            }
        }
    }

    private func replace() {
        guard let preview, let expectedLedger, let source else { return }
        clearPreview()
        do {
            notice = try preview.confirm(using: source, replacing: expectedLedger, restore: restore)
                ?? "Flutter backup imported. The previous ledger was retained for recovery."
        } catch {
            notice = "The Firebase session changed. Sign out and sign in again."
        }
    }
}
#endif
