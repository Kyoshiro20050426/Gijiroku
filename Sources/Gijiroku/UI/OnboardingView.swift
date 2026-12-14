import AVFoundation
import AppKit
import CoreGraphics
import SwiftUI
import UserNotifications

/// First-run guide: output folder, permissions, speech model, inference engine.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    var onFinish: () -> Void

    private enum Step: Int, CaseIterable {
        case welcome, output, permissions, speech, engine, done
    }

    @State private var step: Step = .welcome
    @State private var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var screenAllowed = CGPreflightScreenCaptureAccess()
    @State private var notificationsAllowed: Bool?
    @State private var notificationsDenied = false
    /// macOS shows the notification prompt only once, so after a click the settings button takes over.
    @State private var notificationsRequested = false
    @State private var uvFound = false
    @State private var preparing = false
    @State private var prepareMessage: String?
    @State private var prepared = false
    @State private var editing: ProviderConfig?

    private var transcriber: Transcriber {
        Transcriber(uvPathOverride: settings.uvPath, workerPathOverride: settings.workerPath, model: settings.whisperModel)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { s in
                    Rectangle()
                        .fill(s.rawValue <= step.rawValue ? Palette.idleAccent : Palette.line)
                        .frame(height: 3)
                }
            }
            .padding(.bottom, 24)

            Group {
                switch step {
                case .welcome: welcome
                case .output: output
                case .permissions: permissions
                case .speech: speech
                case .engine: engine
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                if step != .welcome && step != .done {
                    Button("戻る") { move(-1) }.buttonStyle(SquareButtonStyle())
                }
                Spacer()
                if step == .done {
                    Button("はじめる") {
                        settings.onboardingDone = true
                        onFinish()
                    }
                    .buttonStyle(SquareButtonStyle(filled: true))
                } else {
                    if isOptional { Button("あとで") { move(1) }.buttonStyle(SquareButtonStyle()) }
                    Button("次へ") { move(1) }
                        .buttonStyle(SquareButtonStyle(filled: true))
                        .disabled(!canContinue)
                }
            }
        }
        .padding(28)
        .frame(width: 600, height: 480)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .environment(\.accent, Palette.idleAccent)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .sheet(item: $editing) { config in
            ProviderEditor(config: config, isNew: true) { saved in
                settings.providers.append(saved)
                editing = nil
            } onCancel: {
                editing = nil
            }
            .environment(\.accent, Palette.idleAccent)
        }
    }

    private var isOptional: Bool { step == .permissions || step == .speech || step == .engine }
    private var canContinue: Bool { step != .output || settings.outputDirectory != nil }

    private func move(_ delta: Int) {
        if let next = Step(rawValue: step.rawValue + delta) { step = next }
    }

    private func refresh() {
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        screenAllowed = CGPreflightScreenCaptureAccess()
        uvFound = transcriber.isUVInstalled
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let allowed = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            let denied = s.authorizationStatus == .denied
            Task { @MainActor in
                notificationsAllowed = allowed
                notificationsDenied = denied
            }
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("Gijiroku へようこそ")
            paragraph("会議や授業を録音して、このMacで文字起こしし、選んだAIで議事録にまとめます。")
            bullet("record.circle", "画面左上の操作パネルで録音を開始・停止します（⌥⌘R でも操作できます）。")
            bullet("text.alignleft", "録音が終わると、このMacの Whisper で自動的に文字起こしします。音声は外に送りません。")
            bullet("sparkles", "推論開始ページで、登録したAIに要約させて Markdown の議事録を書き出します。")
            paragraph("最初に、いくつかの設定をします。")
        }
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("議事録の保存先")
            paragraph("議事録（Markdown）を書き出すフォルダを選んでください。Obsidian の vault を選ぶと、そのままノートとして読めます。")
            HStack(spacing: 8) {
                Text(settings.outputDirectory ?? L("未設定"))
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("選ぶ…", action: chooseOutput).buttonStyle(SquareButtonStyle(compact: true))
            }
            .padding(10)
            .overlay(Rectangle().stroke(Palette.line, lineWidth: 1))
            HStack(spacing: 8) {
                Text("サブフォルダ").font(.system(size: 12))
                TextField("議事録", text: $settings.outputSubfolder).squareField().frame(width: 200)
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("アクセスの許可")
            paragraph("使う機能の分だけ許可してください。あとからシステム設定でも変更できます。")
            permissionRow(
                "マイク",
                detail: "自分の声や会議室の音を録音します。",
                granted: micStatus == .authorized,
                denied: micStatus == .denied || micStatus == .restricted
            ) {
                Task {
                    _ = await MicCapture.requestAccess()
                    refresh()
                }
            } openSettings: {
                openPrivacy("Privacy_Microphone")
            }
            permissionRow(
                "画面収録とシステム音声の録音",
                detail: "オンライン会議の相手の声など、Macで再生している音を録音します。許可したあと、アプリの再起動が必要なことがあります。",
                granted: screenAllowed,
                denied: false
            ) {
                CGRequestScreenCaptureAccess()
                refresh()
            } openSettings: {
                openPrivacy("Privacy_ScreenCapture")
            }
            permissionRow(
                "通知",
                detail: "停止タイマー、文字起こし・議事録の完了、バッテリー残量などを知らせます。",
                granted: notificationsAllowed == true,
                denied: notificationsDenied || notificationsRequested
            ) {
                notificationsRequested = true
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                    Task { @MainActor in refresh() }
                }
            } openSettings: {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                    NSWorkspace.shared.open(url)
                }
            }
            if notificationsAllowed != true, notificationsDenied || notificationsRequested {
                paragraph("確認が出ないときは、システム設定 > 通知 で Gijiroku をオンにしてください。")
            }
        }
    }

    private var speech: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("文字起こしの準備")
            paragraph("文字起こしは Python の mlx-whisper で行います。Python の環境は uv が自動で用意します。")
            if !uvFound {
                paragraph("uv が見つかりません。ターミナルで次のどちらかを実行してから「もう一度確認」を押してください。")
                command("brew install uv")
                command("curl -LsSf https://astral.sh/uv/install.sh | sh")
                Button("もう一度確認", action: refresh).buttonStyle(SquareButtonStyle(compact: true))
            } else {
                paragraph("環境の作成とモデル（約1.6GB）のダウンロードを今のうちに済ませておくと、最初の文字起こしがすぐ始まります。")
                HStack(spacing: 10) {
                    Button(prepared ? "準備できました" : "準備する", action: prepare)
                        .buttonStyle(SquareButtonStyle(filled: !prepared))
                        .disabled(preparing || prepared)
                    if preparing { ProgressView().controlSize(.small) }
                }
                if let prepareMessage {
                    Text(prepareMessage).font(.system(size: 12)).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var engine: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("推論エンジン")
            paragraph("議事録を書くAIを登録します。複数登録すると、つながらないときに次のエンジンを使います。Ollama・LM Studio のローカルモデルは電源につながっているときだけ使います。")
            ForEach(settings.providers) { p in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                    Text(verbatim: "\(p.name)  ·  \(p.model)").font(.system(size: 12))
                }
            }
            Button("＋ 追加") {
                popUpMenu(ProviderConfig.Kind.allCases.map { kind in
                    (kind.label, false, { editing = ProviderConfig.preset(kind) })
                })
            }
            .buttonStyle(SquareButtonStyle())
            paragraph("あとから設定画面で追加・並べ替えができます。")
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 14) {
            title("準備ができました")
            bullet("rectangle.topthird.inset.filled", "操作パネルは画面左上に常に表示されます。黄色のボタンで Dock にしまえます。")
            bullet("keyboard", "⌥⌘R で、どのアプリを使っていても録音を開始・停止できます。")
            bullet("dock.rectangle", "Dock のアイコンをクリックすると推論開始ページが開きます。")
            bullet("gearshape", "バックアップ、録音中のスリープ、ログイン時の起動は設定で変更できます。")
        }
    }

    // MARK: Pieces

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 20, weight: .semibold))
    }

    private func paragraph(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func bullet(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(Palette.idleAccent)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func command(_ text: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            Spacer()
            Button("コピー") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .buttonStyle(SquareButtonStyle(compact: true))
        }
        .padding(8)
        .background(Rectangle().fill(Palette.surface))
    }

    private func permissionRow(
        _ name: LocalizedStringKey,
        detail: LocalizedStringKey,
        granted: Bool,
        denied: Bool,
        request: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: granted ? "checkmark.square.fill" : "square")
                .foregroundStyle(granted ? Palette.idleAccent : Palette.secondaryText)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !granted {
                if denied {
                    Button("システム設定を開く", action: openSettings).buttonStyle(SquareButtonStyle(compact: true))
                } else {
                    Button("許可する", action: request).buttonStyle(SquareButtonStyle(compact: true))
                }
            }
        }
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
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

    private func prepare() {
        preparing = true
        prepareMessage = nil
        let transcriber = transcriber
        Task {
            do {
                try await transcriber.prepare { message in
                    Task { @MainActor in prepareMessage = message }
                }
                prepared = true
                prepareMessage = L("文字起こしの準備ができました。")
            } catch {
                prepareMessage = error.localizedDescription
            }
            preparing = false
        }
    }
}
