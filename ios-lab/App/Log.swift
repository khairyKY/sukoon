import AVFAudio
import SwiftUI

/// What happened and when, one JSON line each, in the app's Documents folder (Files app, or Share).
/// Only fake readings ever get here: a real sensor test logs what happened, never a reading or an ID.
final class LabLog: ObservableObject {
    static let shared = LabLog()
    let file = URL.documentsDirectory.appending(path: "phone.jsonl")
    @Published private(set) var lines: [String] = []

    func add(_ event: String, _ more: [String: Any] = [:]) {
        let now = Date()
        var entry = more
        entry["t"] = (now.timeIntervalSince1970 * 1000).rounded() / 1000
        entry["event"] = event
        entry["app"] = switch UIApplication.shared.applicationState {
        case .active: "open"
        case .inactive: "inactive"
        default: "background"
        }
        if var data = try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys) {
            data.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: file) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
            }
        }
        let detail = more.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        lines.insert("\(now.formatted(date: .omitted, time: .standard)) \(event) \(detail)", at: 0)
        if lines.count > 60 { lines.removeLast() }
    }

    func clear() {
        try? FileManager.default.removeItem(at: file)
        lines = []
    }
}

/// When the free signature runs out, from the profile the signing tool put in the app.
func signatureEnds() -> Date? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
          start.lowerBound < end.upperBound,
          let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
    else { return nil }
    return plist["ExpirationDate"] as? Date
}
