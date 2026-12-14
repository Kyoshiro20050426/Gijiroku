import Foundation

enum LLMError: LocalizedError {
    case notConfigured(String)
    case http(Int, String)
    case badResponse
    case refused
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let what): L("プロバイダの設定が足りません: \(what)")
        case .http(let code, let body): L("APIエラー (HTTP \(code)): \(body.prefix(300))")
        case .badResponse: L("APIの応答を読み取れませんでした。")
        case .refused: L("モデルが要約を断りました（安全フィルタ）。別のエンジンで試してください。")
        case .unreachable(let name): L("\(name) に接続できません（URL・APIキー・ネットワークを確認してください）")
        }
    }
}

/// Anything that can turn a prompt into text.
protocol LLMProvider {
    var config: ProviderConfig { get }
    /// Quick reachability check (a few seconds at most).
    func isAvailable() async -> Bool
    func complete(system: String, user: String) async throws -> String
    /// Free what the provider holds once a job is done (e.g. a local model in memory).
    func release() async
}

extension LLMProvider {
    func release() async {}
}

enum Providers {
    static func make(_ config: ProviderConfig, apiKey: String? = nil) -> LLMProvider {
        let key = apiKey ?? Keychain.apiKey(for: config.id)
        switch config.kind {
        case .anthropic:
            return AnthropicProvider(config: config, apiKey: key)
        case .ollama:
            return OllamaProvider(config: config)
        case .openAI, .gemini, .openAICompatible, .lmStudio:
            return OpenAICompatibleProvider(config: config, apiKey: key)
        }
    }

    fileprivate static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 900
        c.timeoutIntervalForResource = 1800
        return URLSession(configuration: c)
    }()

    fileprivate static func endpoint(_ config: ProviderConfig, _ path: String) throws -> URL {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, let url = URL(string: base + path) else { throw LLMError.notConfigured(L("ベースURL")) }
        return url
    }
}

/// Anthropic Messages API (no official Swift SDK, so plain HTTP).
struct AnthropicProvider: LLMProvider {
    let config: ProviderConfig
    let apiKey: String?

    private func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(apiKey ?? "", forHTTPHeaderField: "x-api-key")
        r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return r
    }

    func isAvailable() async -> Bool {
        guard let apiKey, !apiKey.isEmpty, let url = try? Providers.endpoint(config, "/models") else { return false }
        var r = request(url)
        r.timeoutInterval = 5
        guard let (_, response) = try? await Providers.session.data(for: r),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func complete(system: String, user: String) async throws -> String {
        guard let apiKey, !apiKey.isEmpty else { throw LLMError.notConfigured(L("APIキー")) }
        guard !config.model.isEmpty else { throw LLMError.notConfigured(L("モデル名")) }
        var r = request(try Providers.endpoint(config, "/messages"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 16_000,
            "system": system,
            "messages": [["role": "user", "content": user]],
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Providers.session.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw LLMError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw LLMError.badResponse }
        if json["stop_reason"] as? String == "refusal" {
            throw LLMError.refused
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw LLMError.badResponse }
        return text
    }
}

/// Any server that speaks the OpenAI Chat Completions API: OpenAI, vLLM, Ollama, LM Studio, a self-hosted relay…
struct OpenAICompatibleProvider: LLMProvider {
    let config: ProviderConfig
    let apiKey: String?

    private func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        if let apiKey, !apiKey.isEmpty { r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        return r
    }

    func isAvailable() async -> Bool {
        guard let url = try? Providers.endpoint(config, "/models") else { return false }
        var r = request(url)
        r.timeoutInterval = 5
        guard let (_, response) = try? await Providers.session.data(for: r),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func complete(system: String, user: String) async throws -> String {
        guard !config.model.isEmpty else { throw LLMError.notConfigured(L("モデル名")) }
        var r = request(try Providers.endpoint(config, "/chat/completions"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            // No temperature: several hosted reasoning models reject non-default values.
            "stream": false,
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Providers.session.data(for: r)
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

/// Ollama's own chat API. Unlike its OpenAI-compatible endpoint, it takes the context
/// length (`num_ctx`); otherwise Ollama loads the model with a small default (4,096 tokens
/// on a 24 GB Mac) and rejects a long transcript.
struct OllamaProvider: LLMProvider {
    let config: ProviderConfig

    /// The base URL is entered as the OpenAI-style one (…/v1); the native API sits at the root.
    private func url(_ path: String) throws -> URL {
        var base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { base.removeLast(3) }
        guard !base.isEmpty, let url = URL(string: base + path) else { throw LLMError.notConfigured(L("ベースURL")) }
        return url
    }

    func isAvailable() async -> Bool {
        guard let url = try? url("/api/tags") else { return false }
        var r = URLRequest(url: url)
        r.timeoutInterval = 5
        guard let (_, response) = try? await Providers.session.data(for: r),
              let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    /// Ollama keeps a model loaded after a request (5 minutes by default, or longer if set).
    /// A request with `keep_alive: 0` and no prompt unloads it now and frees its memory.
    func release() async {
        guard !config.model.isEmpty, let url = try? url("/api/generate") else { return }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 10
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["model": config.model, "keep_alive": 0] as [String: Any])
        _ = try? await Providers.session.data(for: r)
    }

    func complete(system: String, user: String) async throws -> String {
        guard !config.model.isEmpty else { throw LLMError.notConfigured(L("モデル名")) }
        var r = URLRequest(url: try url("/api/chat"))
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": config.model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "stream": false,
            "options": ["num_ctx": config.maxInputTokens],
        ]
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await Providers.session.data(for: r)
        guard let http = response as? HTTPURLResponse else { throw LLMError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, String(decoding: data, as: UTF8.self))
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw LLMError.badResponse }
        return content
    }
}
