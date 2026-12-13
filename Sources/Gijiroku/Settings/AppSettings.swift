import Foundation
import Security

/// One registered LLM endpoint. API keys are kept in the Keychain, never here.
struct ProviderConfig: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case openAICompatible
        var id: String { rawValue }
        var label: String {
            switch self {
            case .openAICompatible: "OpenAI互換 (カスタム)"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .openAICompatible
    var name: String = "新しいプロバイダ"
    /// e.g. https://example.com/v1 (the path that has /chat/completions under it)
    var baseURL: String = ""
    var model: String = ""
    /// Runs on this Mac: summarising with it waits for AC power.
    var isLocal = false
    /// Input budget used to decide when to split the transcript.
    var maxInputTokens = 32_000
}

@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var providers: [ProviderConfig] { didSet { saveProviders() } }
    @Published var selectedProviderID: UUID? { didSet { defaults.set(selectedProviderID?.uuidString, forKey: "selectedProviderID") } }
    /// Root of the minutes output, e.g. an Obsidian vault. nil until chosen.
    @Published var outputDirectory: String? { didSet { defaults.set(outputDirectory, forKey: "outputDirectory") } }
    @Published var outputSubfolder: String { didSet { defaults.set(outputSubfolder, forKey: "outputSubfolder") } }
    /// Whisper language code, or "auto".
    @Published var defaultLanguage: String { didSet { defaults.set(defaultLanguage, forKey: "defaultLanguage") } }
    @Published var whisperModel: String { didSet { defaults.set(whisperModel, forKey: "whisperModel") } }
    /// Optional override of the uv executable path.
    @Published var uvPath: String { didSet { defaults.set(uvPath, forKey: "uvPath") } }
    /// Optional override of the worker project folder (for development).
    @Published var workerPath: String { didSet { defaults.set(workerPath, forKey: "workerPath") } }

    static let languages: [(code: String, label: String)] = [
        ("ja", "日本語"), ("en", "英語"), ("auto", "自動判定"),
    ]

    init() {
        if let data = defaults.data(forKey: "providers"),
           let decoded = try? JSONDecoder().decode([ProviderConfig].self, from: data) {
            providers = decoded
        } else {
            providers = []
        }
        selectedProviderID = defaults.string(forKey: "selectedProviderID").flatMap(UUID.init(uuidString:))
        outputDirectory = defaults.string(forKey: "outputDirectory")
        outputSubfolder = defaults.string(forKey: "outputSubfolder") ?? "議事録"
        defaultLanguage = defaults.string(forKey: "defaultLanguage") ?? "ja"
        whisperModel = defaults.string(forKey: "whisperModel") ?? "mlx-community/whisper-large-v3-turbo"
        uvPath = defaults.string(forKey: "uvPath") ?? ""
        workerPath = defaults.string(forKey: "workerPath") ?? ""
    }

    var selectedProvider: ProviderConfig? {
        providers.first { $0.id == selectedProviderID } ?? providers.first
    }

    var minutesFolder: URL? {
        guard let outputDirectory, !outputDirectory.isEmpty else { return nil }
        let root = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        let sub = outputSubfolder.trimmingCharacters(in: .whitespaces)
        return sub.isEmpty ? root : root.appendingPathComponent(sub, isDirectory: true)
    }

    private func saveProviders() {
        if let data = try? JSONEncoder().encode(providers) { defaults.set(data, forKey: "providers") }
    }
}

/// API keys per provider, stored as generic passwords in the login Keychain.
enum Keychain {
    private static let service = "Gijiroku.provider"

    static func apiKey(for id: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func setAPIKey(_ key: String?, for id: UUID) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
        SecItemDelete(base as CFDictionary)
        guard let key, !key.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrLabel as String] = "Gijiroku API key"
        SecItemAdd(add as CFDictionary, nil)
    }
}
