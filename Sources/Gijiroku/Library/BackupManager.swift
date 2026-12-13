import AVFoundation
import Foundation

/// Copies each transcribed recording to the backup folder, waits until the copy is
/// uploaded (for synced folders such as Google Drive), and then removes the audio and
/// transcript on this Mac after the configured number of days. `meta.json` stays, so the
/// recording stays in the list and is read from the backup from then on.
@MainActor
final class BackupManager {
    private let settings: AppSettings
    private let library: RecordingLibrary
    private var timer: Timer?
    private var running: Set<String> = []
    var onError: ((String) -> Void)?

    init(settings: AppSettings, library: RecordingLibrary) {
        self.settings = settings
        self.library = library
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sweep() }
        }
        sweep()
    }

    /// Back up every transcribed recording that has no backup yet, then check uploads and expiry.
    func sweep() {
        if settings.backupRoot != nil {
            for item in library.items where item.backupStartedAt == nil && item.hasTranscript && !item.isLocalDataRemoved {
                backup(item.id)
            }
        }
        checkUploadsAndExpiry()
    }

    /// Copy (or refresh) the backup of one recording.
    func backup(_ id: String) {
        guard let root = settings.backupRoot, let item = library.item(id), !item.isLocalDataRemoved,
              !running.contains(id)
        else { return }
        running.insert(id)
        let destination = root.appendingPathComponent(item.id, isDirectory: true)
        Task {
            defer { running.remove(id) }
            do {
                try await Task.detached(priority: .utility) {
                    try Self.copy(item, to: destination)
                }.value
                library.update(id) {
                    $0.backupPath = destination.path
                    $0.backupStartedAt = $0.backupStartedAt ?? Date()
                    $0.uploadConfirmedAt = nil
                }
                checkUploadsAndExpiry()
            } catch {
                onError?("\(item.displayTitle): \(error.localizedDescription)")
            }
        }
    }

    private nonisolated static func copy(_ item: RecordingItem, to destination: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for source in item.sources {
            let local = item.folder.appendingPathComponent(source.fileName)
            guard fm.fileExists(atPath: local.path) else { continue }
            try encodeFLAC(local, to: destination.appendingPathComponent(source.backupFileName))
        }
        for name in ["transcript.json", "transcript.txt", "meta.json"] {
            let local = item.folder.appendingPathComponent(name)
            guard fm.fileExists(atPath: local.path) else { continue }
            let target = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.copyItem(at: local, to: target)
        }
    }

    /// Write a 16-bit FLAC under a temporary name, then move it into place.
    /// The samples are converted to 16-bit first: given Float32, the encoder keeps 24 bits.
    private nonisolated static func encodeFLAC(_ source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard let int16 = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: format.sampleRate, channels: format.channelCount, interleaved: false
        ), let converter = AVAudioConverter(from: format, to: int16),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16),
            let converted = AVAudioPCMBuffer(pcmFormat: int16, frameCapacity: 1 << 16)
        else { throw CocoaError(.fileWriteUnknown) }

        let temp = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).partial.flac")
        try? FileManager.default.removeItem(at: temp)
        do {
            // The file is closed when `output` goes out of scope, before the move.
            let output = try AVAudioFile(
                forWriting: temp,
                settings: [
                    AVFormatIDKey: kAudioFormatFLAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount,
                ],
                commonFormat: .pcmFormatInt16,
                interleaved: false
            )
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try converter.convert(to: converted, from: buffer)
                try output.write(from: converted)
            }
        }
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: temp, to: target)
    }

    // MARK: Upload check and local removal

    private func checkUploadsAndExpiry() {
        for item in library.items where item.backupStartedAt != nil && !item.isLocalDataRemoved {
            guard let folder = item.backupFolder else { continue }
            if item.uploadConfirmedAt == nil {
                guard Self.isUploaded(item, in: folder) else { continue }
                library.update(item.id) { $0.uploadConfirmedAt = Date() }
            }
            removeLocalDataIfDue(item.id)
        }
    }

    /// Every file of the backup exists and, in a synced folder, has been uploaded.
    nonisolated static func isUploaded(_ item: RecordingItem, in folder: URL) -> Bool {
        var names = ["transcript.json"] + item.sources.map(\.backupFileName)
        names.removeAll { name in
            // A source that never produced a file (e.g. a failed capture) is not expected.
            name.hasSuffix(".flac") && !FileManager.default.fileExists(
                atPath: item.folder.appendingPathComponent(name.replacingOccurrences(of: ".flac", with: ".caf")).path
            )
        }
        for name in names {
            var url = folder.appendingPathComponent(name)
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemIsUploadedKey])
            else { return false }
            if values.isUbiquitousItem == true {
                if values.ubiquitousItemIsUploaded != true { return false }
            } else if (values.fileSize ?? 0) == 0 {
                return false
            }
        }
        return true
    }

    private func removeLocalDataIfDue(_ id: String) {
        let days = settings.deleteLocalAfterDays
        guard days > 0, let item = library.item(id), let started = item.backupStartedAt,
              item.uploadConfirmedAt != nil,
              Date().timeIntervalSince(started) >= TimeInterval(days) * 86_400,
              item.status != .transcribing, item.status != .summarizing
        else { return }
        let fm = FileManager.default
        for url in item.sources.map({ item.folder.appendingPathComponent($0.fileName) })
            + [item.folder.appendingPathComponent("transcript.json"), item.folder.appendingPathComponent("transcript.txt")] {
            try? fm.removeItem(at: url)
        }
        library.update(id) { $0.localDataRemovedAt = Date() }
    }
}
