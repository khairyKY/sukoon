import Foundation
import Security
import SukoonCore
import SwiftUI

/// The external accounts used to follow glucose readings.
@MainActor
final class Feeds: ObservableObject {
    static let shared = Feeds()

    /// A person reached through a follow service.
    struct Someone: Identifiable {
        let key: String
        let name: String
        var id: String { key }
    }

    /// Local failures with no account or request details.
    enum Problem: Error { case storageRead, storageWrite, signedOut, busy }

    /// One saved LibreLinkUp account and its renewal credentials.
    private struct SavedLibre: Codable, Equatable {
        let email: String
        let password: String
        let token: String
        let expiresAtSeconds: Int64
        let accountId: String
        let host: String

        var account: LibreLinkUp.Account {
            .init(email: email, token: token, expiresAtSeconds: expiresAtSeconds, accountId: accountId, host: host)
        }
    }

    /// One saved Dexcom account. Its session stays in memory.
    private struct SavedDexcom: Codable {
        let username: String
        let password: String
        let region: String
        let accountId: String
        let name: String

        var account: DexcomShare.Account? {
            guard let region = DexcomShare.Region(rawValue: region) else { return nil }
            return .init(username: username, region: region, accountId: accountId, name: name)
        }
    }

    @Published private var libre: SavedLibre?
    @Published private var dexcom: SavedDexcom?
    @Published private(set) var libreConnections: [LibreLinkUp.Connection]?
    @Published private(set) var dexcomLatest: Reading?
    @Published private(set) var libreProblem: Error?
    @Published private(set) var dexcomProblem: Error?

    var libreAccount: LibreLinkUp.Account? { libre?.account }
    var dexcomAccount: DexcomShare.Account? { dexcom?.account }

    private static let libreItem = "librelinkup"
    private static let dexcomItem = "dexcom-share"
    private static let renewalInterval: Duration = .seconds(900)
    private static let componentBytes = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-".utf8)

    private var libreTurn = 0
    private var dexcomTurn = 0
    private var libreSigningIn = false
    private var dexcomSigningIn = false
    private var libreRenewal: Task<SavedLibre, Error>?
    private var dexcomRenewal: Task<String, Error>?
    private var lastLibreRenewal: ContinuousClock.Instant?
    private var lastDexcomRenewal: ContinuousClock.Instant?
    private var dexcomSession: String?

    private let network: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: FeedRedirects(), delegateQueue: nil)
    }()

    private init() {
        do {
            let saved = try FeedVault.load(SavedLibre.self, from: Self.libreItem)
            if let saved, !Self.trustedLibreHost(saved.host) { throw Problem.storageRead }
            libre = saved
        } catch { libreProblem = Problem.storageRead }

        do {
            let saved = try FeedVault.load(SavedDexcom.self, from: Self.dexcomItem)
            if let saved, saved.account == nil { throw Problem.storageRead }
            dexcom = saved
        } catch { dexcomProblem = Problem.storageRead }
    }

    nonisolated static func owns(_ key: String) -> Bool {
        LibreLinkUp.owns(key) || DexcomShare.owns(key)
    }

    func people() async -> [Someone] {
        let turn = libreTurn
        if libre != nil {
            do {
                let found = try await withLibre { try await self.connections($0) }
                try check(turn, libreTurn)
                libreConnections = found
                libreProblem = nil
            } catch is CancellationError {
                return []
            } catch {
                if turn == libreTurn { libreProblem = error }
            }
        }
        var found = (libreConnections ?? []).map {
            Someone(key: LibreLinkUp.idPrefix + $0.patientId, name: $0.name)
        }
        if let account = dexcomAccount {
            found.append(Someone(key: DexcomShare.idPrefix + account.accountId, name: account.displayName))
        }
        return found
    }

    func readings(_ key: String, since: Date) async throws -> [Reading] {
        if LibreLinkUp.owns(key) {
            let id = String(key.dropFirst(LibreLinkUp.idPrefix.count))
            guard Self.validComponent(id) else { throw LluException(problem: .other) }
            return try await withLibre { account in
                let request = try LibreLinkUp.graphRequest(id: key, account: account)
                let data = try await self.libreData(request, list: false)
                return try LibreLinkUp.parseGraph(data, since: since)
            }
        }
        guard let account = dexcomAccount, key == DexcomShare.idPrefix + account.accountId else {
            throw Problem.signedOut
        }
        return try await dexcomReadings(account, since: since)
    }

    func refreshDexcomLatest() async {
        guard let account = dexcomAccount else { return }
        let turn = dexcomTurn
        do {
            let points = try await dexcomReadings(account, since: Date().addingTimeInterval(-1800))
            try check(turn, dexcomTurn)
            dexcomLatest = points.last
            dexcomProblem = nil
        } catch is CancellationError {
            return
        } catch {
            if turn == dexcomTurn { dexcomProblem = error }
        }
    }

    func signInLibre(email: String, password: String) async throws {
        guard !libreSigningIn else { throw Problem.busy }
        libreSigningIn = true
        defer { libreSigningIn = false }
        advanceLibre()
        let turn = libreTurn
        libreProblem = nil
        let new = try await loginLibre(email: email, password: password, host: LibreLinkUp.host)
        try check(turn, libreTurn)
        let found = try await connections(new.account)
        try check(turn, libreTurn)
        try FeedVault.save(new, in: Self.libreItem)
        libre = new
        libreConnections = found
    }

    func signInDexcom(username: String, password: String, region: DexcomShare.Region) async throws {
        try await signInDexcom(username: username, password: password, region: region, name: "")
    }

    func signInDexcom(username: String, password: String, region: DexcomShare.Region, name: String) async throws {
        guard !dexcomSigningIn else { throw Problem.busy }
        dexcomSigningIn = true
        defer { dexcomSigningIn = false }
        advanceDexcom()
        let turn = dexcomTurn
        dexcomProblem = nil
        let request = try DexcomShare.authenticateRequest(username: username, password: password, region: region)
        let id = try await dexcomIdentifier(request)
        try check(turn, dexcomTurn)
        let account = DexcomShare.Account(username: username, region: region, accountId: id, name: name)
        let session = try await openDexcomSession(account, password: password)
        try check(turn, dexcomTurn)
        let points = try await fetchDexcom(account, session: session, since: Date().addingTimeInterval(-1800))
        try check(turn, dexcomTurn)

        let new = SavedDexcom(username: account.username, password: password, region: region.rawValue,
                              accountId: id, name: account.name)
        try FeedVault.save(new, in: Self.dexcomItem)
        dexcom = new
        dexcomSession = session
        dexcomLatest = points.last
    }

    func signOutLibre() {
        advanceLibre()
        do {
            try FeedVault.remove(Self.libreItem)
            libre = nil
            libreConnections = nil
            libreProblem = nil
        } catch { libreProblem = error }
    }

    func signOutDexcom() {
        advanceDexcom()
        do {
            try FeedVault.remove(Self.dexcomItem)
            dexcom = nil
            dexcomSession = nil
            dexcomLatest = nil
            dexcomProblem = nil
        } catch { dexcomProblem = error }
    }

    // MARK: LibreLinkUp

    private func loginLibre(email: String, password: String, host firstHost: String) async throws -> SavedLibre {
        var host = firstHost
        for redirects in 0...2 {
            guard Self.trustedLibreHost(host) else { throw LluException(problem: .other) }
            let request = try LibreLinkUp.loginRequest(email: email, password: password, host: host)
            let answer = try await send(request, unreachable: LluException(problem: .unreachable))
            let data = try LibreLinkUp.response(answer.data, statusCode: answer.status)
            switch try LibreLinkUp.parseLogin(data) {
            case .ok(let token, let expires, let userId):
                guard !token.isEmpty, !userId.isEmpty else { throw LluException(problem: .other) }
                let account = LibreLinkUp.Account(email: email, token: token, expiresAtSeconds: expires,
                                                  userId: userId, host: host)
                return SavedLibre(email: account.email, password: password, token: account.token,
                                  expiresAtSeconds: account.expiresAtSeconds, accountId: account.accountId, host: host)
            case .redirect(let region):
                guard Self.validComponent(region) else { throw LluException(problem: .other) }
                host = try LibreLinkUp.redirectHost(region: region, redirects: redirects)
            case .refused(let problem):
                throw LluException(problem: problem)
            }
        }
        throw LluException(problem: .other)
    }

    private func connections(_ account: LibreLinkUp.Account) async throws -> [LibreLinkUp.Connection] {
        let request = try LibreLinkUp.connectionsRequest(account: account)
        let data = try await libreData(request, list: true)
        var seen: Set<String> = []
        return try LibreLinkUp.parseConnections(data).filter { seen.insert($0.patientId).inserted }
    }

    private func libreData(_ request: URLRequest, list: Bool) async throws -> Data {
        let answer = try await send(request, unreachable: LluException(problem: .unreachable))
        let data = try LibreLinkUp.response(answer.data, statusCode: answer.status)
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (list ? body["data"] is [Any] : body["data"] is [String: Any]) else {
            throw LluException(problem: .other)
        }
        if let status = body["status"], String(describing: status) != "0" {
            throw LluException(problem: .other)
        }
        return data
    }

    private func withLibre<Value>(_ read: (LibreLinkUp.Account) async throws -> Value) async throws -> Value {
        guard let saved = libre else { throw Problem.signedOut }
        let turn = libreTurn
        let value: Value
        do {
            value = try await read(saved.account)
        } catch let error as LluException where LibreLinkUp.shouldRetry(error, retries: 0) {
            try check(turn, libreTurn)
            let new = try await renewLibre(saved, turn: turn)
            try check(turn, libreTurn)
            value = try await read(new.account)
        }
        try check(turn, libreTurn)
        return value
    }

    private func renewLibre(_ old: SavedLibre, turn: Int) async throws -> SavedLibre {
        if let libre, libre != old { return libre }
        if let libreRenewal { return try await libreRenewal.value }
        let now = ContinuousClock().now
        guard !libreSigningIn, Self.canRenew(after: lastLibreRenewal, now: now) else { throw Problem.signedOut }
        lastLibreRenewal = now

        let task = Task {
            let new = try await self.loginLibre(email: old.email, password: old.password, host: old.host)
            try self.check(turn, self.libreTurn)
            try FeedVault.save(new, in: Self.libreItem)
            self.libre = new
            return new
        }
        libreRenewal = task
        defer { if turn == libreTurn { libreRenewal = nil } }
        return try await task.value
    }

    // MARK: Dexcom

    private func dexcomReadings(_ account: DexcomShare.Account, since: Date) async throws -> [Reading] {
        let turn = dexcomTurn
        let session = try await sessionForDexcom(account, turn: turn, rejected: nil)
        try check(turn, dexcomTurn)
        let points: [Reading]
        do {
            points = try await fetchDexcom(account, session: session, since: since)
        } catch let error as DexcomException where DexcomShare.shouldRetry(error, retries: 0) {
            try check(turn, dexcomTurn)
            let new = try await sessionForDexcom(account, turn: turn, rejected: session)
            try check(turn, dexcomTurn)
            do {
                points = try await fetchDexcom(account, session: new, since: since)
            } catch let error as DexcomException where error.sessionEnded {
                try check(turn, dexcomTurn)
                if dexcomSession == new { dexcomSession = nil }
                throw error
            }
        }
        try check(turn, dexcomTurn)
        return points
    }

    private func sessionForDexcom(_ account: DexcomShare.Account, turn: Int, rejected: String?) async throws -> String {
        if let dexcomSession, dexcomSession != rejected { return dexcomSession }
        if let dexcomRenewal { return try await dexcomRenewal.value }
        if rejected != nil { dexcomSession = nil }
        let now = ContinuousClock().now
        guard let saved = dexcom, !dexcomSigningIn,
              Self.canRenew(after: lastDexcomRenewal, now: now) else { throw Problem.signedOut }
        lastDexcomRenewal = now

        let task = Task {
            let session = try await self.openDexcomSession(account, password: saved.password)
            try self.check(turn, self.dexcomTurn)
            self.dexcomSession = session
            return session
        }
        dexcomRenewal = task
        defer { if turn == dexcomTurn { dexcomRenewal = nil } }
        return try await task.value
    }

    private func openDexcomSession(_ account: DexcomShare.Account, password: String) async throws -> String {
        let request = try DexcomShare.sessionRequest(account: account, password: password)
        return try await dexcomIdentifier(request)
    }

    private func dexcomIdentifier(_ request: URLRequest) async throws -> String {
        let data = try await dexcomData(request)
        let value = DexcomShare.unquote(String(decoding: data, as: UTF8.self))
        guard Self.validComponent(value), value != "00000000-0000-0000-0000-000000000000" else {
            throw DexcomException()
        }
        return value
    }

    private func fetchDexcom(_ account: DexcomShare.Account, session: String, since: Date) async throws -> [Reading] {
        let minutes = DexcomShare.minutes(since: since, now: Date())
        let request = try DexcomShare.readingsRequest(region: account.region, sessionId: session, minutes: minutes)
        let data = try await dexcomData(request)
        return try DexcomShare.parseReadings(data, since: since)
    }

    private func dexcomData(_ request: URLRequest) async throws -> Data {
        let answer = try await send(request, unreachable: DexcomException(unreachable: true))
        return try DexcomShare.response(answer.data, statusCode: answer.status)
    }

    // MARK: requests and account changes

    private func send(_ request: URLRequest, unreachable: Error) async throws -> (data: Data, status: Int) {
        do {
            let (data, response) = try await network.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw unreachable }
            return (data, http.statusCode)
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw unreachable
        }
    }

    private func advanceLibre() {
        libreTurn += 1
        libreRenewal?.cancel()
        libreRenewal = nil
    }

    private func advanceDexcom() {
        dexcomTurn += 1
        dexcomRenewal?.cancel()
        dexcomRenewal = nil
    }

    private func check(_ turn: Int, _ current: Int) throws {
        try Task.checkCancellation()
        guard turn == current else { throw CancellationError() }
    }

    private static func canRenew(after last: ContinuousClock.Instant?, now: ContinuousClock.Instant) -> Bool {
        guard let last else { return true }
        return now >= last.advanced(by: renewalInterval)
    }

    private static func validComponent(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { componentBytes.contains($0) }
    }

    private static func trustedLibreHost(_ host: String) -> Bool {
        host.range(of: #"\Ahttps://api(?:-[A-Za-z0-9-]+)?\.libreview\.io\z"#, options: .regularExpression) != nil
    }
}

/// Keeps credentials on the service hosts selected by the request builders.
private final class FeedRedirects: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Stores one JSON item per account and checks that the Keychain kept each change.
private enum FeedVault {
    static func load<Value: Decodable>(_ type: Value.Type, from item: String) throws -> Value? {
        guard let data = try read(item) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    static func save<Value: Encodable>(_ value: Value, in item: String) throws {
        do { try write(JSONEncoder().encode(value), in: item) }
        catch { throw Feeds.Problem.storageWrite }
    }

    static func remove(_ item: String) throws { try write(nil, in: item) }

    private static func write(_ data: Data?, in item: String) throws {
        do {
            Keychain.write(item, data)
            guard try read(item) == data else { throw Feeds.Problem.storageWrite }
        } catch { throw Feeds.Problem.storageWrite }
    }

    private static func read(_ item: String) throws -> Data? {
        if let data = Keychain.read(item) { return data }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.sukoon.app",
            kSecAttrAccount: item,
        ]
        guard SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound else {
            throw Feeds.Problem.storageRead
        }
        return nil
    }
}
