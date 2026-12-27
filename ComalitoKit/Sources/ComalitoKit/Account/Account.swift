import Foundation
import Security

/// Who is signed in on this phone.
public struct Account: Codable, Hashable, Sendable {
    public var userID: UUID
    public var name: String?
    public var handle: String?
    /// From Apple, until the person chooses a name.
    public internal(set) var suggestedName: String?
    var refreshToken: String

    /// Needed before publishing, so people know whose recipe it is.
    public var hasProfile: Bool { name != nil && handle != nil }
}

/// Keeps the account in the Keychain, readable after the first unlock so background uploads can finish.
struct AccountKeychain: Sendable {
    var service = "com.chrisgo.comalito.account"

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "account"]
    }

    func load() -> Account? {
        var query = query
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return JSON.decode(Account.self, from: data)
    }

    struct Failure: Error { var status: OSStatus }

    func save(_ account: Account) throws {
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData] = JSON.encode(account)
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
