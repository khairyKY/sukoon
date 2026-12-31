import Foundation
import SukoonCore

/// Account sharing operations on the same tables as Android.
extension Cloud {
    /// An unused invitation and its server expiry time.
    struct Invite: Identifiable {
        let code: String
        let expiresAt: Date
        var id: String { code }
    }

    /// A profile used to name people in the sharing lists.
    private struct NamedProfile: Decodable {
        let id: UUID
        let display_name: String?

        var name: String { display_name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    }

    func createInvite() async throws -> String {
        _ = try sharingUser()
        let alphabet = Array(InviteCode.alphabet)
        var random = SystemRandomNumberGenerator()
        let code = String((0..<InviteCode.length).map { _ in
            alphabet[Int.random(in: alphabet.indices, using: &random)]
        })
        _ = try await rest("invites", body: ["code": code])
        return code
    }

    func openInvites() async throws -> [Invite] {
        struct Row: Decodable {
            let code: String
            let expires_at: String
        }

        let owner = try sharingUser().uuidString.lowercased()
        let now = ISO8601DateFormatter().string(from: Date())
        let path = "invites?owner=eq.\(owner)&used_by=is.null&expires_at=gt.\(now)&order=created_at.desc&select=code,expires_at"
        let rows: [Row] = try await get(path)
        return try rows.map { row in
            guard InviteCode.find(row.code) == row.code else { throw URLError(.cannotParseResponse) }
            return Invite(code: row.code, expiresAt: try Self.sharingDate(row.expires_at))
        }
    }

    func cancelInvite(code: String) async throws {
        guard InviteCode.find(code) == code else { throw URLError(.badURL) }
        let owner = try sharingUser().uuidString.lowercased()
        _ = try await rest("invites?code=eq.\(code)&owner=eq.\(owner)", body: nil, method: "DELETE")
    }

    func followers() async throws -> [Person] {
        struct Follow: Decodable { let follower: UUID }

        let owner = try sharingUser().uuidString.lowercased()
        let follows: [Follow] = try await get("follows?owner=eq.\(owner)&select=follower")
        let ids = follows.map(\.follower)
        let profiles = try await sharingNames(ids)
        return ids.map { Person(id: $0, name: profiles[$0] ?? "…") }
    }

    func followedPeople() async throws -> [Person] {
        struct Follow: Decodable { let owner: UUID }

        let follower = try sharingUser().uuidString.lowercased()
        let follows: [Follow] = try await get("follows?follower=eq.\(follower)&select=owner")
        let ids = follows.map(\.owner)
        let profiles = try await sharingNames(ids)
        return ids.map { Person(id: $0, name: profiles[$0] ?? "…") }
    }

    func latestSharedReading(_ person: UUID) async throws -> Reading? {
        struct Row: Decodable {
            let ts: String
            let mg_dl: Int
            let trend: Int?
        }

        let id = person.uuidString.lowercased()
        let rows: [Row] = try await get("readings?user_id=eq.\(id)&order=ts.desc&limit=1&select=ts,mg_dl,trend")
        guard let row = rows.first else { return nil }
        let trend = row.trend.flatMap { $0 == 9 ? nil : min(2, max(-2, $0)) }
        return Reading(at: try Self.sharingDate(row.ts), mgDl: row.mg_dl, trend: trend)
    }

    func stopFollowing(_ owner: UUID) async throws {
        let follower = try sharingUser().uuidString.lowercased()
        let path = "follows?owner=eq.\(owner.uuidString.lowercased())&follower=eq.\(follower)"
        _ = try await rest(path, body: nil, method: "DELETE")
    }

    func removeFollower(_ follower: UUID) async throws {
        let owner = try sharingUser().uuidString.lowercased()
        let path = "follows?owner=eq.\(owner)&follower=eq.\(follower.uuidString.lowercased())"
        _ = try await rest(path, body: nil, method: "DELETE")
    }

    func myName() async throws -> String {
        let id = try sharingUser().uuidString.lowercased()
        let rows: [NamedProfile] = try await get("profiles?id=eq.\(id)&select=id,display_name")
        return rows.first?.name ?? ""
    }

    func setName(_ name: String) async throws {
        let account = try sharingUser()
        let id = account.uuidString.lowercased()
        let path = "profiles?id=eq.\(id)"
        let value = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let rows: [NamedProfile] = try await get(path + "&select=id,display_name")
        guard user == account else { throw Problem.signedOut }
        if rows.isEmpty {
            _ = try await rest("profiles?on_conflict=id", body: ["id": id, "display_name": value])
        } else {
            _ = try await rest(path, body: ["display_name": value], method: "PATCH")
        }
        guard user == account else { throw Problem.signedOut }
        let saved: [NamedProfile] = try await get(path + "&select=id,display_name")
        guard let profile = saved.first, profile.name == value else { throw Problem.refused("profile update") }
    }

    func mySharedAlarms() async throws -> Set<String>? {
        try await sharedAlarms(of: sharingUser())
    }

    func publishSharedAlarms(_ alarms: Set<String>) async throws {
        let account = try sharingUser()
        let id = account.uuidString.lowercased()
        let values = alarms.union(["URGENT_LOW"])
        _ = try await rest("profiles?id=eq.\(id)", body: ["shared_alarms": values.sorted()], method: "PATCH")
        guard user == account else { throw Problem.signedOut }
        guard try await sharedAlarms(of: account) == values else { throw Problem.refused("profile update") }
    }

    private func sharedAlarms(of account: UUID) async throws -> Set<String>? {
        struct Row: Decodable { let shared_alarms: [String]? }

        let id = account.uuidString.lowercased()
        let rows: [Row] = try await get("profiles?id=eq.\(id)&select=shared_alarms")
        guard let alarms = rows.first?.shared_alarms else { return nil }
        return Set(alarms).union(["URGENT_LOW"])
    }

    private func sharingUser() throws -> UUID {
        guard let user else { throw Problem.signedOut }
        return user
    }

    private func sharingNames(_ ids: [UUID]) async throws -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }
        let filter = ids.map { $0.uuidString.lowercased() }.joined(separator: ",")
        let profiles: [NamedProfile] = try await get("profiles?id=in.(\(filter))&select=id,display_name")
        return Dictionary(uniqueKeysWithValues: profiles.filter { !$0.name.isEmpty }.map { ($0.id, $0.name) })
    }

    private static func sharingDate(_ text: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: text) else { throw URLError(.cannotParseResponse) }
        return date
    }
}
