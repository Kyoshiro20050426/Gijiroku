import SwiftUI

/// The inference page: every recording, its state, and the controls to summarise it.
struct MainView: View {
    @ObservedObject var app: AppState
    @ObservedObject var library: RecordingLibrary
    @ObservedObject var recorder: Recorder
    @ObservedObject var settings: AppSettings
    @ObservedObject var templates: TemplateStore
    @ObservedObject var power: PowerMonitor
    var openSettings: () -> Void
    var openPanel: () -> Void
    @State private var dropTargeted = false

    private var accent: Color { Palette.accent(recording: recorder.isRecording) }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 280)
            Rectangle().fill(Palette.line).frame(width: 1)
            Group {
                if let id = app.selectedID, let item = library.item(id) {
                    RecordingDetail(
                        app: app, settings: settings, templates: templates, power: power,
                        item: item, activity: app.activity[id]
                    )
                        .id(id)
                } else {
                    VStack(spacing: 8) {
                        Text("録音を選んでください").foregroundStyle(Palette.secondaryText)
                        Text("左上の操作パネルで録音すると、ここに並びます。")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .environment(\.accent, accent)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("録音一覧").font(.system(size: 13, weight: .semibold))
                Spacer()
                Menu {
                    Button("新たな録音を作成", systemImage: "mic", action: openPanel)
                    Button("既存ファイルから作成", systemImage: "doc", action: chooseFiles)
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(SquareButtonStyle(compact: true))
                .fixedSize()
                .help("録音を追加")
                Button(action: openSettings) { Image(systemName: "gearshape") }
                    .buttonStyle(SquareButtonStyle(compact: true))
                    .help("設定")
            }
            .padding(12)
            Rectangle().fill(Palette.line).frame(height: 1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(library.items) { item in
                        RecordingRow(item: item, selected: item.id == app.selectedID, activity: app.activity[item.id])
                            .contentShape(Rectangle())
                            .onTapGesture { app.selectedID = item.id }
                    }
                }
            }
        }
        .background(Palette.background)
        .overlay {
            if dropTargeted {
                Rectangle().stroke(accent, lineWidth: 2)
                    .overlay(Text("ドロップして追加").font(.system(size: 13, weight: .semibold)))
                    .background(Palette.background.opacity(0.7))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            app.importFiles(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = AudioImporter.contentTypes
        panel.message = L("文字起こしする音声・動画ファイルを選んでください")
        if panel.runModal() == .OK { app.importFiles(panel.urls) }
    }
}

private struct RecordingRow: View {
    let item: RecordingItem
    let selected: Bool
    let activity: String?
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(selected ? accent : Color.clear).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(Fmt.listFormatter.string(from: item.createdAt)).lineLimit(1)
                    Text(Fmt.clock(item.duration)).font(.system(size: 11, design: .monospaced))
                    Spacer()
                    StatusBadge(status: item.status, busy: activity != nil)
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryText)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .background(selected ? Palette.surface : Color.clear)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

struct StatusBadge: View {
    let status: RecordingItem.Status
    var busy = false
    @Environment(\.accent) private var accent

    var body: some View {
        Text(status.label)
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Rectangle().stroke(color, lineWidth: 1))
    }

    private var color: Color {
        switch status {
        case .failed: Palette.recordingAccent
        case .done: accent
        default: busy ? accent : Palette.line
        }
    }
}

private struct RecordingDetail: View {
    @ObservedObject var app: AppState
    @ObservedObject var settings: AppSettings
    @ObservedObject var templates: TemplateStore
    @ObservedObject var power: PowerMonitor
    let item: RecordingItem
    let activity: String?

    @State private var engine: EngineChoice = .auto
    @State private var template = TemplateStore.autoName
    @State private var language = "ja"
    @State private var confirmDelete = false

    private var busy: Bool { item.status == .transcribing || item.status == .summarizing || item.status == .recording }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let activity {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(activity).font(.system(size: 12))
                    }
                }
                if let error = item.errorMessage {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.recordingAccent)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                section(L("文字起こし")) { transcriptControls }
                section(L("推論")) { inferenceControls }
                if item.minutesPath != nil {
                    section(L("議事録")) { minutesControls }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            engine = item.pendingSummary?.engine ?? settings.defaultEngine
            template = item.pendingSummary?.template ?? TemplateStore.autoName
            language = item.language
            templates.reload()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.displayTitle).font(.system(size: 18, weight: .semibold))
                Spacer()
                StatusBadge(status: item.status, busy: activity != nil)
            }
            Text(verbatim: "\(Fmt.listFormatter.string(from: item.createdAt))　\(Fmt.clock(item.duration))　\(item.sources.map(\.label).joined(separator: " + "))")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondaryText)
            if let backup = backupStatus {
                HStack(spacing: 6) {
                    Image(systemName: item.isLocalDataRemoved ? "icloud" : "externaldrive")
                    Text(backup)
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private var backupStatus: String? {
        if item.isLocalDataRemoved {
            return L("このMacの音声と書き起こしは削除済みです。バックアップから読み込みます。")
        }
        guard let started = item.backupStartedAt else {
            return settings.backupRoot != nil && item.hasTranscript ? L("バックアップ待ち") : nil
        }
        guard item.uploadConfirmedAt != nil else { return L("バックアップ済み・アップロード待ち") }
        let days = settings.deleteLocalAfterDays
        guard days > 0 else { return L("バックアップ済み") }
        let due = started.addingTimeInterval(TimeInterval(days) * 86_400)
        return L("バックアップ済み・\(Fmt.listFormatter.string(from: due)) 以降にこのMacから削除します")
    }

    private var transcriptControls: some View {
        HStack(spacing: 8) {
            Text("言語").font(.system(size: 12)).fixedSize()
            SquarePicker(options: AppSettings.languages.map { ($0.code, $0.label) }, selection: $language, width: 120)
                .disabled(busy)
            Button(item.hasTranscript ? "文字起こしをやり直す" : "文字起こしを実行") {
                app.library.update(item.id) { $0.language = language }
                app.enqueueTranscription(item.id)
            }
            .buttonStyle(SquareButtonStyle())
            .disabled(busy)
            if item.hasTranscript {
                Button("書き起こしを開く") { NSWorkspace.shared.open(item.transcriptTextURL) }
                    .buttonStyle(SquareButtonStyle())
            }
            Spacer()
            if !item.sources.contains(.file) {
                Button("続きから録音") { app.resumeRecording(item.id) }
                    .buttonStyle(SquareButtonStyle(compact: true))
                    .disabled(!app.canResume(item))
                    .help("この録音の後ろに続けて録音し、文字起こしをやり直します")
            }
            Button("Finderで表示") { app.revealInFinder(item) }
                .buttonStyle(SquareButtonStyle(compact: true))
            Button("削除") { confirmDelete = true }
                .buttonStyle(SquareButtonStyle(compact: true))
                .disabled(busy)
                .confirmationDialog("この録音をゴミ箱に移しますか？", isPresented: $confirmDelete) {
                    Button("ゴミ箱に移す", role: .destructive) {
                        app.selectedID = nil
                        app.library.delete(item.id)
                    }
                } message: {
                    Text("このMacの音声と書き起こしがゴミ箱に移ります。作成済みの議事録とバックアップはそのまま残ります。")
                }
        }
    }

    private var inferenceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.providers.isEmpty {
                Text("推論エンジンが未登録です。設定から追加してください。")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondaryText)
            }
            HStack(spacing: 8) {
                Text("エンジン").font(.system(size: 12))
                SquarePicker(options: settings.engineOptions, selection: $engine, width: 240)
                Text("構成").font(.system(size: 12)).padding(.leading, 8)
                SquarePicker(options: templates.names.map { ($0, $0) }, selection: $template, width: 150)
            }
            if !engineHint.isEmpty {
                Text(engineHint)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if item.status == .waitingPower {
                HStack(spacing: 8) {
                    Image(systemName: "powerplug")
                    Text("電源待ち: 電源につなぐと自動で要約を始めます。").font(.system(size: 12))
                }
                HStack(spacing: 8) {
                    Button("今すぐ実行（バッテリーで）") { app.forceRun(item.id) }
                        .buttonStyle(SquareButtonStyle(filled: true))
                    Button("待機を取り消す") { app.cancelWaiting(item.id) }
                        .buttonStyle(SquareButtonStyle())
                }
            } else {
                Button {
                    app.summarize(item.id, engine: engine, template: template)
                } label: {
                    Label(item.status == .done ? "もう一度推論する" : "推論開始", systemImage: "sparkles")
                }
                .buttonStyle(SquareButtonStyle(filled: true))
                .disabled(busy || !item.hasTranscript || settings.providers.isEmpty)
            }
        }
    }

    private var engineHint: String {
        let chain = settings.chain(for: engine)
        guard !chain.isEmpty else { return "" }
        let names = chain.map { $0.isLocal ? L("\($0.name)（ローカル）") : $0.name }.joined(separator: " → ")
        var hint = engine == .auto ? L("順に試します: \(names)") : names
        if !power.isOnAC, chain.contains(where: \.isLocal) {
            hint += "\n" + L("バッテリー駆動中のため、ローカルのエンジンは電源につなぐまで待ちます。")
        }
        return hint
    }

    private var minutesControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let engine = item.engine {
                Text("エンジン: \(engine)").font(.system(size: 12)).foregroundStyle(Palette.secondaryText)
            }
            if let path = item.minutesPath {
                Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.secondaryText)
                    .textSelection(.enabled)
            }
            Button("議事録を開く") { app.openMinutes(item) }
                .buttonStyle(SquareButtonStyle())
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Rectangle().fill(Palette.surface))
        .overlay(Rectangle().stroke(Palette.line, lineWidth: 1))
    }
}
