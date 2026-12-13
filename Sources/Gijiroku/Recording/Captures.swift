import AVFoundation
import CoreMedia
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case microphoneDenied
    case noInputDevice
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: L("マイクの使用が許可されていません。システム設定 > プライバシーとセキュリティ > マイク で許可してください。")
        case .noInputDevice: L("使用できるマイクが見つかりません。")
        case .noDisplay: L("システム音声を取り込むためのディスプレイが見つかりません。")
        }
    }
}

/// Microphone input via AVAudioEngine. When the input device changes (a headset is
/// unplugged, the lid closes on the built-in mic, …) it switches to the new default input.
final class MicCapture {
    private let engine = AVAudioEngine()
    private var writer: TrackWriter?
    private var observer: NSObjectProtocol?
    /// Called on the main queue after the input device changed: true when recording continues.
    var onDeviceChange: ((Bool) -> Void)?

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(writer: TrackWriter) throws {
        self.writer = writer
        try installAndStart()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.restart() }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func installAndStart() throws {
        guard let writer else { return }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError.noInputDevice }
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
            let host = time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : nil
            writer.append(buffer, hostSeconds: host)
        }
        engine.prepare()
        try engine.start()
    }

    private func restart() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        do {
            try installAndStart()
            onDeviceChange?(true)
        } catch {
            onDeviceChange?(false)
        }
    }
}

/// Audio that other apps play (Zoom, a browser, …) via ScreenCaptureKit.
/// Needs the Screen Recording permission; this app's own sound is excluded.
final class SystemAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var writer: TrackWriter?
    private let queue = DispatchQueue(label: "gijiroku.systemaudio")
    var onError: ((Error) -> Void)?

    func start(writer: TrackWriter) async throws {
        self.writer = writer
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw CaptureError.noDisplay }
        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Video is not used: keep it as small and as rare as the API allows.
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.queueDepth = 3

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        if let stream { try? await stream.stopCapture() }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let buffer = sampleBuffer.pcmBuffer() else { return }
        writer?.append(buffer, hostSeconds: sampleBuffer.presentationTimeStamp.seconds)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }
}

extension CMSampleBuffer {
    /// Copy the audio of this sample buffer into an AVAudioPCMBuffer.
    func pcmBuffer() -> AVAudioPCMBuffer? {
        guard let description = formatDescription,
              var asbd = description.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &asbd)
        else { return nil }
        let frames = AVAudioFrameCount(numSamples)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            self, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList
        )
        return status == noErr ? buffer : nil
    }
}
