import Foundation
import Security

final class KeychainStore {
    static let shared = KeychainStore()

    enum Key: String {
        case token = "zeeho_token"
        case userId = "zeeho_user_id"
        case selectedVin = "widget_selected_vin"
        case widgetSnap = "widget_snap_json"
        case widgetImage = "widget_vehicle_image"
        /// 本地续航历史的重装备份。iOS 删除 App 不会删除钥匙串，
        /// 重新安装后 RangeEstimateStore 会自动从这里恢复。
        case rangeHistory = "range_history_json"
    }

    private let service = "com.liruixin.jihedrive"
    private let accessGroup: String? = nil

    func value(for key: Key) -> String? {
        if let data = data(for: key) {
            return String(data: data, encoding: .utf8)
        }
        return nil
    }

    func set(_ value: String?, for key: Key) {
        _ = setData(value?.data(using: .utf8), for: key)
    }

    func data(for key: Key) -> Data? {
        if let data = read(key, group: accessGroup), !data.isEmpty { return data }
        return read(key, group: nil)
    }

    @discardableResult
    func setData(_ value: Data?, for key: Key) -> Bool {
        var ok = write(value, key: key, group: nil)
        if accessGroup != nil {
            ok = write(value, key: key, group: accessGroup) && ok
        }
        return ok
    }

    private func read(_ key: Key, group: String?) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return data
    }

    @discardableResult
    private func write(_ value: Data?, key: Key, group: String?) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
        if let group { query[kSecAttrAccessGroup as String] = group }
        SecItemDelete(query as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
