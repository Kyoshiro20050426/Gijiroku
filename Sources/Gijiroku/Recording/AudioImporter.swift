import AVFoundation
import UniformTypeIdentifiers

enum ImportError: LocalizedError {
    case noAudio
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .noAudio: L("このファイルには音声トラックがありません。")
        case .failed(let message): L("ファイルを読み込めませんでした: \(message)")
        }
    }
}

/// Converts an existing audio or video file (m4a, mp3, wav, mp4, mov, …) to the
/// 16 kHz mono Float32 CAF the worker expects.
enum AudioImporter {
    static let contentTypes: [UTType] = [.audio, .movie]

    static func isSupported(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return contentTypes.contains { type.conforms(to: $0) }
    }

    /// Returns the duration in seconds.
    static func convert(_ source: URL, to destination: URL) async throws -> TimeInterval {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ImportError.noAudio }

        return try await Task.detached(priority: .userInitiated) {
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: TrackWriter.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: true,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else {
                throw ImportError.failed(reader.error?.localizedDescription ?? "unknown")
            }
            let file = try AVAudioFile(
                forWriting: destination,
                settings: TrackWriter.outputFormat.settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            var frames: AVAudioFramePosition = 0
            while let sample = output.copyNextSampleBuffer() {
                guard let buffer = sample.pcmBuffer() else { continue }
                try file.write(from: buffer)
                frames += AVAudioFramePosition(buffer.frameLength)
            }
            if reader.status == .failed {
                throw ImportError.failed(reader.error?.localizedDescription ?? "unknown")
            }
            return Double(frames) / TrackWriter.sampleRate
        }.value
    }
}
