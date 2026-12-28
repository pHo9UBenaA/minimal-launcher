import CryptoKit
import Foundation
import Security
import Testing
@testable import LauncherApp

@Test func missingKeyIsCreatedOnlyForAnEmptyWritableStore() throws {
    var created: Data?
    let missing: HistoryKeyLookup = { _ in (errSecItemNotFound, nil) }
    let add: HistoryKeyInsert = { attributes in
        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
        #expect(attributes[kSecAttrAccount as String] as? String == "clipboard-history-v1")
        created = attributes[kSecValueData as String] as? Data
        return errSecSuccess
    }
    #expect(throws: HistoryError.keyUnavailable) {
        _ = try historyKey(allowCreation: false, lookup: missing, insert: add)
    }
    #expect(created == nil)
    let key = try historyKey(allowCreation: true, lookup: missing, insert: add)
    #expect(created?.count == 32)
    let existing = try historyKey(allowCreation: false, lookup: { _ in (errSecSuccess, created) }, insert: add)
    #expect(existing == key)
}

@Test func deniedOrMalformedKeyNeverTriggersReplacement() {
    for status in [errSecInteractionNotAllowed, errSecAuthFailed, errSecSuccess] {
        #expect(throws: HistoryError.keyUnavailable) {
            _ = try historyKey(allowCreation: true, lookup: { _ in (status, Data()) }, insert: { _ in
                Issue.record("Unexpected key creation")
                return errSecSuccess
            })
        }
    }
    #expect(throws: HistoryError.keyUnavailable) {
        _ = try historyKey(allowCreation: true, lookup: { _ in (errSecItemNotFound, nil) }, insert: { _ in errSecDuplicateItem })
    }
}
