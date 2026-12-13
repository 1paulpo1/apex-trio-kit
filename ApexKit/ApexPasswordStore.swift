import Foundation
import Security

/// Where the pump's Bluetooth passwords live: the Keychain in production, memory in tests.
/// A password is never logged.
protocol ApexPasswordStore {
    func password(forSerial: String, alternate: Bool) -> String?
    func setPassword(_ password: String, forSerial: String, alternate: Bool) -> Bool
    func deletePasswords(forSerial: String)
}

private let apexPasswordService = "apexkit.btpassword"

/// The pump passwords in the Keychain, one generic-password item per serial and kind:
/// the account is the serial, and the alternate reading's account is the serial plus `#alternate`.
final class ApexKeychainPasswordStore: ApexPasswordStore {

    func password(forSerial serial: String, alternate: Bool) -> String? {
        guard !serial.isEmpty else { return nil }
        var query = baseQuery(serial: serial, alternate: alternate)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        return password
    }

    /// Delete-then-add, so a changed password replaces the old item whole. An empty password
    /// clears the item and reports `false`: nothing was stored. No password is ever logged.
    func setPassword(_ password: String, forSerial serial: String, alternate: Bool) -> Bool {
        guard !serial.isEmpty else { return false }
        let base = baseQuery(serial: serial, alternate: alternate)
        let deleteStatus = SecItemDelete(base as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else { return false }
        guard !password.isEmpty else { return false }
        var query = base
        query[kSecValueData as String] = Data(password.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func deletePasswords(forSerial serial: String) {
        guard !serial.isEmpty else { return }
        SecItemDelete(baseQuery(serial: serial, alternate: false) as CFDictionary)
        SecItemDelete(baseQuery(serial: serial, alternate: true) as CFDictionary)
    }

    private func baseQuery(serial: String, alternate: Bool) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: apexPasswordService,
            kSecAttrAccount as String: alternate ? serial + "#alternate" : serial,
        ]
    }
}

/// The passwords in memory, for tests. An empty password clears its entry and reports `false`.
final class ApexMemoryPasswordStore: ApexPasswordStore {

    private struct Key: Hashable {
        var serial: String
        var alternate: Bool
    }

    private let lock = NSLock()
    private var values: [Key: String] = [:]

    func password(forSerial serial: String, alternate: Bool) -> String? {
        guard !serial.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return values[Key(serial: serial, alternate: alternate)]
    }

    func setPassword(_ password: String, forSerial serial: String, alternate: Bool) -> Bool {
        guard !serial.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        let key = Key(serial: serial, alternate: alternate)
        guard !password.isEmpty else {
            values.removeValue(forKey: key)
            return false
        }
        values[key] = password
        return true
    }

    func deletePasswords(forSerial serial: String) {
        guard !serial.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: Key(serial: serial, alternate: false))
        values.removeValue(forKey: Key(serial: serial, alternate: true))
    }
}
