import Foundation
import MKCore
import Security

public final class KeychainSecretStore: SecretStore {
    private let service: String

    public convenience init() {
        self.init(service: "com.mineknowledge.ios.core")
    }

    public init(service: String) {
        self.service = service
    }

    public func get(key: String) throws -> String? {
        var query = itemQuery(key: key)
        query[kSecReturnData as String] = true

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let value = String(validating: data, as: UTF8.self) else {
            throw AdapterError.Failure(code: 50000)
        }
        return value
    }

    public func set(key: String, value: String) throws {
        let query = itemQuery(key: key)
        let data = Data(value.utf8)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary))
        } else {
            try check(status)
        }
    }

    public func delete(key: String) throws {
        let status = SecItemDelete(itemQuery(key: key) as CFDictionary)
        if status == errSecItemNotFound { return }
        try check(status)
    }

    public func listKeys() throws -> [String] {
        var query = serviceQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let items = result as? [[String: Any]] else {
            throw AdapterError.Failure(code: 50000)
        }
        let keys = try items.map { item in
            guard let key = item[kSecAttrAccount as String] as? String else {
                throw AdapterError.Failure(code: 50000)
            }
            return key
        }
        return keys.filter { $0.hasPrefix("mk.") }
    }

    private var serviceQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func itemQuery(key: String) -> [String: Any] {
        precondition(key.hasPrefix("mk."), "Core secret keys must start with mk.")
        var query = serviceQuery
        query[kSecAttrAccount as String] = key
        return query
    }

    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess:
            return
        case errSecInteractionNotAllowed, errSecNotAvailable:
            throw AdapterError.Failure(code: 50302)
        default:
            throw AdapterError.Failure(code: 50000)
        }
    }
}
