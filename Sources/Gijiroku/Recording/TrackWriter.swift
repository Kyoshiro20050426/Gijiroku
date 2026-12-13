import AVFoundation
import CoreMedia

/// Writes one audio track to disk as 16 kHz mono Float32 CAF while recording.
///
/// Every buffer is placed by its host timestamp, so gaps (a source that delivers nothing
/// while silent, a late start) are filled with silence and all tracks of one recording
/// stay aligned to the same start time. The file is appended to continuously, so a crash
/// loses at most the last buffer.
final class TrackWriter {
    static let sampleRate: Double = 16_000
    static let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
    )!

    let url: URL
    private let startHostSeconds: Double
    private let queue = DispatchQueue(label: "gijiroku.trackwriter")
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private var framesWritten: AVAudioFramePosition = 0

    init(url: URL, startHostSeconds: Double) throws {
        self.url = url
        self.startHostSeconds = startHostSeconds
        file = try AVAudioFile(
            forWriting: url,
            settings: Self.outputFormat.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
    }

    /// Current host time in seconds, the clock used by AVAudioTime and ScreenCaptureKit.
    static func hostNow() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    /// Append a buffer that started at `hostSeconds`. Safe to call from any thread.
    func append(_ buffer: AVAudioPCMBuffer, hostSeconds: Double?) {
        guard let converted = convert(buffer) else { return }
        queue.async { [self] in
            guard let file else { return }
            if let hostSeconds {
                let expected = AVAudioFramePosition(((hostSeconds - startHostSeconds) * Self.sampleRate).rounded())
                let gap = expected - framesWritten
                // Fill gaps longer than 50 ms with silence; ignore jitter.
                if gap > AVAudioFramePosition(Self.sampleRate * 0.05) {
                    writeSilence(frames: gap, to: file)
                }
            }
            do {
                try file.write(from: converted)
                framesWritten += AVAudioFramePosition(converted.frameLength)
            } catch {
                NSLog("Gijiroku: track write failed: \(error)")
            }
        }
    }

    /// Pad the track to `duration` seconds and close the file.
    func finish(duration: Double) {
        queue.sync {
            if let file {
                let target = AVAudioFramePosition(duration * Self.sampleRate)
                if target > framesWritten { writeSilence(frames: target - framesWritten, to: file) }
            }
            file = nil
        }
    }

    private func writeSilence(frames: AVAudioFramePosition, to file: AVAudioFile) {
        var remaining = frames
        let chunk: AVAudioFrameCount = 16_000
        while remaining > 0 {
            let n = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
            guard let silence = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: n) else { return }
            silence.frameLength = n
            if let data = silence.floatChannelData { data[0].update(repeating: 0, count: Int(n)) }
            try? file.write(from: silence)
            framesWritten += AVAudioFramePosition(n)
            remaining -= AVAudioFramePosition(n)
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inFormat = buffer.format
        if converter == nil || converterInput != inFormat {
            converter = AVAudioConverter(from: inFormat, to: Self.outputFormat)
            converter?.downmix = true
            converterInput = inFormat
        }
        guard let converter else { return nil }
        let ratio = Self.sampleRate / inFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.outputFormat, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if fed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error || out.frameLength == 0 { return nil }
        return out
    }
}
