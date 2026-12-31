import CryptoKit
import Foundation

/// The folder the app and its widgets share (an App Group). Compiled into both.
enum Store {
    /// What the widgets need: the account's private read link (the app's "Widget link") and the page's language.
    /// Never the sign-in: its refresh token changes on every use, so a widget using it would sign the app out.
    struct Link: Codable, Equatable {
        var feed: String
        var token: String
        var lang: String
    }

    static let group = "group.com.sukoon.app"

    /// SideStore and iloader rename the group when they sign ("group.com.sukoon.app.<team>"). The signing
    /// profile inside each bundle has the real name; ALTAppGroups is older SideStore's copy of it.
    static func groupNames(profile: Data?, info: [String: Any]) -> [String] {
        let names = groups(inProfile: profile) + (info["ALTAppGroups"] as? [String] ?? [])
        return names.filter { $0 == group || $0.hasPrefix(group + ".") } + [group]
    }

    /// A profile is a signed envelope around a plain property list.
    static func groups(inProfile data: Data?) -> [String] {
        guard let data, let from = data.range(of: Data("<?xml".utf8)),
              let to = data.range(of: Data("</plist>".utf8), in: from.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: from.lowerBound..<to.upperBound), format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// nil when this install wasn't signed with a shared folder.
    static let folder: URL? = {
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }
        return groupNames(profile: profile, info: Bundle.main.infoDictionary ?? [:]).lazy
            .compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first
    }()

    private static var linkFile: URL? { folder?.appendingPathComponent("widget-link.json") }

    /// Each link has its own file, so an answer that lands after a change of account can't show up under the new one.
    static func readingsName(_ token: String) -> String {
        "readings-" + SHA256.hash(data: Data(token.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    static func link() -> Link? {
        linkFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Link.self, from: $0) }
    }

    /// nil = signed out. Readings kept for any other link go.
    static func save(_ link: Link?) throws {
        guard let folder, let linkFile else { throw CocoaError(.fileNoSuchFile) }
        let files = FileManager.default
        if let link { try JSONEncoder().encode(link).write(to: linkFile, options: .atomic) } else if files.fileExists(atPath: linkFile.path) { try files.removeItem(at: linkFile) }
        let keep = link.map { readingsName($0.token) }
        for name in try files.contentsOfDirectory(atPath: folder.path) where name.hasPrefix("readings-") && name != keep {
            try files.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
