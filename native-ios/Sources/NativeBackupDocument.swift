import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct SecondaryNativeBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents,
              bytes.count <= Stage1NativeBackup.maximumBytes else { throw Stage1Error.corruptData }
        data = bytes
    }

    func makeFileWrapper() -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    static func readBackup(at url: URL, flutter: Bool) throws -> Stage1NativeBackup {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: Stage1NativeBackup.maximumBytes + 1) ?? Data()
        if flutter { return try Stage1FlutterMigration.prepare(bytes, sourceTimeZone: .current) }
        return try Stage1NativeBackup.decode(bytes)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        makeFileWrapper()
    }
}

