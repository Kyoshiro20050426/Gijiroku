import AppKit
import Combine
import Foundation

/// Wires recording, transcription and summarisation together.
@MainActor
final class AppState: ObservableObject {
    let settings: AppSettings
    let library: RecordingLibrary
    let recorder: Recorder
    let templates: TemplateStore
    let power: PowerMonitor
    let notifier: Notifier
    let backup: BackupManager
    let sleepGuard = SleepGuard()

    /// Latest progress message per recording id.
    @Published private(set) var activity: [String: String] = [:]
    @Published var selectedID: String?

    private var transcribeQueue: [String] = []
    private var transcribing = false
    /// The transcription running now, so a resumed recording can cancel it.
    private var currentTranscription: (id: String, task: Task<Void, Never>)?
    private var hotKey: HotKey?
    private var watchers: Set<AnyCancellable> = []
    private var recordingMonitor: Timer?
    private var batteryWarned = false
    private var lidWasClosed = false

    init() {
        settings = AppSettings()
        library = RecordingLibrary()
        recorder = Recorder(library: library, settings: settings)
        templates = TemplateStore()
        power = PowerMonitor()
        notifier = Notifier()
        backup = BackupManager(settings: settings, library: library)
        library.load()

        recorder.onStarted = { [weak self] in self?.recordingStarted() }
        recorder.onFinished = { [weak self] item in
            self?.recordingEnded()
            self?.selectedID = item.id
            self?.enqueueTranscription(item.id)
        }
        recorder.onMicrophoneChange = { [weak self] continues in
            self?.notifier.microphoneChanged(continues: continues)
        }
        backup.onError = { [weak self] message in
            self?.notifier.failed(L("バックアップできませんでした"), message)
        }
        power.onChange = { [weak self] in self?.checkBattery() }
        recorder.onTimerWarning = { [weak self] deadline in
            self?.notifier.timerWarning(stopAt: deadline)
        }
        notifier.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .extend10: recorder.extendTimer(minutes: 10)
            case .stopNow: Task { await self.recorder.stop() }
            }
        }
        power.onACConnected = { [weak self] in self?.resumeWaitingForPower() }
    }

    /// Called once the app has finished launching.
    func start() {
        sleepGuard.restoreLidSleep()
        notifier.setUp(askPermission: settings.onboardingDone)
        joinInterruptedResumes()
        backup.start()
        if power.isOnAC { resumeWaitingForPower() }

        settings.$backupEnabled.combineLatest(settings.$backupDirectory)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.backup.sweep() }
            .store(in: &watchers)
        settings.$globalShortcut
            .receive(on: RunLoop.main)
            .sink { [weak self] on in self?.setHotKey(on) }
            .store(in: &watchers)
    }

    /// Called when the app quits.
    func shutDown() {
        sleepGuard.end()
    }

    private func setHotKey(_ on: Bool) {
        hotKey?.unregister()
        hotKey = on ? HotKey { [weak self] in self?.recorder.toggle() } : nil
    }

    // MARK: While recording: sleep, lid and battery

    private func recordingStarted() {
        sleepGuard.begin(preventLidSleep: settings.preventLidSleep)
        batteryWarned = false
        lidWasClosed = SleepGuard.isLidClosed()
        recordingMonitor = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.checkLid()
                self?.power.refresh()
            }
        }
        checkBattery()
    }

    private func recordingEnded() {
        recordingMonitor?.invalidate()
        recordingMonitor = nil
        sleepGuard.end()
    }

    private func checkLid() {
        let closed = SleepGuard.isLidClosed()
        defer { lidWasClosed = closed }
        guard recorder.isRecording, closed, !lidWasClosed, recorder.useMicrophone else { return }
        notifier.lidClosed()
    }

    /// On battery: warn once at the warning level, stop and save at the stop level.
    private func checkBattery() {
        guard recorder.state == .recording, !power.isOnAC, let percent = power.batteryPercent else { return }
        if percent <= settings.batteryStopPercent {
            notifier.batteryStopped(percent: percent)
            Task { await recorder.stop() }
        } else if percent <= settings.batteryWarnPercent, !batteryWarned {
            batteryWarned = true
            notifier.batteryLow(percent: percent, stopAt: settings.batteryStopPercent)
        }
    }

    // MARK: Import

    func importFiles(_ urls: [URL]) {
        for url in urls where AudioImporter.isSupported(url) {
            Task { await importFile(url) }
        }
    }

    private func importFile(_ url: URL) async {
        let now = Date()
        var id = Fmt.idFormatter.string(from: now)
        while library.item(id) != nil { id += "_" }
        var item = RecordingItem(id: id, createdAt: now, sources: [.file], language: settings.defaultLanguage)
        item.title = url.deletingPathExtension().lastPathComponent
        item.importedFrom = url.lastPathComponent
        item.status = .recorded
        do {
            try AppPaths.ensure(item.folder)
            activity[id] = L("ファイルを読み込んでいます")
            library.upsert(item)
            selectedID = id
            item.duration = try await AudioImporter.convert(url, to: item.folder.appendingPathComponent(AudioSource.file.fileName))
            library.upsert(item)
            activity[id] = nil
            enqueueTranscription(id)
        } catch {
            activity[id] = nil
            library.update(id) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
            notifier.failed(L("ファイルを読み込めませんでした"), "\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: Transcription (runs automatically after each recording, one at a time)

    func enqueueTranscription(_ id: String) {
        guard !transcribeQueue.contains(id) else { return }
        transcribeQueue.append(id)
        library.update(id) { $0.status = .transcribing; $0.errorMessage = nil }
        activity[id] = L("文字起こし待ち")
        Task { await drainTranscriptions() }
    }

    private func drainTranscriptions() async {
        guard !transcribing else { return }
        transcribing = true
        defer { transcribing = false }
        while !transcribeQueue.isEmpty {
            let id = transcribeQueue.removeFirst()
            guard let item = library.item(id) else { continue }
            let task = Task { await transcribe(item) }
            currentTranscription = (id, task)
            await task.value
            currentTranscription = nil
        }
    }

    // MARK: Resume (record more onto the end of a stopped recording)

    func canResume(_ item: RecordingItem) -> Bool {
        recorder.state == .idle && Recorder.canResume(Self.asStopped(item))
    }

    /// Right after a stop a recording is already "transcribing"; for resuming it counts as stopped.
    private static func asStopped(_ item: RecordingItem) -> RecordingItem {
        var item = item
        if item.status == .transcribing { item.status = item.hasTranscript ? .transcribed : .recorded }
        return item
    }

    /// Continue `id`. Its transcription, queued or running, is dropped and runs again after the stop.
    func resumeRecording(_ id: String) {
        guard let found = library.item(id), canResume(found) else { return }
        let item = Self.asStopped(found)
        transcribeQueue.removeAll { $0 == id }
        if currentTranscription?.id == id { currentTranscription?.task.cancel() }
        activity[id] = nil
        selectedID = id
        Task { await recorder.resume(item) }
    }

    /// A resumed recording cut short by a quit or crash leaves resume-*.caf files: join them on launch.
    private func joinInterruptedResumes() {
        for item in library.items where !item.isLocalDataRemoved && !item.sources.contains(.file) {
            let parts = item.sources.map { TrackJoiner.partURL($0, in: item.folder) }
            guard let added = parts.compactMap({ TrackJoiner.duration(of: $0) }).max() else { continue }
            let base = item.duration
            Task {
                if let failure = await Recorder.joinParts(item, baseDuration: base) {
                    notifier.failed(L("続きの音声をつなげられませんでした"), "\(item.displayTitle): \(failure)")
                    return
                }
                library.update(item.id) { $0.duration = base + added }
                enqueueTranscription(item.id)
            }
        }
    }

    private func transcribe(_ item: RecordingItem) async {
        let id = item.id
        let transcriber = Transcriber(
            uvPathOverride: settings.uvPath,
            workerPathOverride: settings.workerPath,
            model: settings.whisperModel
        )
        let inputs = item.trackURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        let echoCancel = settings.echoCancellation && item.sources == [.microphone, .system] && inputs.count == 2
        do {
            try await transcriber.transcribe(
                inputs: inputs,
                language: item.language,
                output: item.transcriptURL,
                echoCancel: echoCancel
            ) { message in
                Task { @MainActor in
                    // A late message after a resume must not show progress on a recording.
                    if self.library.item(id)?.status == .transcribing { self.activity[id] = message }
                }
            }
            if Task.isCancelled { return }
            if let transcript = loadTranscript(item) {
                try? transcript.timestampedText.write(to: item.transcriptTextURL, atomically: true, encoding: .utf8)
            }
            library.update(id) { $0.status = .transcribed }
            activity[id] = nil
            if let done = library.item(id) { notifier.transcribed(done) }
            backup.backup(id)
        } catch {
            // Cancelled because the recording was resumed: it is recording again, nothing failed.
            if Task.isCancelled { return }
            library.update(id) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
            activity[id] = nil
            notifier.failed(L("文字起こしに失敗しました"), "\(item.displayTitle): \(error.localizedDescription)")
        }
    }

    func loadTranscript(_ item: RecordingItem) -> Transcript? {
        guard let data = try? Data(contentsOf: item.transcriptURL) else { return nil }
        return try? JSONDecoder().decode(Transcript.self, from: data)
    }

    // MARK: Summary

    /// Summarise with the engines of `engine`, in order, falling back to the next on failure.
    /// On battery, local engines are skipped; if nothing else worked and a local engine was
    /// in the list, the job waits for AC power instead (unless `force`).
    func summarize(_ id: String, engine: EngineChoice, template: String, force: Bool = false) {
        guard let item = library.item(id), let transcript = loadTranscript(item) else { return }
        let chain = settings.chain(for: engine)
        guard !chain.isEmpty else {
            library.update(id) { $0.errorMessage = L("推論エンジンが登録されていません。設定で追加してください。") }
            return
        }
        guard let folder = settings.minutesFolder else {
            library.update(id) { $0.errorMessage = L("議事録の保存先が未設定です。設定で選んでください。") }
            return
        }
        let onBattery = !power.isOnAC && !force
        let runnable = onBattery ? chain.filter { !$0.isLocal } : chain
        let hasLocal = chain.contains { $0.isLocal }
        let structure = templates.structure(named: template)

        library.update(id) { $0.status = .summarizing; $0.errorMessage = nil; $0.pendingSummary = nil }

        Task {
            var failures: [String] = []
            for config in runnable {
                let provider = Providers.make(config)
                activity[id] = L("\(config.name) に接続中")
                guard await provider.isAvailable() else {
                    failures.append(LLMError.unreachable(config.name).localizedDescription)
                    continue
                }
                do {
                    let summarizer = Summarizer(provider: provider) { message in
                        Task { @MainActor in self.activity[id] = "\(config.name): \(message)" }
                    }
                    let draft: MinutesDraft
                    do {
                        draft = try await summarizer.summarize(transcript, structure: structure, recordedAt: item.createdAt)
                    } catch {
                        await provider.release()
                        throw error
                    }
                    await provider.release()
                    let engineName = "\(config.name) (\(config.model))"
                    let url = try MinutesWriter.write(draft, item: item, engine: engineName, to: folder)
                    library.update(id) {
                        $0.status = .done
                        $0.title = draft.title
                        $0.minutesPath = url.path
                        $0.engine = engineName
                    }
                    activity[id] = nil
                    if let done = library.item(id) { notifier.summarized(done) }
                    return
                } catch {
                    failures.append("\(config.name): \(error.localizedDescription)")
                }
            }

            activity[id] = nil
            if onBattery, hasLocal {
                library.update(id) {
                    $0.status = .waitingPower
                    $0.pendingSummary = PendingSummary(engine: engine, template: template, queuedAt: Date())
                    $0.errorMessage = failures.isEmpty ? nil : failures.joined(separator: "\n")
                }
                if let queued = library.item(id) { notifier.queuedForPower(queued) }
            } else {
                library.update(id) { $0.status = .transcribed; $0.errorMessage = failures.joined(separator: "\n") }
                notifier.failed(L("要約できませんでした"), failures.last ?? item.displayTitle)
            }
        }
    }

    /// Run a waiting job now, on battery.
    func forceRun(_ id: String) {
        guard let pending = library.item(id)?.pendingSummary else { return }
        summarize(id, engine: pending.engine, template: pending.template, force: true)
    }

    func cancelWaiting(_ id: String) {
        library.update(id) { $0.status = .transcribed; $0.pendingSummary = nil }
    }

    private func resumeWaitingForPower() {
        for item in library.items where item.status == .waitingPower {
            guard let pending = item.pendingSummary else { continue }
            summarize(item.id, engine: pending.engine, template: pending.template)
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
