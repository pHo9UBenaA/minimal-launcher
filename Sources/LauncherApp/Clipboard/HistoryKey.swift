import CryptoKit
import Foundation
import Security

enum HistoryError: Error, Equatable {
    case keyUnavailable, storage, invalidPayload, itemTooLarge, overBudget
}

typealias HistoryKeyLookup = ([String: Any]) -> (OSStatus, Data?)
typealias HistoryKeyInsert = ([String: Any]) -> OSStatus

private func lookupHistoryKey(_ query: [String: Any]) -> (OSStatus, Data?) {
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    return (status, result as? Data)
}

func historyKey(allowCreation: Bool, lookup: HistoryKeyLookup = lookupHistoryKey,
                insert: HistoryKeyInsert = { SecItemAdd($0 as CFDictionary, nil) }) throws -> SymmetricKey {
    let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "io.github.pho9ubenaa.minimal-launcher",
        kSecAttrAccount as String: "clipboard-history-v1",
        kSecAttrSynchronizable as String: false,
    ]
    var query = item
    query[kSecReturnData as String] = true
    let (status, data) = lookup(query)
    if status == errSecSuccess, let data, data.count == 32 {
        return SymmetricKey(data: data)
    }
    guard allowCreation, status == errSecItemNotFound else { throw HistoryError.keyUnavailable }
    let key = SymmetricKey(size: .bits256)
    var newItem = item
    newItem[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    newItem[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard insert(newItem) == errSecSuccess else { throw HistoryError.keyUnavailable }
    return key
}
