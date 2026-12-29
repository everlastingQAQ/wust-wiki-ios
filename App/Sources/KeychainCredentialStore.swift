import Foundation
import SchoolSession
import Security

/// Called only by the session and persistence actors. The opaque payload contains
/// the random scope and portal cookies. Passwords never enter this service.
struct KeychainCredentialStore: CredentialStore {
    private let service = (Bundle.main.bundleIdentifier ?? "WUSTWiki") + ".school-session"

    private func query(_ scope: SchoolAccountScope? = nil) -> [String: Any] {
        var fields: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
        if let scope {
            fields[kSecAttrAccount as String] = scope.id.uuidString + "." + String(scope.generation)
        }
        return fields
    }

    func load(for scope: SchoolAccountScope) throws -> Data? {
        var lookup = query(scope)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw SchoolSyncError.storageFailure }
        return data
    }

    func save(_ session: Data, for scope: SchoolAccountScope) throws {
        let lookup = query(scope)
        let attributes: [String: Any] = [
            kSecValueData as String: session,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(lookup as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let item = lookup.merging(attributes) { _, value in value }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw SchoolSyncError.storageFailure }
        } else if status != errSecSuccess {
            throw SchoolSyncError.storageFailure
        }
    }

    func clear(for scope: SchoolAccountScope) throws {
        try remove(query(scope))
    }

    func clearAll() throws {
        try remove(query())
    }

    private func remove(_ lookup: [String: Any]) throws {
        let status = SecItemDelete(lookup as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SchoolSyncError.storageFailure }
    }
}

/// Both markers must survive the same installation. A deletion or backup restore
/// cannot silently adopt an orphaned Keychain entry. Retry a failed wipe next launch.
enum SchoolInstallation {
    static func prepare(directory: URL, defaults: UserDefaults = .standard, wipe: () throws -> Void) throws {
        let key = "school.installation"
        let marker = directory.appendingPathComponent(".school-installation")
        let data: Data?
        do {
            data = try Data(contentsOf: marker)
        } catch CocoaError.fileReadNoSuchFile {
            data = nil
        }
        if let id = defaults.string(forKey: key), UUID(uuidString: id) != nil, data == Data(id.utf8) { return }
        try wipe()
        let id = UUID().uuidString
        try Data(id.utf8).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        defaults.set(id, forKey: key)
    }
}
