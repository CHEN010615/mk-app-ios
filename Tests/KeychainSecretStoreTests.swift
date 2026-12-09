import Security
import XCTest
@testable import MKCoreAdapters

final class KeychainSecretStoreTests: XCTestCase {
    private let service = "com.mineknowledge.ios.core.tests.\(UUID().uuidString)"

    func testStoresUpdatesAndRemovesDeviceOnlySecret() throws {
        let store = KeychainSecretStore(service: service)
        let key = "mk.test.\(UUID().uuidString)"
        let item = query(service: service, key: key)
        defer { remove(item) }

        XCTAssertNil(try store.get(key: key))
        try store.set(key: key, value: "first")
        XCTAssertEqual(try KeychainSecretStore(service: service).get(key: key), "first")

        var attributes: CFTypeRef?
        var attributeQuery = item
        attributeQuery[kSecReturnAttributes as String] = true
        XCTAssertEqual(SecItemCopyMatching(attributeQuery as CFDictionary, &attributes), errSecSuccess)
        let stored = try XCTUnwrap(attributes as? [String: Any])
        XCTAssertEqual(stored[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)

        let updated = "\u{feff}第二个"
        try store.set(key: key, value: updated)
        XCTAssertEqual(try store.get(key: key), updated)
        try store.delete(key: key)
        XCTAssertNil(try store.get(key: key))
        XCTAssertNoThrow(try store.delete(key: key))
    }

    func testListsOnlyCoreKeysInItsOwnService() throws {
        let store = KeychainSecretStore(service: service)
        let suffix = UUID().uuidString
        let own = "mk.test.\(suffix)"
        let second = "mk.another.\(suffix)"
        let otherAccount = "other.\(suffix)"
        let otherServiceKey = "mk.other.\(suffix)"
        let items = [
            query(service: service, key: own),
            query(service: service, key: second),
            query(service: service, key: otherAccount),
            query(service: "\(service).other", key: otherServiceKey),
        ]
        defer { items.forEach(remove) }

        try store.set(key: own, value: "owned")
        try store.set(key: second, value: "also owned")
        for var item in items.suffix(2) {
            item[kSecValueData as String] = Data("unrelated".utf8)
            XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
        }

        let keys = try store.listKeys()
        XCTAssertTrue(keys.contains(own))
        XCTAssertTrue(keys.contains(second))
        XCTAssertFalse(keys.contains(otherAccount))
        XCTAssertFalse(keys.contains(otherServiceKey))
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
