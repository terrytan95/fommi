import Foundation
import Security

enum WidgetKeychain {
    static var query: [CFString: Any]? {
        #if targetEnvironment(simulator)
        let group = "SIMULATOR0.dev.terrytan.Fommi.widget-list"
        #else
        let suffix = ".dev.terrytan.Fommi.widget-list"
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FommiWidgetGroup") as? String,
              group.hasSuffix(suffix), group.count == 10 + suffix.count,
              group.prefix(10).allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
        else { return nil }
        #endif
        return [kSecClass: kSecClassGenericPassword, kSecAttrAccessGroup: group,
                kSecAttrService: "dev.terrytan.Fommi.widget-list", kSecAttrAccount: "computers-v1",
                kSecUseDataProtectionKeychain: true, kSecAttrSynchronizable: false]
    }

    static func read() -> WidgetCatalog? {
        guard var request = query else { return nil }
        request[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return WidgetCatalog.decode(data)
    }
}
