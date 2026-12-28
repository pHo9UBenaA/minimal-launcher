import CryptoKit
import Foundation
import Security

enum HistoryError: Error, Equatable {
    case keyUnavailable, storage, invalidPayload, itemTooLarge, overBudget
}

func historyKey(allowCreation: Bool) throws -> SymmetricKey {
    let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "io.github.pho9ubenaa.minimal-launcher",
        kSecAttrAccount as String: "clipboard-history-v1",
        kSecAttrSynchronizable as String: false,
    ]
    var result: CFTypeRef?
    var query = item
    query[kSecReturnData as String] = true
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecSuccess, let data = result as? Data, data.count == 32 {
        return SymmetricKey(data: data)
    }
    guard allowCreation, status == errSecItemNotFound else { throw HistoryError.keyUnavailable }
    let key = SymmetricKey(size: .bits256)
    var newItem = item
    newItem[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    newItem[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(newItem as CFDictionary, nil) == errSecSuccess else { throw HistoryError.keyUnavailable }
    return key
}
