import Foundation
import WikiContract
import WikiCore

/// A file exists only while the user has the export sheet open.
final class ScheduleExportFile: Sendable {
    let url: URL
    let text: String
    /// What the file contains, for the labels beside it.
    let bundle: ScheduleExportBundle

    init(_ bundle: ScheduleExportBundle) throws {
        guard !bundle.courses.contains(where: { $0.source == .schoolSynced }) else {
            throw ScheduleImportEngine.Failure.invalidFile
        }
        guard bundle.courses.count <= ScheduleImportEngine.maxLessons else {
            throw ScheduleImportEngine.Failure.tooManyLessons
        }
        self.bundle = bundle
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(bundle)
        guard data.count <= ScheduleImportEngine.maxBytes else { throw ScheduleImportEngine.Failure.tooLarge }
        text = String(decoding: data, as: UTF8.self)
        url = FileManager.default.temporaryDirectory.appendingPathComponent("WUSTWiki-\(UUID().uuidString).json")
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

enum ScheduleFiles {
    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw ScheduleImportEngine.Failure.invalidFile }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard metadata.isRegularFile == true else { throw ScheduleImportEngine.Failure.invalidFile }
        let limit = ScheduleImportEngine.maxBytes
        guard (metadata.fileSize ?? 0) <= limit else { throw ScheduleImportEngine.Failure.tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= limit else { throw ScheduleImportEngine.Failure.tooLarge }
        }
        return data
    }
}
