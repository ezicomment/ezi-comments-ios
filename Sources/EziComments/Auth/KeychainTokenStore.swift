import Foundation
import Security

/// A Keychain failure, carrying only the `OSStatus` (never the stored value).
struct KeychainError: Error, Equatable, Sendable {
    let status: OSStatus
}

/// Stores the token as a generic password: service `"<host bundle id>.ezi-comments"`,
/// account = project key (the pending revocations use `"<project key>.pending-revocations"`),
/// readable after the first unlock and never migrated to another device or into a backup.
/// No access group: an SDK cannot add entitlements, so items land in the host's default group.
struct KeychainTokenStore: TokenStore {
    let service: String
    let projectKey: String

    init(projectKey: String, bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        self.service = "\(bundleIdentifier ?? "app").ezi-comments"
        self.projectKey = projectKey
    }

    func account(for slot: TokenSlot) -> String {
        switch slot {
        case .session: return projectKey
        case .pendingRevocations: return "\(projectKey).\(slot.rawValue)"
        }
    }

    private func baseQuery(_ slot: TokenSlot) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(for: slot),
        ]
    }

    func read(_ slot: TokenSlot) throws -> String? {
        var query = baseQuery(slot)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    /// The value and protection written on every add or update.
    func valueAttributes(_ value: String) -> [String: Any] {
        [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
    }

    /// The full item added when none exists yet: no access group, so it stays in the host's.
    func newItem(_ value: String, slot: TokenSlot) -> [String: Any] {
        baseQuery(slot).merging(valueAttributes(value)) { _, new in new }
    }

    func write(_ value: String, to slot: TokenSlot) throws {
        let updateStatus = SecItemUpdate(baseQuery(slot) as CFDictionary, valueAttributes(value) as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            let addStatus = SecItemAdd(newItem(value, slot: slot) as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        default:
            throw KeychainError(status: updateStatus)
        }
    }

    func delete(_ slot: TokenSlot) throws {
        let status = SecItemDelete(baseQuery(slot) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    /// The accessibility class of the stored item, for verification.
    func accessibility(of slot: TokenSlot) throws -> String? {
        var query = baseQuery(slot)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else {
            if status == errSecItemNotFound { return nil }
            throw KeychainError(status: status)
        }
        let attributes = result as? [String: Any]
        return attributes?[kSecAttrAccessible as String] as? String
    }
}
