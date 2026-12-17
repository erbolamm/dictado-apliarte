import Foundation

struct AssistantAlertSettings {
    static let shared = Self()
    private static let endpointKey = "DictadoApliArte.AssistantAlertEndpoint"
    private static let enabledKey = "DictadoApliArte.AssistantAlertsEnabled"

    var defaults = UserDefaults.standard

    var endpointText: String {
        defaults.string(forKey: Self.endpointKey) ?? ""
    }

    var endpoint: URL? { Self.localEndpoint(from: endpointText) }

    @discardableResult
    func setEndpoint(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: Self.endpointKey)
            return true
        }
        guard let url = Self.localEndpoint(from: trimmed) else { return false }
        defaults.set(url.absoluteString, forKey: Self.endpointKey)
        return true
    }

    static func localEndpoint(from value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host),
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let url = parts.url else { return nil }
        if let port = parts.port, !(1...65535).contains(port) { return nil }
        return url
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
}
