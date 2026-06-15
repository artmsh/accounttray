import Foundation
import Security

public struct KeychainSecretStore: SecretStore {
    public init() {}

    private func baseQuery(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func get(service: String, account: String) -> Data? {
        var q = baseQuery(service, account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        guard status == errSecSuccess else { return nil }
        return out as? Data
    }

    public func set(_ data: Data, service: String, account: String) throws {
        let q = baseQuery(service, account)
        let status = SecItemCopyMatching(q as CFDictionary, nil)
        if status == errSecSuccess {
            let upd = SecItemUpdate(q as CFDictionary,
                                    [kSecValueData as String: data] as CFDictionary)
            guard upd == errSecSuccess else { throw KeychainError.status(upd) }
        } else if status == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = data
            let res = SecItemAdd(add as CFDictionary, nil)
            guard res == errSecSuccess else { throw KeychainError.status(res) }
        } else {
            throw KeychainError.status(status)
        }
    }

    public func delete(service: String, account: String) throws {
        let status = SecItemDelete(baseQuery(service, account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.status(status)
        }
    }
}

public enum KeychainError: Error, Equatable { case status(OSStatus) }
