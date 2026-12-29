import CryptoKit
import Foundation
import WikiContract
import WikiCore

struct SavedCurriculum: Sendable, Identifiable {
    let id: String
    let bytes: Int64
}

/// Keep file IO and hashing off the main actor. No caller supplies a destination path.
actor CurriculumStorage {
    private let directory: URL
    private let manager = FileManager.default

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Curricula", isDirectory: true)) {
        self.directory = directory
    }

    private func excludeFromBackup(_ url: URL) throws {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    private func verify(_ file: URL, against spec: CurriculumDownloadSpec) throws {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, Int64(size) == spec.bytes else {
            throw CurriculumDownloadSpec.Failure.incorrectSize
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: 512 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            count += Int64(chunk.count)
            digest.update(data: chunk)
        }
        let hash = digest.finalize().map { String(format: "%02x", $0) }.joined()
        try spec.verify(bytes: count, sha256: hash)
    }

    func cachedFile(for spec: CurriculumDownloadSpec) throws -> URL? {
        let file = directory.appendingPathComponent(spec.localFilename)
        guard manager.fileExists(atPath: file.path) else { return nil }
        do {
            try verify(file, against: spec)
        } catch let failure as CurriculumDownloadSpec.Failure {
            try manager.removeItem(at: file)
            throw failure
        }
        return file
    }

    /// Takes ownership of the download even on failure. Only a verified file can
    /// be renamed from staging into its final location on the same filesystem.
    func install(temporaryFile: URL, for spec: CurriculumDownloadSpec) throws -> URL {
        let destination = directory.appendingPathComponent(spec.localFilename)
        guard temporaryFile.isFileURL, temporaryFile.standardizedFileURL != destination.standardizedFileURL else {
            throw CurriculumDownloadSpec.Failure.invalidPath
        }
        defer { try? manager.removeItem(at: temporaryFile) }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try excludeFromBackup(directory)
        let staging = directory.appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? manager.removeItem(at: staging) }
        try manager.moveItem(at: temporaryFile, to: staging)
        try verify(staging, against: spec)
        try excludeFromBackup(staging)
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try manager.moveItem(at: staging, to: destination)
        }
        return destination
    }

    func files() throws -> [SavedCurriculum] {
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        return try urls.compactMap { url -> SavedCurriculum? in
            let name = url.lastPathComponent
            // install() has no suspension points. A staging file observed here
            // belongs to an interrupted process, never an active download.
            if name.hasPrefix("."), name.hasSuffix(".partial"),
               UUID(uuidString: String(name.dropFirst().dropLast(".partial".count))) != nil {
                let values = try url.resourceValues(forKeys: keys)
                if values.isRegularFile == true, values.isSymbolicLink != true {
                    try manager.removeItem(at: url)
                }
                return nil
            }
            guard ContractValidator.isValidStoredFilename(name) else { return nil }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize else { return nil }
            return SavedCurriculum(id: name, bytes: Int64(size))
        }.sorted { $0.id < $1.id }
    }

    func remove(_ id: String) throws {
        guard try files().contains(where: { $0.id == id }) else { return }
        try manager.removeItem(at: directory.appendingPathComponent(id))
    }

    func removeAll() throws {
        for item in try files() {
            try manager.removeItem(at: directory.appendingPathComponent(item.id))
        }
    }
}
