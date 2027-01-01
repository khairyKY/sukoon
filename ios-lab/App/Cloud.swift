import Foundation
import Security
import SukoonCore

/// Someone whose readings you can see: yourself, or a person you follow.
struct Person: Identifiable, Equatable {
    let id: UUID
    var name: String
    /// The alarms they share with followers; nil = all of them. Urgent low always counts.
    var alarms: [String]?
    var own = false
    /// Someone from LibreLinkUp or Dexcom, not from Sukoon: the name Feeds knows them by.
    var feed: String?
}

struct OnIt: Decodable {
    let follower: UUID
    let name: String?
    let at: String
}

/// The account, and what it may read. The same calls as web/index.html; row-level security decides what each person sees.
actor Cloud {
    static let shared = Cloud()
    enum Problem: Error { case signedOut, offline, refused(String) }

    private struct Session: Codable { var access: String; var refresh: String; var expires: Date; var user: UUID }

    private static let base = URL(string: "https://xfanobficweqlhklsllg.supabase.co")!
    private static let emailPage = "https://khairyky.github.io/sukoon/auth.html"
    /// The publishable key, public by design: web/config.js, which the build puts in the app.
    private static let key: String = {
        let text = Bundle.main.url(forResource: "config", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return text.firstMatch(of: /key: '([^']+)'/).map { String($0.1) } ?? ""
    }()

    private var session: Session?
    private var renewing: Task<Session, Error>?
    /// Goes up with every sign-in and sign-out, so an answer to an older request can be told apart.
    private var turn = 0

    private init() { session = Keychain.read("session").flatMap { try? JSONDecoder().decode(Session.self, from: $0) } }

    var user: UUID? { session?.user }

    // MARK: account

    func signIn(email: String, password: String) async throws {
        keep(try Self.session(from: await send("auth/v1/token?grant_type=password", body: ["email": email, "password": password])))
    }

    /// False when the email has to be confirmed first.
    func create(name: String, email: String, password: String) async throws -> Bool {
        let data = try await send("auth/v1/signup?redirect_to=\(Self.emailPage)", body: ["email": email, "password": password, "data": ["display_name": name]])
        guard let new = try? Self.session(from: data) else { return false }
        keep(new)
        return true
    }

    func forgotPassword(email: String) async throws { _ = try await send("auth/v1/recover?redirect_to=\(Self.emailPage)", body: ["email": email]) }

    func signOut() {
        turn += 1
        session = nil
        renewing = nil
        Keychain.write("session", nil)
    }

    func deleteAccount() async throws {
        _ = try await rest("rpc/delete_my_account", body: [:])
        signOut()
    }

    private func keep(_ new: Session, renewed: Bool = false) {
        if !renewed { turn += 1; renewing = nil }
        session = new
        Keychain.write("session", try? JSONEncoder().encode(new))
    }

    private static func session(from data: Data) throws -> Session {
        struct Answer: Decodable {
            struct User: Decodable { let id: UUID }
            let access_token: String, refresh_token: String, expires_in: Double, user: User
        }
        let a = try JSONDecoder().decode(Answer.self, from: data)
        return Session(access: a.access_token, refresh: a.refresh_token, expires: Date().addingTimeInterval(a.expires_in), user: a.user.id)
    }

    /// Renewed a minute early, by one request at a time: a refresh token works once. No internet never signs you out.
    private func current() async throws -> Session {
        guard let session else { throw Problem.signedOut }
        if session.expires.timeIntervalSinceNow > 60 { return session }
        let mine = turn
        if let renewing {
            let new = try await renewing.value
            guard turn == mine else { throw Problem.signedOut }
            return new
        }
        let task = Task { try Self.session(from: await self.send("auth/v1/token?grant_type=refresh_token", body: ["refresh_token": session.refresh])) }
        renewing = task
        defer { if turn == mine { renewing = nil } }
        do {
            let new = try await task.value
            guard turn == mine else { throw Problem.signedOut }
            keep(new, renewed: true)
            return new
        } catch Problem.refused {
            if turn == mine { signOut() }
            throw Problem.signedOut
        }
    }

    // MARK: people

    func people() async throws -> [Person] {
        struct Follow: Decodable { let owner: UUID }
        struct Profile: Decodable { let id: UUID; let display_name: String }
        struct Shared: Decodable { let id: UUID; let shared_alarms: [String]? }
        struct Row: Decodable { let ts: String }
        let me = try await current().user
        func list(_ ids: [UUID]) -> String { "in.(" + ids.map { $0.uuidString.lowercased() }.joined(separator: ",") + ")" }

        let mine: [Row] = try await get("readings?user_id=eq.\(me.uuidString.lowercased())&limit=1&select=ts")
        let follows: [Follow] = try await get("follows?follower=eq.\(me.uuidString.lowercased())&select=owner")
        let ids = follows.map(\.owner)
        let names: [Profile] = try await get("profiles?id=\(list(ids + [me]))&select=id,display_name")
        // Nil (everything) if they haven't chosen, or the column isn't there yet.
        let shared: [Shared] = ids.isEmpty ? [] : (try? await get("profiles?id=\(list(ids))&select=id,shared_alarms")) ?? []
        func name(_ id: UUID) -> String { names.first { $0.id == id }.map(\.display_name).flatMap { $0.isEmpty ? nil : $0 } ?? "Sukoon" }
        return (mine.isEmpty ? [] : [Person(id: me, name: name(me), own: true)])
            + ids.map { id in Person(id: id, name: name(id), alarms: shared.first { $0.id == id }?.shared_alarms) }
    }

    func redeem(_ code: String) async throws { _ = try await rest("rpc/redeem_invite", body: ["p_code": code]) }

    /// Several pages side by side, so two weeks (20,000 readings) don't come one thousand at a time.
    func readings(_ person: UUID, since: Date) async throws -> [Reading] {
        let wide = since.timeIntervalSinceNow < -2 * 86_400 ? 6 : 2
        var all: [Reading] = []
        for round in 0..<10 {
            let token = try await current().access
            let pages = try await withThrowingTaskGroup(of: [Reading].self) { group in
                for i in 0..<wide {
                    let request = CloudFeed.request(base: Self.base, publicKey: Self.key, token: token, user: person, since: since, offset: (round * wide + i) * CloudFeed.page)
                    group.addTask { try CloudFeed.parse(try await Self.load(request)) }
                }
                return try await group.reduce(into: [[Reading]]()) { $0.append($1) }
            }
            all += pages.joined()
            if pages.contains(where: { $0.count < CloudFeed.page }) { break }
        }
        return all.sorted { $0.at < $1.at }
    }

    /// Who said "I'm on it" in the last half hour. Before the database has that table: nobody.
    func onIt(_ person: UUID) async -> [OnIt] {
        let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-30 * 60))
        return (try? await get("responses?owner=eq.\(person.uuidString.lowercased())&at=gt.\(since)&order=at.desc&select=follower,name,at")) ?? []
    }

    func sayOnIt(_ person: UUID, urgent: Bool) async throws {
        _ = try await rest("responses", body: ["owner": person.uuidString.lowercased(), "kind": urgent ? "URGENT_LOW" : "LOW"])
    }

    /// The widgets' own private read link (the account's "Widget link"), made the first time. Never the sign-in itself.
    func widgetLink(lang: String) async throws -> Store.Link {
        struct Row: Decodable { let token: String }
        let rows: [Row] = try await get("feed_tokens?select=token")
        let token = if let row = rows.first { row.token } else { try JSONDecoder().decode(String.self, from: await rest("rpc/new_feed_token", body: [:])) }
        return Store.Link(feed: Self.base.absoluteString + "/functions/v1/nightscout", token: token, lang: lang)
    }

    // MARK: requests

    func get<T: Decodable>(_ path: String) async throws -> T { try JSONDecoder().decode(T.self, from: await rest(path)) }

    /// Reads; posts when there is a body, or uses the method given.
    func rest(_ path: String, body: [String: Any]? = nil, method: String? = nil) async throws -> Data {
        try await send("rest/v1/" + path, body: body, method: method, token: current().access)
    }

    private func send(_ path: String, body: [String: Any]? = nil, method: String? = nil, token: String? = nil) async throws -> Data {
        guard let url = URL(string: Self.base.absoluteString + "/" + path) else { throw Problem.refused("address") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(Self.key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let method { request.httpMethod = method }
        return try await Self.load(request)
    }

    /// Nothing is kept on disk by the network layer: these are health readings.
    private static let network = URLSession(configuration: .ephemeral)

    private static func load(_ request: URLRequest) async throws -> Data {
        guard let (data, response) = try? await network.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode, status < 500, status != 429 else { throw Problem.offline }
        guard (200..<300).contains(status) else {
            let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            throw Problem.refused(["msg", "message", "error_description"].compactMap { answer?[$0] as? String }.first ?? "\(status)")
        }
        return data
    }
}

/// One small secret on this iPhone only: not in backups, not on other devices.
enum Keychain {
    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.sukoon.app", kSecAttrAccount: name]
    }
    static func read(_ name: String) -> Data? {
        var found: CFTypeRef?
        SecItemCopyMatching(query(name).merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        return found as? Data
    }
    /// True once it's stored. Changed in place, so a crash half-way never loses what was there.
    @discardableResult static func write(_ name: String, _ data: Data?) -> Bool {
        guard let data else { return SecItemDelete(query(name) as CFDictionary) == errSecSuccess }
        let new: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let changed = SecItemUpdate(query(name) as CFDictionary, new as CFDictionary)
        guard changed == errSecItemNotFound else { return changed == errSecSuccess }
        return SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
