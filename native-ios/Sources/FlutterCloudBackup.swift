import Foundation

enum FlutterCloudBackupError: Error, Equatable {
    case unavailable, sessionChanged, invalidBackup
}

@MainActor
protocol FlutterCloudBackupSource {
    var currentUID: String? { get }
    func signIn(email: String, password: String) async throws -> String
    func signOut() throws
    func latestBackup() async throws -> FlutterCloudBackupDocument?
}

struct FlutterCloudBackupDocument {
    let id: String
    let fields: [String: Any]
}

struct FlutterCloudBackupPreview {
    let ownerUID: String
    let backup: Stage1NativeBackup
    let summary: Stage1BackupPreview

    @MainActor
    static func load(from source: any FlutterCloudBackupSource, for uid: String,
                     sourceTimeZone: TimeZone) async throws -> Self? {
        guard !uid.isEmpty, source.currentUID == uid else { throw FlutterCloudBackupError.sessionChanged }
        let document = try await source.latestBackup()
        try Task.checkCancellation()
        guard source.currentUID == uid else { throw FlutterCloudBackupError.sessionChanged }
        guard let document else { return nil }
        let fields = document.fields
        guard !document.id.isEmpty, fields["_id"] as? String == document.id,
              fields["user_id"] as? String == uid, fields["schema_version"] as? Int == 2,
              let payload = fields["payload"] as? [String: Any], payload["uid"] as? String == uid,
              JSONSerialization.isValidJSONObject(payload) else {
            throw FlutterCloudBackupError.invalidBackup
        }
        let bytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let backup = try Stage1FlutterMigration.prepare(bytes, sourceTimeZone: sourceTimeZone)
        return Self(ownerUID: uid, backup: backup, summary: try backup.preview())
    }

    @MainActor
    func confirm(using source: any FlutterCloudBackupSource, replacing expected: Stage1Ledger,
                 restore: (Stage1NativeBackup, Stage1Ledger) -> String?) throws -> String? {
        guard source.currentUID == ownerUID else { throw FlutterCloudBackupError.sessionChanged }
        return restore(backup, expected)
    }
}
