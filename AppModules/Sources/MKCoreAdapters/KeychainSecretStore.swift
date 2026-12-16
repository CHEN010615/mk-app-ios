import Foundation
import MKCore
import Security

public protocol ProviderCredentials: Sendable {
    func get(key: String) async throws -> String?
    func set(key: String, value: String) async throws
    func delete(key: String) async throws
}

public actor KeychainSecretStore: ProviderCredentials {
    private let service: String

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
            throw providerError(50000)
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

    private func itemQuery(key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess:
            return
        case errSecInteractionNotAllowed, errSecNotAvailable:
            throw providerError(50302)
        default:
            throw providerError(50000)
        }
    }
}
