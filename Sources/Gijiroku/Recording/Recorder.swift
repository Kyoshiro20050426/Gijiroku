import AppKit
import Foundation

/// When the stop timer fires: after a duration counted from the start, or at a clock time.
enum StopTimerSetting: Equatable {
    case after(TimeInterval)
    case at(Date)
}

/// Records the chosen sources into one recording folder and runs the stop timer.
@MainActor
final class Recorder: ObservableObject {
    enum State: Equatable { case idle, starting, recording, stopping }

    @Published private(set) var state: State = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    @Published var useMicrophone = true
    @Published var useSystemAudio = false
    /// The timer as the user set it. While idle, `.after` is counted from the next start.
    @Published private(set) var timerSetting: StopTimerSetting?
    /// When the running recording will stop, if a timer is set.
    @Published private(set) var deadline: Date?
    @Published var lastError: String?
    /// The recording that stopped last, which the panel can continue. Cleared by the counter reset.
    @Published private(set) var lastFinishedID: String?

    var isRecording: Bool { state == .recording || state == .stopping }
    var remaining: TimeInterval? { deadline.map { $0.timeIntervalSinceNow } }
    var selectedSources: [AudioSource] {
        var s: [AudioSource] = []
        if useMicrophone { s.append(.microphone) }
        if useSystemAudio { s.append(.system) }
        return s
    }

    /// Called with the finished recording after `stop()`.
    var onFinished: ((RecordingItem) -> Void)?
    /// Called after recording has started.
    var onStarted: (() -> Void)?
    /// Called when the microphone changed during a recording: true when it continues on the new input.
    var onMicrophoneChange: ((Bool) -> Void)?
    /// Called once per deadline when the stop timer has 5 minutes or less left.
    var onTimerWarning: ((Date) -> Void)?
    private var warnedDeadline: Date?

    private let library: RecordingLibrary
    private let settings: AppSettings
    private var current: RecordingItem?
    private var writers: [TrackWriter] = []
    private var mic: MicCapture?
    private var system: SystemAudioCapture?
    private var startedAt: Date?
    /// Length of the recording before this run (0 for a new recording).
    private var baseDuration: TimeInterval = 0
    /// True while this run continues an earlier recording into resume-*.caf files.
    private var isResuming = false
    private var ticker: Timer?

    init(library: RecordingLibrary, settings: AppSettings) {
        self.library = library
        self.settings = settings
    }

    func toggle() {
        switch state {
        case .idle: Task { await start() }
        case .recording: Task { await stop() }
        default: break
        }
    }

    /// Put the counter back to 00:00 once a recording has ended.
    func resetElapsed() {
        guard state == .idle else { return }
        elapsed = 0
        lastFinishedID = nil
    }

    /// Whether `item` can be continued: recorded here, with its audio still on this Mac.
    static func canResume(_ item: RecordingItem) -> Bool {
        !item.sources.isEmpty && !item.sources.contains(.file) && !item.isLocalDataRemoved
            && [.recorded, .transcribed, .done, .failed].contains(item.status)
    }

    func start() async {
        await begin(resuming: nil)
    }

    /// Record more onto the end of `item`, with the sources it was recorded with.
    func resume(_ item: RecordingItem) async {
        guard Self.canResume(item) else { return }
        await begin(resuming: item)
    }

    private func begin(resuming existing: RecordingItem?) async {
        guard state == .idle else { return }
        let sources = existing?.sources ?? selectedSources
        guard !sources.isEmpty else {
            lastError = L("録音する音源を1つ以上選んでください。")
            return
        }
        state = .starting
        lastError = nil

        let now = Date()
        var item = existing ?? RecordingItem(
            id: Fmt.idFormatter.string(from: now),
            createdAt: now,
            sources: sources,
            language: settings.defaultLanguage
        )
        let resuming = existing != nil
        func trackURL(_ source: AudioSource) -> URL {
            resuming ? TrackJoiner.partURL(source, in: item.folder) : item.folder.appendingPathComponent(source.fileName)
        }
        do {
            if sources.contains(.microphone), !(await MicCapture.requestAccess()) {
                throw CaptureError.microphoneDenied
            }
            try AppPaths.ensure(item.folder)
            let startHost = TrackWriter.hostNow()
            var newWriters: [TrackWriter] = []
            for source in sources {
                let writer = try TrackWriter(url: trackURL(source), startHostSeconds: startHost)
                newWriters.append(writer)
                switch source {
                case .microphone:
                    let capture = MicCapture()
                    capture.onDeviceChange = { [weak self] ok in self?.onMicrophoneChange?(ok) }
                    try capture.start(writer: writer)
                    mic = capture
                case .system:
                    let capture = SystemAudioCapture()
                    capture.onError = { [weak self] error in
                        Task { @MainActor in self?.lastError = L("システム音声の取り込みが止まりました: \(error.localizedDescription)") }
                    }
                    try await capture.start(writer: writer)
                    system = capture
                case .file:
                    break  // imported files are not recorded
                }
            }
            writers = newWriters
        } catch {
            await tearDownCaptures()
            writers = []
            if resuming {
                for source in sources { try? FileManager.default.removeItem(at: trackURL(source)) }
            } else {
                try? FileManager.default.removeItem(at: item.folder)
            }
            lastError = error.localizedDescription
            state = .idle
            return
        }

        item.status = .recording
        item.errorMessage = nil
        item.pendingSummary = nil
        library.upsert(item)
        current = item
        startedAt = now
        baseDuration = existing?.duration ?? 0
        isResuming = resuming
        elapsed = baseDuration
        lastFinishedID = nil
        switch timerSetting {
        case .after(let d): deadline = now.addingTimeInterval(d)
        case .at(let date): deadline = date
        case nil: deadline = nil
        }
        state = .recording
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        updateDockBadge()
        onStarted?()
    }

    func stop() async {
        guard state == .recording, var item = current, let startedAt else { return }
        state = .stopping
        ticker?.invalidate()
        ticker = nil
        let duration = Date().timeIntervalSince(startedAt)
        await tearDownCaptures()
        for writer in writers { writer.finish(duration: duration) }
        writers = []

        if isResuming {
            let failure = await Self.joinParts(item, baseDuration: baseDuration)
            if let failure {
                lastError = L("続きの音声をつなげられませんでした: \(failure)")
            }
        }
        item.duration = baseDuration + duration
        item.status = .recorded
        library.upsert(item)
        current = nil
        self.startedAt = nil
        baseDuration = 0
        isResuming = false
        deadline = nil
        timerSetting = nil
        elapsed = item.duration
        lastFinishedID = item.id
        state = .idle
        updateDockBadge()
        onFinished?(item)
    }

    /// Append every resume-*.caf of `item` to its tracks. Returns an error message on failure.
    static func joinParts(_ item: RecordingItem, baseDuration: TimeInterval) async -> String? {
        let folder = item.folder
        let sources = item.sources
        return await Task.detached(priority: .userInitiated) {
            for source in sources {
                let part = TrackJoiner.partURL(source, in: folder)
                guard FileManager.default.fileExists(atPath: part.path) else { continue }
                do {
                    try TrackJoiner.append(part, to: folder.appendingPathComponent(source.fileName), mainDuration: baseDuration)
                } catch {
                    return error.localizedDescription
                }
            }
            return nil
        }.value
    }

    // MARK: Stop timer

    func setTimer(_ setting: StopTimerSetting?) {
        timerSetting = setting
        guard isRecording, let startedAt else { return }
        switch setting {
        case .after(let d): deadline = max(Date(), startedAt.addingTimeInterval(d))
        case .at(let date): deadline = date
        case nil: deadline = nil
        }
    }

    /// Push the stop time back by `minutes`.
    func extendTimer(minutes: Int) {
        let delta = TimeInterval(minutes * 60)
        if isRecording, let d = deadline {
            deadline = max(d, Date()).addingTimeInterval(delta)
            timerSetting = .at(deadline!)
        } else {
            switch timerSetting {
            case .after(let d): timerSetting = .after(d + delta)
            case .at(let date): timerSetting = .at(date.addingTimeInterval(delta))
            case nil: timerSetting = .after(delta)
            }
        }
    }

    // MARK: Private

    private func tick() {
        guard state == .recording, let startedAt else { return }
        elapsed = baseDuration + Date().timeIntervalSince(startedAt)
        updateDockBadge()
        guard let deadline else { return }
        if Date() >= deadline {
            Task { await stop() }
        } else if deadline.timeIntervalSinceNow <= 300, warnedDeadline != deadline {
            warnedDeadline = deadline
            onTimerWarning?(deadline)
        }
    }

    private func tearDownCaptures() async {
        mic?.stop()
        mic = nil
        await system?.stop()
        system = nil
    }

    private func updateDockBadge() {
        NSApp.dockTile.badgeLabel = isRecording ? "● \(Fmt.clock(elapsed))" : nil
        if isRecording != showsRecordingIcon {
            showsRecordingIcon = isRecording
            // nil puts back the bundle's own (green) icon.
            NSApp.applicationIconImage = isRecording ? Self.recordingIcon : nil
        }
    }

    private var showsRecordingIcon = false
    private static let recordingIcon: NSImage? = Bundle.main
        .url(forResource: "AppIcon-Recording", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}
