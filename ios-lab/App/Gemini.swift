import Foundation
import SukoonCore

/// Sends requests with the user's key and follows Android's model order.
enum Gemini {
    /// Yields the full answer so far, preserving spacing between pieces.
    static func stream(turns: [ChatTurn], system: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    let answer = try await generate(turns: turns, system: system, images: []) {
                        _ = continuation.yield($0)
                    }
                    try Task.checkCancellation()
                    continuation.yield(answer)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Gets a complete answer, with any JPEGs attached to the last turn.
    static func reply(turns: [ChatTurn], system: String, images: [Data] = []) async throws -> String {
        try await generate(turns: turns, system: system, images: images, onText: nil)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = GeminiClient.readTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: GeminiRedirects(), delegateQueue: nil)
    }()

    private static func generate(
        turns: [ChatTurn], system: String, images: [Data], onText: ((String) -> Void)?
    ) async throws -> String {
        try Task.checkCancellation()
        let key = GeminiKey.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw GeminiProblem.noKey }
        let body = try GeminiClient.requestBody(systemPrompt: system, turns: turns, images: images)
        var plainBody: Data?
        var last = GeminiProblem.busy(0)

        for model in GeminiClient.MODELS {
            try Task.checkCancellation()
            let request = try GeminiClient.request(model: model, key: key, body: body, stream: onText != nil)
            var result = try await post(request, onText: onText)
            if result.code == 400 {
                if plainBody == nil {
                    plainBody = try GeminiClient.requestBody(
                        systemPrompt: system, turns: turns, images: images, thinkingOff: false
                    )
                }
                if let plainBody {
                    try Task.checkCancellation()
                    let retry = try GeminiClient.request(model: model, key: key, body: plainBody, stream: onText != nil)
                    result = try await post(retry, onText: onText)
                }
            }

            if result.code == 200 {
                if onText == nil {
                    guard let text = try GeminiClient.replyText(result.body) else { throw GeminiProblem.empty }
                    return text
                }
                if !result.body.isEmpty { return result.body }
                last = .empty
            } else {
                last = GeminiProblem.status(result.code, response: result.body)
                if !GeminiClient.worthAnotherModel(code: result.code, response: result.body) { break }
            }
        }
        throw last
    }

    private static func post(
        _ request: URLRequest, onText: ((String) -> Void)?
    ) async throws -> (code: Int, body: String) {
        var emitted = false
        do {
            guard let onText else {
                let (data, response) = try await session.data(for: request)
                return (try status(response), String(decoding: data, as: UTF8.self))
            }

            let (bytes, response) = try await session.bytes(for: request)
            let code = try status(response)
            var text = ""
            guard (200..<300).contains(code) else {
                for try await line in bytes.lines { text += line + "\n" }
                return (code, text)
            }

            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !payload.isEmpty else { continue }
                if payload == "[DONE]" { break }
                let piece = try GeminiClient.partText(payload)
                guard !piece.isEmpty else { continue }
                text += piece
                if emitted || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emitted = true
                    onText(text)
                }
            }
            return (200, text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch let error as URLError where error.code == .timedOut && !emitted {
            try Task.checkCancellation()
            return (GeminiClient.TIMED_OUT, "")
        }
    }

    private static func status(_ response: URLResponse) throws -> Int {
        guard let http = response as? HTTPURLResponse else { throw GeminiProblem.request(0) }
        return http.statusCode
    }
}

/// Keeps the key and request body on the original endpoint.
private final class GeminiRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Carries only the error category and status needed by the screen.
private enum GeminiProblem: Error {
    case noKey, badKey, empty, quota, slow, busy(Int), request(Int)

    static func status(_ code: Int, response: String) -> Self {
        switch GeminiClient.errorText(code: code, response: response) {
        case "ai_err_bad_key": return .badKey
        case "ai_err_request": return .request(code)
        case "ai_err_quota": return .quota
        case "ai_err_slow": return .slow
        default: return .busy(code)
        }
    }
}

/// Gives the screen a localized error without exposing request or response data.
func aiErrorWords(_ error: Error) -> String {
    if let problem = error as? GeminiProblem {
        switch problem {
        case .noKey: return S("ai_err_no_key")
        case .badKey: return S("ai_err_bad_key")
        case .empty: return S("ai_err_empty")
        case .quota: return S("ai_err_quota")
        case .slow: return S("ai_err_slow")
        case .busy(let code): return S("ai_err_busy", code)
        case .request(let code): return S("ai_err_request", code)
        }
    }
    if let transport = error as? URLError {
        return transport.code == .timedOut ? S("ai_err_slow") : S("ai_err_offline")
    }
    if let problem = error as? AiException {
        switch problem {
        case .resource("ai_err_no_key"): return S("ai_err_no_key")
        case .invalidJSON: return S("ai_err_request", 200)
        default: return S("ai_err_request", 0)
        }
    }
    return S("ai_err_request", 0)
}
