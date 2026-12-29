import Foundation
import WikiContract

/// The descriptive manifest path is never used to construct a URL or a disk name.
public struct CurriculumDownloadSpec: Sendable, Identifiable {
    public enum Failure: Error, Equatable, Sendable {
        case invalidPath, missingEntry, invalidDigest, incorrectSize, hashMismatch
    }

    public let url: URL
    public let bytes: Int64
    public let sha256, fileExtension: String
    public var id: String { localFilename }
    public var localFilename: String { "\(sha256).\(fileExtension)" }
    public var isPDF: Bool { fileExtension == "pdf" }

    public init(document: PlanDocument, manifest: CurriculumManifest) throws {
        try self.init(url: document.url, manifest: manifest)
        guard document.format.lowercased() == fileExtension else { throw Failure.invalidPath }
    }

    public init(collection: PlanCollection, manifest: CurriculumManifest) throws {
        try self.init(url: collection.url, manifest: manifest)
        guard collection.format.lowercased() == fileExtension else { throw Failure.invalidPath }
    }

    /// Resolve an existing cache entry only when its complete digest is still pinned.
    public init(storedFilename name: String, manifest: CurriculumManifest) throws {
        guard ContractValidator.isValidStoredFilename(name), let dot = name.firstIndex(of: ".") else {
            throw Failure.invalidPath
        }
        let key = String(name.prefix(24)) + String(name[dot...])
        try self.init(url: "/files/curricula/" + key, manifest: manifest)
        guard localFilename == name else { throw Failure.invalidDigest }
    }

    public init(url path: String, manifest: CurriculumManifest) throws {
        let prefix = "/files/curricula/"
        guard path.hasPrefix(prefix) else { throw Failure.invalidPath }
        let filename = String(path.dropFirst(prefix.count))
        guard ContractValidator.isValidCurriculaFilename(filename),
              let url = URL(string: "https://wiki.wustacm.com" + path) else { throw Failure.invalidPath }
        guard let entry = manifest[filename] else { throw Failure.missingEntry }
        guard ContractValidator.isValidSHA256(entry.sha256), ContractValidator.isPositiveSize(entry.bytes),
              entry.sha256.hasPrefix(filename.prefix(24)) else { throw Failure.invalidDigest }
        self.url = url
        bytes = entry.bytes
        sha256 = entry.sha256
        fileExtension = url.pathExtension
    }

    public func verify(bytes actualBytes: Int64, sha256 actualHash: String) throws {
        guard actualBytes == bytes else { throw Failure.incorrectSize }
        guard ContractValidator.isValidSHA256(actualHash), actualHash == sha256 else {
            throw Failure.hashMismatch
        }
    }
}
