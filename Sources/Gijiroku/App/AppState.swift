import AppKit
import Foundation

/// Wires recording, transcription and summarisation together.
@MainActor
final class AppState: ObservableObject {
    let settings: AppSettings
    let library: RecordingLibrary
    let recorder: Recorder

    /// Latest progress message per recording id.
    @Published private(set) var activity: [String: String] = [:]
    @Published var selectedID: String?

    private var transcribeQueue: [String] = []
    private var transcribing = false

    init() {
        settings = AppSettings()
        library = RecordingLibrary()
        recorder = Recorder(library: library, settings: settings)
        library.load()
        recorder.onFinished = { [weak self] item in
            self?.selectedID = item.id
            self?.enqueueTranscription(item.id)
        }
    }

    // MARK: Transcription (runs automatically after each recording, one at a time)

    func enqueueTranscription(_ id: String) {
        guard !transcribeQueue.contains(id) else { return }
        transcribeQueue.append(id)
        library.update(id) { $0.status = .transcribing; $0.errorMessage = nil }
        activity[id] = "文字起こし待ち"
        Task { await drainTranscriptions() }
    }

    private func drainTranscriptions() async {
        guard !transcribing else { return }
        transcribing = true
        defer { transcribing = false }
        while !transcribeQueue.isEmpty {
            let id = transcribeQueue.removeFirst()
            guard let item = library.item(id) else { continue }
            await transcribe(item)
        }
    }

    private func transcribe(_ item: RecordingItem) async {
        let id = item.id
        let transcriber = Transcriber(
            uvPathOverride: settings.uvPath,
            workerPathOverride: settings.workerPath,
            model: settings.whisperModel
        )
        do {
            try await transcriber.transcribe(
                inputs: item.trackURLs.filter { FileManager.default.fileExists(atPath: $0.path) },
                language: item.language,
                output: item.transcriptURL
            ) { message in
                Task { @MainActor in self.activity[id] = message }
            }
            if let transcript = loadTranscript(item) {
                try? transcript.timestampedText.write(to: item.transcriptTextURL, atomically: true, encoding: .utf8)
            }
            library.update(id) { $0.status = .transcribed }
            activity[id] = nil
        } catch {
            library.update(id) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
            activity[id] = nil
        }
    }

    func loadTranscript(_ item: RecordingItem) -> Transcript? {
        guard let data = try? Data(contentsOf: item.transcriptURL) else { return nil }
        return try? JSONDecoder().decode(Transcript.self, from: data)
    }

    // MARK: Summary (started from the main window)

    func summarize(_ id: String, providerID: UUID?, template: MinutesTemplate) {
        guard let item = library.item(id), let transcript = loadTranscript(item) else { return }
        guard let config = settings.providers.first(where: { $0.id == providerID }) ?? settings.selectedProvider else {
            library.update(id) { $0.errorMessage = "推論エンジンが登録されていません。設定で追加してください。" }
            return
        }
        guard let folder = settings.minutesFolder else {
            library.update(id) { $0.errorMessage = "議事録の保存先が未設定です。設定で選んでください。" }
            return
        }
        library.update(id) { $0.status = .summarizing; $0.errorMessage = nil }
        activity[id] = "\(config.name) に接続中"

        Task {
            let provider = Providers.make(config)
            do {
                guard await provider.isAvailable() else {
                    throw LLMError.notConfigured("\(config.name) に接続できません（URL・APIキー・ネットワークを確認してください）")
                }
                let summarizer = Summarizer(provider: provider) { message in
                    Task { @MainActor in self.activity[id] = message }
                }
                let draft = try await summarizer.summarize(transcript, template: template, recordedAt: item.createdAt)
                let engine = "\(config.name) (\(config.model))"
                let url = try MinutesWriter.write(draft, item: item, engine: engine, to: folder)
                library.update(id) {
                    $0.status = .done
                    $0.title = draft.title
                    $0.minutesPath = url.path
                    $0.engine = engine
                }
            } catch {
                library.update(id) { $0.status = .transcribed; $0.errorMessage = error.localizedDescription }
            }
            activity[id] = nil
        }
    }

    // MARK: Helpers

    func openMinutes(_ item: RecordingItem) {
        guard let path = item.minutesPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func revealInFinder(_ item: RecordingItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.folder])
    }
}
