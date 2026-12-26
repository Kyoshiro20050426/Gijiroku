import AVFoundation

/// Appends one track file to the end of another (both 16 kHz mono Float32, as TrackWriter writes them).
enum TrackJoiner {
    /// The file a resumed recording writes for `source` until it is joined on stop.
    static func partURL(_ source: AudioSource, in folder: URL) -> URL {
        folder.appendingPathComponent("resume-" + source.fileName)
    }

    /// Append `part` to `main`. `main` is first cut or padded with silence to `mainDuration`
    /// seconds, so every track of a recording keeps the same timeline. A missing `main`
    /// counts as silence. On success `part` is removed; on failure both files stay as they were.
    static func append(_ part: URL, to main: URL, mainDuration: TimeInterval) throws {
        let format = TrackWriter.outputFormat
        let joined = main.deletingLastPathComponent()
            .appendingPathComponent(".joining-" + main.lastPathComponent)
        try? FileManager.default.removeItem(at: joined)
        do {
            // The file is only complete once AVAudioFile is released: drain the pool before moving it.
            try autoreleasepool {
                let out = try AVAudioFile(
                    forWriting: joined, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false
                )
                let target = AVAudioFramePosition((mainDuration * TrackWriter.sampleRate).rounded())
                var written: AVAudioFramePosition = 0
                if FileManager.default.fileExists(atPath: main.path) {
                    written = try copy(from: AVAudioFile(forReading: main), to: out, limit: target)
                }
                if target > written { try writeSilence(frames: target - written, to: out) }
                _ = try copy(from: AVAudioFile(forReading: part), to: out, limit: nil)
            }
        } catch {
            try? FileManager.default.removeItem(at: joined)
            throw error
        }
        if FileManager.default.fileExists(atPath: main.path) {
            _ = try FileManager.default.replaceItemAt(main, withItemAt: joined)
        } else {
            try FileManager.default.moveItem(at: joined, to: main)
        }
        try? FileManager.default.removeItem(at: part)
    }

    /// Length of a track file in seconds.
    static func duration(of url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    private static func copy(from input: AVAudioFile, to output: AVAudioFile, limit: AVAudioFramePosition?) throws -> AVAudioFramePosition {
        let chunk: AVAudioFrameCount = 160_000
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunk) else { return 0 }
        var copied: AVAudioFramePosition = 0
        while input.framePosition < input.length {
            if let limit, copied >= limit { break }
            var want = chunk
            if let limit { want = AVAudioFrameCount(min(AVAudioFramePosition(chunk), limit - copied)) }
            try input.read(into: buffer, frameCount: want)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
            copied += AVAudioFramePosition(buffer.frameLength)
        }
        return copied
    }

    private static func writeSilence(frames: AVAudioFramePosition, to file: AVAudioFile) throws {
        var remaining = frames
        let chunk: AVAudioFrameCount = 160_000
        while remaining > 0 {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
            guard let silence = AVAudioPCMBuffer(pcmFormat: TrackWriter.outputFormat, frameCapacity: n) else { return }
            silence.frameLength = n
            silence.floatChannelData?[0].update(repeating: 0, count: Int(n))
            try file.write(from: silence)
            remaining -= AVAudioFramePosition(n)
        }
    }
}
