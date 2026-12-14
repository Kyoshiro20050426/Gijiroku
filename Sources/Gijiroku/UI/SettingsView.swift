import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var templates: TemplateStore
    @State private var editing: ProviderConfig?
    @State private var loginItem = LoginItem.isEnabled
    @State private var loginItemNote: String?
    @State private var helperInstalled = false
    @State private var ownsRule = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                providersSection
                outputSection
                transcriptionSection
                backupSection
                powerSection
                generalSection
            }
            .padding(20)
        }
        .frame(width: 620, height: 560)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .environment(\.accent, Palette.idleAccent)
        .task { refreshHelper() }
        .sheet(item: $editing) { config in
            ProviderEditor(config: config, isNew: !settings.providers.contains { $0.id == config.id }) { saved in
                if let i = settings.providers.firstIndex(where: { $0.id == saved.id }) {
                    settings.providers[i] = saved
                } else {
                    settings.providers.append(saved)
                }
                editing = nil
            } onCancel: {
                editing = nil
            }
            .environment(\.accent, Palette.idleAccent)
        }
    }

    private var providersSection: some View {
        box(L("推論エンジン")) {
            if settings.providers.isEmpty {
                Text("まだ登録されていません。OpenAI、Gemini、Anthropic、OpenAI互換のサーバー、Ollama、LM Studio から追加できます。")
                    .font(.system(size: 12)).foregroundStyle(Palette.secondaryText)
            } else {
                Text("「自動」では上から順に試し、つながらない・失敗したときは次へ進みます。ローカルのエンジンは電源につながっているときだけ使います。")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(settings.providers.enumerated()), id: \.element.id) { index, p in
                HStack(spacing: 8) {
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name + (p.isLocal ? L("（ローカル）") : "")).font(.system(size: 13, weight: .medium))
                        Text("\(p.kind.label)  ·  \(p.model)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(SquareButtonStyle(compact: true))
                        .disabled(index == 0)
                        .help("優先順位を上げる")
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(SquareButtonStyle(compact: true))
                        .disabled(index == settings.providers.count - 1)
                        .help("優先順位を下げる")
                    Button("編集") { editing = p }.buttonStyle(SquareButtonStyle(compact: true))
                    Button("削除") {
                        Keychain.setAPIKey(nil, for: p.id)
                        settings.providers.removeAll { $0.id == p.id }
                        if settings.defaultEngine == .provider(p.id) { settings.defaultEngine = .auto }
                    }
                    .buttonStyle(SquareButtonStyle(compact: true))
                }
                .padding(.vertical, 4)
            }
            HStack(spacing: 8) {
                Button("＋ 追加") {
                    popUpMenu(ProviderConfig.Kind.allCases.map { kind in
                        (kind.label, false, { editing = ProviderConfig.preset(kind) })
                    })
                }
                .buttonStyle(SquareButtonStyle())
                Spacer()
                Text("推論開始ページの既定").font(.system(size: 12))
                SquarePicker(options: settings.engineOptions, selection: $settings.defaultEngine, width: 200)
            }
        }
    }

    private func move(_ index: Int, by delta: Int) {
        let target = index + delta
        guard settings.providers.indices.contains(target) else { return }
        settings.providers.swapAt(index, target)
    }

    private var outputSection: some View {
        box(L("議事録の保存先")) {
            HStack(spacing: 8) {
                Text(settings.outputDirectory ?? L("未設定"))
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
            HStack(spacing: 8) {
                Text("構成テンプレート: \(templates.names.joined(separator: L("、")))")
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer()
                Button("テンプレートのフォルダを開く") { templates.openFolder() }
                    .buttonStyle(SquareButtonStyle(compact: true))
            }
            Text("フォルダ内の .md ファイルが構成の選択肢になります。編集・追加してから推論開始ページを開き直してください。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
        }
    }

    private var transcriptionSection: some View {
        box(L("文字起こし")) {
            HStack(spacing: 8) {
                Text("既定の言語").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                SquarePicker(
                    options: AppSettings.languages.map { ($0.code, $0.label) },
                    selection: $settings.defaultLanguage,
                    width: 140
                )
            }
            Toggle("マイクとシステム音声を両方録ったとき、スピーカーから回り込んだ音を除去する", isOn: $settings.echoCancellation)
                .toggleStyle(SquareToggleStyle())
            labeledField(L("Whisperモデル"), text: $settings.whisperModel, placeholder: "mlx-community/whisper-large-v3-turbo")
            labeledField(L("uv の場所"), text: $settings.uvPath, placeholder: L("空欄で自動検出"))
            labeledField(L("ワーカーの場所"), text: $settings.workerPath, placeholder: L("空欄で自動検出（開発用）"))
        }
    }

    private var backupSection: some View {
        box(L("バックアップ")) {
            Toggle("文字起こしが終わった録音をバックアップする", isOn: $settings.backupEnabled)
                .toggleStyle(SquareToggleStyle())
            HStack(spacing: 8) {
                Text(settings.backupDirectory ?? L("未設定"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(settings.backupEnabled && settings.backupDirectory == nil ? Palette.recordingAccent : Palette.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("選ぶ…", action: chooseBackup).buttonStyle(SquareButtonStyle(compact: true))
            }
            Text("Google ドライブ・iCloud Drive・Dropbox などの同期フォルダを選ぶと、その中の Gijiroku フォルダに音声（FLAC）と書き起こしを保存します。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("このMacから削除").font(.system(size: 12))
                SquarePicker(
                    options: [(1, L("1日後")), (3, L("3日後")), (7, L("7日後")), (30, L("30日後")), (0, L("削除しない"))],
                    selection: $settings.deleteLocalAfterDays,
                    width: 120
                )
            }
            Text("アップロードの完了を確かめてから、バックアップ開始から指定の日数が過ぎた音声と書き起こしをこのMacから削除します。議事録は削除しません。削除後はバックアップから読み込みます。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var powerSection: some View {
        box(L("録音中の電源")) {
            Text("録音中は自動でスリープしないようにします。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
            Toggle("蓋を閉じてもスリープしない（管理者パスワードが1回必要）", isOn: Binding(
                get: { settings.preventLidSleep },
                set: { setPreventLidSleep($0) }
            ))
            .toggleStyle(SquareToggleStyle())
            Text("pmset disablesleep を使います。このためだけにパスワードなしで実行できるよう /etc/sudoers.d/gijiroku に1行追加します。録音が終わるとすぐ元に戻します。内蔵マイクは蓋を閉じると使えません。")
                .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if ownsRule {
                Button("sudoers の設定を削除") {
                    if case .success = SleepGuard.uninstallHelper() {
                        settings.preventLidSleep = false
                    }
                    refreshHelper()
                }
                .buttonStyle(SquareButtonStyle(compact: true))
            } else if helperInstalled {
                Text("ほかの設定で pmset disablesleep が許可されているため、パスワードは不要です。")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
            }
            HStack(spacing: 8) {
                Text("バッテリー駆動時に警告する残量").font(.system(size: 12)).frame(width: 260, alignment: .leading)
                SquarePicker(
                    options: [10, 15, 20, 25, 30, 40].map { ($0, "\($0)%") },
                    selection: $settings.batteryWarnPercent,
                    width: 84
                )
            }
            HStack(spacing: 8) {
                Text("バッテリー駆動時に録音を停止して保存する残量").font(.system(size: 12)).frame(width: 260, alignment: .leading)
                SquarePicker(
                    options: [5, 8, 10, 15, 20].map { ($0, "\($0)%") },
                    selection: $settings.batteryStopPercent,
                    width: 84
                )
            }
        }
    }

    private var generalSection: some View {
        box(L("一般")) {
            Toggle("⌥⌘R でどこからでも録音を開始・停止する", isOn: $settings.globalShortcut)
                .toggleStyle(SquareToggleStyle())
            Toggle("ログイン時に起動する", isOn: Binding(
                get: { loginItem },
                set: { on in
                    do {
                        try LoginItem.set(on)
                        loginItemNote = LoginItem.needsApproval ? L("システム設定 > 一般 > ログイン項目 で許可してください。") : nil
                    } catch {
                        loginItemNote = error.localizedDescription
                    }
                    loginItem = LoginItem.isEnabled
                }
            ))
            .toggleStyle(SquareToggleStyle())
            if let loginItemNote {
                HStack(spacing: 8) {
                    Text(loginItemNote).font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    Button("ログイン項目を開く") { LoginItem.openSystemSettings() }
                        .buttonStyle(SquareButtonStyle(compact: true))
                }
            }
        }
    }

    private func setPreventLidSleep(_ on: Bool) {
        guard on else {
            settings.preventLidSleep = false
            return
        }
        if !SleepGuard.isHelperInstalled() {
            let alert = NSAlert()
            alert.messageText = L("管理者パスワードを求めます")
            alert.informativeText = L("録音中だけ pmset disablesleep を切り替えられるよう、/etc/sudoers.d/gijiroku に次の1行を追加します。\n\n\(NSUserName()) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1\n\n設定画面からいつでも削除できます。")
            alert.addButton(withTitle: L("続ける"))
            alert.addButton(withTitle: L("キャンセル"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if case .failure(let error) = SleepGuard.installHelper() {
                let failed = NSAlert()
                failed.messageText = L("設定できませんでした")
                failed.informativeText = error.localizedDescription
                failed.runModal()
            }
            refreshHelper()
        }
        settings.preventLidSleep = SleepGuard.isHelperInstalled()
    }

    private func refreshHelper() {
        helperInstalled = SleepGuard.isHelperInstalled()
        ownsRule = SleepGuard.ownsRule
    }

    private func chooseBackup() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("選択")
        panel.message = L("バックアップ先のフォルダ（Google ドライブなどの同期フォルダ）を選んでください")
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        if FileManager.default.fileExists(atPath: cloud.path) { panel.directoryURL = cloud }
        if panel.runModal() == .OK, let url = panel.url {
            settings.backupDirectory = url.path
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
        panel.prompt = L("選択")
        panel.message = L("議事録を保存するフォルダ（Obsidian の vault など）を選んでください")
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDirectory = url.path
        }
    }
}

struct ProviderEditor: View {
    @State var config: ProviderConfig
    let isNew: Bool
    var onSave: (ProviderConfig) -> Void
    var onCancel: () -> Void

    @State private var apiKey = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text((isNew ? L("推論エンジンを追加: ") : L("推論エンジンを編集: ")) + config.kind.label)
                .font(.system(size: 14, weight: .semibold))
            field(L("名前"), text: $config.name, placeholder: L("例: 研究室サーバー"))
            field(L("ベースURL"), text: $config.baseURL, placeholder: "https://example.com/v1")
                .disabled(config.kind.fixedURL)
                .opacity(config.kind.fixedURL ? 0.6 : 1)
            field(L("モデル名"), text: $config.model, placeholder: config.kind.modelPlaceholder)
            HStack(spacing: 8) {
                Text("APIキー").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                SecureField(config.kind.needsAPIKey ? "必須" : "不要なら空欄", text: $apiKey).squareField()
            }
            HStack(spacing: 8) {
                Text(config.kind == .ollama ? "コンテキスト長" : "最大入力トークン").font(.system(size: 12)).frame(width: 110, alignment: .leading)
                TextField("32000", value: $config.maxInputTokens, format: .number).squareField().frame(width: 120)
                Text(config.kind == .ollama ? "この長さでモデルを読み込み、入りきらない書き起こしは分割します" : "これを超える書き起こしは分割して要約します")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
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
                .disabled(config.baseURL.isEmpty || config.model.isEmpty || (config.kind.needsAPIKey && apiKey.isEmpty))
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
        let provider = Providers.make(config, apiKey: apiKey)
        Task {
            let ok = await provider.isAvailable()
            testing = false
            testResult = ok ? L("接続できました") : L("接続できません（URL・APIキーを確認）")
        }
    }
}
