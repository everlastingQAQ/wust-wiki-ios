import Foundation
import WikiContract

public enum LocalStoreCodec {
    public enum Failure: Error, Equatable, Sendable {
        case corruptData
        case unsupportedVersion(Int)
        case encodingFailed
    }

    private struct Header: Decodable { let schemaVersion: Int }

    public static func encode<T: Codable & Sendable>(_ value: T, updatedAt: Date = Date()) throws -> Data {
        let envelope = PersistedStoreEnvelope(updatedAtISO8601: ISO8601DateFormatter().string(from: updatedAt),
                                              payload: value)
        do {
            return try JSONEncoder().encode(envelope)
        } catch {
            throw Failure.encodingFailed
        }
    }

    public static func write<T: Codable & Sendable>(_ value: T, to url: URL, updatedAt: Date = Date(),
                                                   options: Data.WritingOptions = []) throws {
        try encode(value, updatedAt: updatedAt).write(to: url, options: options.union(.atomic))
    }

    public static func decode<T: Codable & Sendable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        // Probe the version before the payload. A newer payload may have a different schema.
        guard let version = try? decoder.decode(Header.self, from: data).schemaVersion else {
            throw Failure.corruptData
        }
        guard version == 1 else { throw Failure.unsupportedVersion(version) }
        guard let envelope = try? decoder.decode(PersistedStoreEnvelope<T>.self, from: data),
              ISO8601DateFormatter().date(from: envelope.updatedAtISO8601) != nil else {
            throw Failure.corruptData
        }
        return envelope.payload
    }

    /// Never write the fallback over the original bytes.
    public static func recover<T: Codable & Sendable>(from data: Data, fallback: T) -> (value: T, failure: Failure?) {
        do {
            return (try decode(T.self, from: data), nil)
        } catch {
            return (fallback, error as? Failure ?? .corruptData)
        }
    }
}
