import Foundation
import Security

/// One registered LLM endpoint. API keys are kept in the Keychain, never here.
struct ProviderConfig: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case openAI, gemini, anthropic, openAICompatible, ollama, lmStudio
        var id: String { rawValue }

        var label: String {
            switch self {
            case .openAI: "OpenAI"
            case .gemini: "Gemini"
            case .anthropic: "Anthropic (Claude)"
            case .openAICompatible: L("OpenAI互換（カスタム）")
            case .ollama: L("Ollama（ローカル）")
            case .lmStudio: L("LM Studio（ローカル）")
            }
        }

        var defaultBaseURL: String {
            switch self {
            case .openAI: "https://api.openai.com/v1"
            case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
            case .anthropic: "https://api.anthropic.com/v1"
            case .openAICompatible: ""
            case .ollama: "http://localhost:11434/v1"
            case .lmStudio: "http://localhost:1234/v1"
            }
        }

        var modelPlaceholder: String {
            switch self {
            case .openAI: L("例: gpt-4.1-mini")
            case .gemini: L("例: gemini-2.5-flash")
            case .anthropic: L("例: claude-opus-5-5")
            case .openAICompatible: L("例: gpt-oss:120b")
            case .ollama: L("例: gemma4:12b")
            case .lmStudio: L("読み込んだモデルのID")
            }
        }

        /// Default name of a new provider of this kind.
        var shortName: String {
            switch self {
            case .openAI: "OpenAI"
            case .gemini: "Gemini"
            case .anthropic: "Anthropic"
            case .openAICompatible: L("OpenAI互換")
            case .ollama: "Ollama"
            case .lmStudio: "LM Studio"
            }
        }

        var isLocal: Bool { self == .ollama || self == .lmStudio }
        var needsAPIKey: Bool { self == .openAI || self == .gemini || self == .anthropic }
        /// Only the custom kind lets the user edit the URL by default.
        var fixedURL: Bool { self == .openAI || self == .gemini || self == .anthropic }

        var defaultMaxInputTokens: Int {
            switch self {
            case .openAI, .gemini, .anthropic: 120_000
            case .openAICompatible: 32_000
            case .ollama: 32_768
            case .lmStudio: 16_000
            }
        }
    }

    var id = UUID()
    var kind: Kind = .openAICompatible
    var name: String = L("新しいプロバイダ")
    /// e.g. https://example.com/v1 (the path that has /chat/completions under it)
    var baseURL: String = ""
    var model: String = ""
    /// Runs on this Mac: summarising with it waits for AC power.
    var isLocal = false
    /// Input budget used to decide when to split the transcript.
    /// For Ollama this is the context length the model is loaded with (`num_ctx`).
    var maxInputTokens = 32_000

    /// How many transcript characters go into one request.
    var inputCharBudget: Int {
        if kind == .ollama {
            // The context also has to hold the prompt, the model's thinking and the minutes.
            // A timestamped Japanese transcript measured about 0.63 tokens per character on Gemma.
            return max(2_000, Int(Double(maxInputTokens - 12_000) / 0.65))
        }
        // Japanese is roughly one token per character; keep half the budget for the prompt and the answer.
        return max(2_000, maxInputTokens / 2)
    }

    static func preset(_ kind: Kind) -> ProviderConfig {
        var c = ProviderConfig()
        c.kind = kind
        c.name = kind.shortName
        c.baseURL = kind.defaultBaseURL
        c.isLocal = kind.isLocal
        c.maxInputTokens = kind.defaultMaxInputTokens
        return c
    }
}

/// What "推論エンジン" means for one summary: the priority list, or one provider.
enum EngineChoice: Codable, Hashable {
    case auto
    case provider(UUID)
}

@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var providers: [ProviderConfig] { didSet { saveProviders() } }
    /// Engine preselected on the inference page.
    @Published var defaultEngine: EngineChoice {
        didSet { defaults.set(try? JSONEncoder().encode(defaultEngine), forKey: "defaultEngine") }
    }
    /// Remove the speakers' sound from the mic track when both sources were recorded.
    @Published var echoCancellation: Bool { didSet { defaults.set(echoCancellation, forKey: "echoCancellation") } }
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

    // Backup
    @Published var backupEnabled: Bool { didSet { defaults.set(backupEnabled, forKey: "backupEnabled") } }
    /// A synced folder (Google Drive, iCloud Drive, Dropbox, …) or any other folder.
    @Published var backupDirectory: String? { didSet { defaults.set(backupDirectory, forKey: "backupDirectory") } }
    /// Days after the backup started before the audio and transcript on this Mac are removed. 0 keeps them.
    @Published var deleteLocalAfterDays: Int { didSet { defaults.set(deleteLocalAfterDays, forKey: "deleteLocalAfterDays") } }

    // Power
    /// Keep the Mac awake with the lid closed while recording (needs a one-time admin setup).
    @Published var preventLidSleep: Bool { didSet { defaults.set(preventLidSleep, forKey: "preventLidSleep") } }
    @Published var batteryWarnPercent: Int { didSet { defaults.set(batteryWarnPercent, forKey: "batteryWarnPercent") } }
    @Published var batteryStopPercent: Int { didSet { defaults.set(batteryStopPercent, forKey: "batteryStopPercent") } }

    // General
    /// ⌥⌘R starts and stops recording from any app.
    @Published var globalShortcut: Bool { didSet { defaults.set(globalShortcut, forKey: "globalShortcut") } }
    @Published var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: "onboardingDone") } }

    static let languages: [(code: String, label: String)] = [
        ("ja", L("日本語")), ("en", L("英語")), ("auto", L("自動判定")),
    ]

    init() {
        if let data = defaults.data(forKey: "providers"),
           var decoded = try? JSONDecoder().decode([ProviderConfig].self, from: data) {
            // Ollama entries saved with the old default (16,000) get the new context length.
            for i in decoded.indices where decoded[i].kind == .ollama && decoded[i].maxInputTokens == 16_000 {
                decoded[i].maxInputTokens = ProviderConfig.Kind.ollama.defaultMaxInputTokens
            }
            providers = decoded
        } else {
            providers = []
        }
        defaultEngine = defaults.data(forKey: "defaultEngine")
            .flatMap { try? JSONDecoder().decode(EngineChoice.self, from: $0) } ?? .auto
        echoCancellation = defaults.object(forKey: "echoCancellation") as? Bool ?? true
        outputDirectory = defaults.string(forKey: "outputDirectory")
        outputSubfolder = defaults.string(forKey: "outputSubfolder") ?? L("議事録")
        let japaneseUI = Bundle.main.preferredLocalizations.first?.hasPrefix("ja") ?? true
        defaultLanguage = defaults.string(forKey: "defaultLanguage") ?? (japaneseUI ? "ja" : "en")
        whisperModel = defaults.string(forKey: "whisperModel") ?? "mlx-community/whisper-large-v3-turbo"
        uvPath = defaults.string(forKey: "uvPath") ?? ""
        workerPath = defaults.string(forKey: "workerPath") ?? ""
        backupEnabled = defaults.bool(forKey: "backupEnabled")
        backupDirectory = defaults.string(forKey: "backupDirectory")
        deleteLocalAfterDays = defaults.object(forKey: "deleteLocalAfterDays") as? Int ?? 1
        preventLidSleep = defaults.bool(forKey: "preventLidSleep")
        batteryWarnPercent = defaults.object(forKey: "batteryWarnPercent") as? Int ?? 20
        batteryStopPercent = defaults.object(forKey: "batteryStopPercent") as? Int ?? 10
        globalShortcut = defaults.object(forKey: "globalShortcut") as? Bool ?? true
        onboardingDone = defaults.bool(forKey: "onboardingDone")
    }

    /// `<backup folder>/Gijiroku`, when backup is on and a folder is chosen.
    var backupRoot: URL? {
        guard backupEnabled, let backupDirectory, !backupDirectory.isEmpty else { return nil }
        return URL(fileURLWithPath: backupDirectory, isDirectory: true).appendingPathComponent("Gijiroku", isDirectory: true)
    }

    func provider(_ id: UUID) -> ProviderConfig? { providers.first { $0.id == id } }

    /// Options for an engine picker: "自動" and every provider.
    var engineOptions: [(value: EngineChoice, label: String)] {
        [(.auto, L("自動（優先順位どおり）"))] + providers.map { (.provider($0.id), $0.isLocal ? L("\($0.name)（ローカル）") : $0.name) }
    }

    /// The providers to try, in order, for a choice.
    func chain(for choice: EngineChoice) -> [ProviderConfig] {
        switch choice {
        case .auto: providers
        case .provider(let id): provider(id).map { [$0] } ?? []
        }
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
