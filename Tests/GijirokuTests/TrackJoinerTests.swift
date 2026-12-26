import AVFoundation
import XCTest
@testable import Gijiroku

final class TrackJoinerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A track of `seconds` filled with `value`.
    private func makeTrack(_ name: String, seconds: Double, value: Float) throws -> URL {
        let url = folder.appendingPathComponent(name)
        // The file is complete only once AVAudioFile is released.
        try autoreleasepool {
            let file = try AVAudioFile(
                forWriting: url, settings: TrackWriter.outputFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false
            )
            let n = AVAudioFrameCount(seconds * TrackWriter.sampleRate)
            let buffer = AVAudioPCMBuffer(pcmFormat: TrackWriter.outputFormat, frameCapacity: n)!
            buffer.frameLength = n
            buffer.floatChannelData![0].update(repeating: value, count: Int(n))
            try file.write(from: buffer)
        }
        return url
    }

    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096)!
        var out: [Float] = []
        // One read can return fewer frames than asked for.
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            out += UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
        }
        return out
    }

    func testAppendsThePartAfterTheMainTrack() throws {
        let main = try makeTrack("mic.caf", seconds: 2, value: 0.5)
        let part = try makeTrack("resume-mic.caf", seconds: 1, value: -0.25)
        try TrackJoiner.append(part, to: main, mainDuration: 2)

        let s = try samples(main)
        XCTAssertEqual(s.count, 48_000)
        XCTAssertEqual(s[31_999], 0.5)
        XCTAssertEqual(s[32_000], -0.25)
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        XCTAssertEqual(TrackJoiner.duration(of: main) ?? 0, 3, accuracy: 0.001)
    }

    func testPadsAShortMainTrackWithSilence() throws {
        let main = try makeTrack("mic.caf", seconds: 1, value: 0.5)
        let part = try makeTrack("resume-mic.caf", seconds: 1, value: 0.25)
        try TrackJoiner.append(part, to: main, mainDuration: 2)

        let s = try samples(main)
        XCTAssertEqual(s.count, 48_000)
        XCTAssertEqual(s[20_000], 0)  // the padding
        XCTAssertEqual(s[40_000], 0.25)
    }

    func testAMissingMainTrackCountsAsSilence() throws {
        let main = folder.appendingPathComponent("system.caf")
        let part = try makeTrack("resume-system.caf", seconds: 1, value: 0.25)
        try TrackJoiner.append(part, to: main, mainDuration: 1)

        let s = try samples(main)
        XCTAssertEqual(s.count, 32_000)
        XCTAssertEqual(s[0], 0)
        XCTAssertEqual(s[16_000], 0.25)
    }
}
