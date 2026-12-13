import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var editing: ProviderConfig?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                providersSection
                outputSection
                transcriptionSection
            }
            .padding(20)
        }
        .frame(width: 620, height: 560)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .environment(\.accent, Palette.idleAccent)
        .sheet(item: $editing) { config in
            ProviderEditor(config: config, isNew: !settings.providers.contains { $0.id == config.id }) { saved in
                if let i = settings.providers.firstIndex(where: { $0.id == saved.id }) {
                    settings.providers[i] = saved
                } else {
                    settings.providers.append(saved)
                    if settings.selectedProviderID == nil { settings.selectedProviderID = saved.id }
                }
                editing = nil
            } onCancel: {
                editing = nil
            }
            .environment(\.accent, Palette.idleAccent)
        }
    }

    private var providersSection: some View {
        box("推論エンジン") {
            if settings.providers.isEmpty {
                Text("まだ登録されていません。OpenAI互換のAPI（自前のサーバー、OpenAI、Ollama、LM Studio など）を追加してください。")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondaryText)
            }
            ForEach(settings.providers) { p in
                HStack(spacing: 8) {
                    Button {
                        settings.selectedProviderID = p.id
                    } label: {
                        Image(systemName: settings.selectedProvider?.id == p.id ? "largecircle.fill.circle" : "circle")
                    }
                    .buttonStyle(.plain)
                    .help("既定のエンジンにする")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name + (p.isLocal ? "（ローカル）" : "")).font(.system(size: 13, weight: .medium))
                        Text("\(p.model)  ·  \(p.baseURL)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("編集") { editing = p }.buttonStyle(SquareButtonStyle(compact: true))
                    Button("削除") {
                        Keychain.setAPIKey(nil, for: p.id)
                        settings.providers.removeAll { $0.id == p.id }
                    }
                    .buttonStyle(SquareButtonStyle(compact: true))
                }
                .padding(.vertical, 4)
            }
            Button("＋ 追加") { editing = ProviderConfig() }
                .buttonStyle(SquareButtonStyle())
        }
    }

    private var outputSection: some View {
        box("議事録の保存先") {
            HStack(spacing: 8) {
                Text(settings.outputDirectory ?? "未設定")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(settings.outputDirectory == nil ? Palette.recordingAccent : Palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("選ぶ…", action: chooseOutput).buttonStyle(SquareButtonStyle(compact: true))
            }
            HStack(spacing: 8) {
                Text("サブフォルダ").font(.system(size: 12))
                TextField("議事録", text: $settings.outputSubfolder).squareField().frame(width: 200)
            }
            Text("Obsidian の vault を選ぶと、そのまま Obsidian のノートとして読めます。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
        }
    }

    private var transcriptionSection: some View {
        box("文字起こし") {
            HStack(spacing: 8) {
                Text("既定の言語").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                SquarePicker(
                    options: AppSettings.languages.map { ($0.code, $0.label) },
                    selection: $settings.defaultLanguage,
                    width: 140
                )
            }
            labeledField("Whisperモデル", text: $settings.whisperModel, placeholder: "mlx-community/whisper-large-v3-turbo")
            labeledField("uv の場所", text: $settings.uvPath, placeholder: "空欄で自動検出")
            labeledField("ワーカーの場所", text: $settings.workerPath, placeholder: "空欄で自動検出（開発用）")
        }
    }

    private func labeledField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).frame(width: 110, alignment: .leading)
            TextField(placeholder, text: text).squareField()
        }
    }

    private func box<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(Palette.surface))
        .overlay(Rectangle().stroke(Palette.line, lineWidth: 1))
    }

    private func chooseOutput() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "選択"
        panel.message = "議事録を保存するフォルダ（Obsidian の vault など）を選んでください"
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDirectory = url.path
        }
    }
}

private struct ProviderEditor: View {
    @State var config: ProviderConfig
    let isNew: Bool
    var onSave: (ProviderConfig) -> Void
    var onCancel: () -> Void

    @State private var apiKey = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "推論エンジンを追加" : "推論エンジンを編集").font(.system(size: 14, weight: .semibold))
            field("名前", text: $config.name, placeholder: "例: 研究室サーバー")
            field("ベースURL", text: $config.baseURL, placeholder: "https://example.com/v1")
            field("モデル名", text: $config.model, placeholder: "例: gpt-oss:120b")
            HStack(spacing: 8) {
                Text("APIキー").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                SecureField("不要なら空欄", text: $apiKey).squareField()
            }
            HStack(spacing: 8) {
                Text("最大入力トークン").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                TextField("32000", value: $config.maxInputTokens, format: .number).squareField().frame(width: 120)
                Text("これを超える書き起こしは分割して要約します").font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
            }
            Toggle("このMacで動くモデル（ローカル）", isOn: $config.isLocal)
                .toggleStyle(SquareToggleStyle())
            HStack(spacing: 8) {
                Button("接続テスト", action: test).buttonStyle(SquareButtonStyle(compact: true)).disabled(testing)
                if testing { ProgressView().controlSize(.small) }
                if let testResult { Text(testResult).font(.system(size: 11)) }
            }
            HStack {
                Spacer()
                Button("キャンセル", action: onCancel).buttonStyle(SquareButtonStyle())
                Button("保存") {
                    Keychain.setAPIKey(apiKey, for: config.id)
                    onSave(config)
                }
                .buttonStyle(SquareButtonStyle(filled: true))
                .disabled(config.baseURL.isEmpty || config.model.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .onAppear { apiKey = Keychain.apiKey(for: config.id) ?? "" }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).frame(width: 110, alignment: .leading)
            TextField(placeholder, text: text).squareField()
        }
    }

    private func test() {
        testing = true
        testResult = nil
        let provider = OpenAICompatibleProvider(config: config, apiKey: apiKey)
        Task {
            let ok = await provider.isAvailable()
            testing = false
            testResult = ok ? "接続できました" : "接続できません（URL・APIキーを確認）"
        }
    }
}
