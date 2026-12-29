import Foundation

// Drafts are local-only. They are never balances or transaction records.
struct LiveLedgerDraft: Codable, Equatable, Identifiable {
    let id: UUID
    let createdAt: Date
    let kind: String
    let minor: Int64
    let note: String
}

struct LiveLedgerDraftStore {
    enum Validation: Error { case ownerMismatch, invalidDraft, conflict }
    private struct Envelope: Codable { var version: Int; var owner: String; var drafts: [LiveLedgerDraft] }
    private static let lock = NSLock()
    let fileURL: URL
    let ownerUID: String

    private func verify(_ uid: String?) throws {
        guard !ownerUID.isEmpty, !ownerUID.contains("/"), uid == ownerUID else { throw Validation.ownerMismatch }
    }
    private func read() throws -> Envelope {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return Envelope(version: 1, owner: ownerUID, drafts: [])
        }
        let bytes = try Data(contentsOf: fileURL)
        guard bytes.count <= 1_000_000 else { throw Validation.invalidDraft }
        let value = try JSONDecoder().decode(Envelope.self, from: bytes)
        guard value.owner == ownerUID, value.version == 1, value.drafts.count <= 500,
              Set(value.drafts.map(\.id)).count == value.drafts.count,
              value.drafts.allSatisfy(Self.valid) else { throw Validation.ownerMismatch }
        return value
    }
    private static func valid(_ value: LiveLedgerDraft) -> Bool {
        ["expense", "income"].contains(value.kind) && value.minor > 0 && value.minor <= 100_000_000_000 &&
        value.note.utf8.count <= 512 && value.createdAt.timeIntervalSince1970.isFinite
    }
    func load(verifiedUID: String?) throws -> [LiveLedgerDraft] {
        try verify(verifiedUID)
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try read().drafts
    }
    func append(_ draft: LiveLedgerDraft, verifiedUID: String?) throws {
        try verify(verifiedUID)
        guard Self.valid(draft) else { throw Validation.invalidDraft }
        Self.lock.lock(); defer { Self.lock.unlock() }
        var value = try read()
        if let old = value.drafts.first(where: { $0.id == draft.id }) {
            guard old == draft else { throw Validation.conflict }; return
        }
        guard value.drafts.count < 500 else { throw Validation.invalidDraft }
        value.drafts.append(draft)
        try write(value)
    }
    func remove(_ id: UUID, verifiedUID: String?) throws {
        try verify(verifiedUID)
        Self.lock.lock(); defer { Self.lock.unlock() }
        var value = try read()
        value.drafts.removeAll { $0.id == id }
        try write(value)
    }
    private func write(_ value: Envelope) throws {
        let bytes = try JSONEncoder().encode(value)
        guard bytes.count <= 1_000_000 else { throw Validation.invalidDraft }
        var directory = fileURL.deletingLastPathComponent()
        #if os(iOS)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try directory.setResourceValues(attributes)
        try bytes.write(to: fileURL, options: [.atomic, .completeFileProtection])
        #else
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: fileURL, options: .atomic)
        #endif
    }
}
