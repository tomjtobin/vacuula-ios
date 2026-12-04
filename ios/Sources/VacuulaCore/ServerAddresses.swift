import Foundation

public struct SavedServerAddresses: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case home, vpn
        public var title: String { self == .home ? "Home" : "VPN" }
    }

    public var home: String
    public var vpn: String

    public init(home: String = "", vpn: String = "") {
        self.home = home
        self.vpn = vpn
    }

    public func text(_ kind: Kind) -> String {
        switch kind {
        case .home: return home
        case .vpn: return vpn
        }
    }

    public func setting(_ kind: Kind, text: String) -> SavedServerAddresses {
        var copy = self
        switch kind {
        case .home: copy.home = text
        case .vpn: copy.vpn = text
        }
        return copy
    }

    /// A blank field is stored as-is and fails here, so one address can stay empty.
    public func origin(_ kind: Kind) throws -> URL {
        let value = text(kind).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw ClientError.message("Enter a server address, such as vacuula.local or 192.168.1.100.")
        }
        return try ServerIdentity.normalizedURL(value)
    }

    public static let storageKey = "server-addresses"

    public static func load(defaults: UserDefaults) -> SavedServerAddresses {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(SavedServerAddresses.self, from: data) else { return .init() }
        return saved
    }

    public func save(defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    public var hasEndpoint: Bool {
        !home.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !vpn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Home candidates first, then the VPN address. A blank field is skipped. An invalid field is reported and not contacted.
public struct ConnectionPlan: Equatable, Sendable {
    public var home: [URL]
    public var vpn: URL?
    public var homeError: String?
    public var vpnError: String?

    public init(home: [URL] = [], vpn: URL? = nil, homeError: String? = nil, vpnError: String? = nil) {
        self.home = home
        self.vpn = vpn
        self.homeError = homeError
        self.vpnError = vpnError
    }

    public static func make(addresses: SavedServerAddresses, rememberedHome: URL? = nil) -> ConnectionPlan {
        let vpnResult = validated(.vpn, addresses: addresses)
        var home: [URL] = []
        if let rememberedHome, rememberedHome.absoluteString != vpnResult.url?.absoluteString {
            home.append(rememberedHome)
        }
        let homeResult = validated(.home, addresses: addresses)
        if let url = homeResult.url, !home.contains(where: { $0.absoluteString == url.absoluteString }) {
            home.append(url)
        }
        let vpn = vpnResult.url.flatMap { url in home.contains(where: { $0.absoluteString == url.absoluteString }) ? nil : url }
        return ConnectionPlan(home: home, vpn: vpn, homeError: homeResult.error, vpnError: vpnResult.error)
    }

    private static func validated(_ kind: SavedServerAddresses.Kind, addresses: SavedServerAddresses) -> (url: URL?, error: String?) {
        let text = addresses.text(kind).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return (nil, nil) }
        do { return (try addresses.origin(kind), nil) }
        catch { return (nil, error.localizedDescription) }
    }
}
