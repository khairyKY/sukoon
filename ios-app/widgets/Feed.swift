import Foundation

/// How the reading arrives: the only part to replace when the widgets move into the native app.
enum Feed {
    enum Problem: Error {
        case noFolder, openApp, offline
        var words: KeyPath<Words, String> {
            switch self {
            case .noFolder: \.noFolder
            case .openApp: \.openApp
            case .offline: \.offline
            }
        }
    }

    /// Today's readings and at least 4 hours of them; the last answer when there is no network (its age shows).
    static func load() async -> Result<[Reading], Problem> {
        guard let folder = Store.folder else { return .failure(.noFolder) }
        guard let link = Store.link(), let url = URL(string: link.feed) else { return .failure(.openApp) }
        let file = folder.appendingPathComponent(Store.readingsName(link.token))
        let saved = (try? Data(contentsOf: file)).flatMap(Reading.parse)
        // Several widgets refresh together: one download is enough for all of them.
        if let saved, let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           (0..<45).contains(Date().timeIntervalSince(written)) { return .success(saved) }

        let sinceMidnight = Int(Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) / 60)
        var request = URLRequest(url: url.appendingPathComponent("api/v1/entries.json").appending(queryItems: [URLQueryItem(name: "count", value: String(max(240, sinceMidnight)))]))
        request.setValue(link.token, forHTTPHeaderField: "api-secret") // a header, so it never sits in an address or a log
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let answer = try? await URLSession(configuration: .ephemeral).data(for: request)
        guard Store.link()?.token == link.token else { return .failure(.openApp) } // signed out or switched meanwhile
        guard let (data, response) = answer else { return saved.map { .success($0) } ?? .failure(.offline) }
        if (response as? HTTPURLResponse)?.statusCode == 401 { // a new Widget link was made; opening the app picks it up
            try? FileManager.default.removeItem(at: file)
            return .failure(.openApp)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let readings = Reading.parse(data) else { return saved.map { .success($0) } ?? .failure(.offline) }
        try? data.write(to: file, options: .atomic)
        return .success(readings)
    }
}
