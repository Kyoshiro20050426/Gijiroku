import Foundation

enum LLMError: LocalizedError {
    case notConfigured(String)
    case http(Int, String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured(let what): "プロバイダの設定が足りません: \(what)"
        case .http(let code, let body): "APIエラー (HTTP \(code)): \(body.prefix(300))"
        case .badResponse: "APIの応答を読み取れませんでした。"
        }
    }
}

/// Anything that can turn a prompt into text.
protocol LLMProvider {
    var config: ProviderConfig { get }
    /// Quick reachability check (a few seconds at most).
    func isAvailable() async -> Bool
    func complete(system: String, user: String) async throws -> String
}

enum Providers {
    static func make(_ config: ProviderConfig) -> LLMProvider {
        switch config.kind {
        case .openAICompatible: OpenAICompatibleProvider(config: config, apiKey: Keychain.apiKey(for: config.id))
        }
    }
}

/// Any server that speaks the OpenAI Chat Completions API: OpenAI, vLLM, Ollama, LM Studio, a self-hosted relay…
struct OpenAICompatibleProvider: LLMProvider {
    let config: ProviderConfig
    let apiKey: String?

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 900
        c.timeoutIntervalForResource = 1800
        return URLSession(configuration: c)
    }()

    private func endpoint(_ path: String) throws -> URL {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, let url = URL(string: base + path) else { throw LLMError.notConfigured("ベースURL") }
        return url
    }

    private func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if let apiKey, !apiKey.isEmpty { r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        return r
    }

    func isAvailable() async -> Bool {
        guard let url = try? endpoint("/models") else { return false }
        var r = request(url)
        r.timeoutInterval = 5
        guard let (_, response) = try? await Self.session.data(for: r),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func complete(system: String, user: String) async throws -> String {
        guard !config.model.isEmpty else { throw LLMError.notConfigured("モデル名") }
        var r = request(try endpoint("/chat/completions"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "temperature": 0.2,
            "stream": false,
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Self.session.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw LLMError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw LLMError.badResponse }
        return content
    }
}
