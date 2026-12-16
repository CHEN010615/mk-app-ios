import Security
import XCTest
@testable import MKCoreAdapters

@MainActor
final class KeychainSecretStoreTests: XCTestCase {
    private let service = "com.mineknowledge.ios.core.tests.\(UUID().uuidString)"

    func testStoresUpdatesAndRemovesDeviceOnlySecret() async throws {
        let store = KeychainSecretStore(service: service)
        let key = "mk.test.\(UUID().uuidString)"
        let item = query(service: service, key: key)
        defer { remove(item) }

        let empty = try await store.get(key: key)
        XCTAssertNil(empty)
        try await store.set(key: key, value: "first")
        let reopened = try await KeychainSecretStore(service: service).get(key: key)
        XCTAssertEqual(reopened, "first")

        var attributes: CFTypeRef?
        var attributeQuery = item
        attributeQuery[kSecReturnAttributes as String] = true
        XCTAssertEqual(SecItemCopyMatching(attributeQuery as CFDictionary, &attributes), errSecSuccess)
        let stored = try XCTUnwrap(attributes as? [String: Any])
        XCTAssertEqual(stored[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)

        let updated = "\u{feff}第二个"
        try await store.set(key: key, value: updated)
        let second = try await store.get(key: key)
        XCTAssertEqual(second, updated)
        try await store.delete(key: key)
        let deleted = try await store.get(key: key)
        XCTAssertNil(deleted)
        try await store.delete(key: key)
    }

    func testSameAccountInAnotherServiceIsNeverReadOrDeleted() async throws {
        let store = KeychainSecretStore(service: service)
        let other = KeychainSecretStore(service: service + ".other")
        let key = "mk.provider.\(UUID().uuidString)"
        defer { remove(query(service: service + ".other", key: key)) }
        try await other.set(key: key, value: "unrelated")
        let missing = try await store.get(key: key)
        XCTAssertNil(missing)
        try await store.delete(key: key)
        let preserved = try await other.get(key: key)
        XCTAssertEqual(preserved, "unrelated")
    }

    private func query(service: String, key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func remove(_ item: [String: Any]) {
        let status = SecItemDelete(item as CFDictionary)
        XCTAssertTrue([errSecSuccess, errSecItemNotFound].contains(status))
    }
}
