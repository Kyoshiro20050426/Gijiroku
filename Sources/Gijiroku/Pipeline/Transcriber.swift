import Foundation

enum TranscriberError: LocalizedError {
    case uvNotFound
    case workerNotFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .uvNotFound: L("uv が見つかりません。https://docs.astral.sh/uv/ の手順でインストールするか、設定で uv の場所を指定してください。")
        case .workerNotFound: L("文字起こしワーカー (worker フォルダ) が見つかりません。設定でワーカーの場所を指定してください。")
        case .failed(let message): L("文字起こしに失敗しました: \(message)")
        }
    }
}

/// Runs the Python worker (`uv run gijiroku-worker transcribe …`) and reports its events.
struct Transcriber {
    let uvPathOverride: String
    let workerPathOverride: String
    let model: String

    func locateUV() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [uvPathOverride, "\(home)/.local/bin/uv", "/opt/homebrew/bin/uv", "/usr/local/bin/uv", "\(home)/.cargo/bin/uv"]
        return candidates.filter { !$0.isEmpty }.map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func locateWorker() -> URL? {
        var candidates: [URL] = []
        if !workerPathOverride.isEmpty { candidates.append(URL(fileURLWithPath: workerPathOverride)) }
        if let res = Bundle.main.resourceURL { candidates.append(res.appendingPathComponent("worker")) }
        // `swift run` from the repository: the executable sits in .build/<config>/
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<4 {
            candidates.append(dir.appendingPathComponent("worker"))
            dir = dir.deletingLastPathComponent()
        }
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("pyproject.toml").path)
        }
    }

    var isUVInstalled: Bool { locateUV() != nil }

    /// With `echoCancel`, inputs must be [mic, system]: the system audio is removed from the mic first.
    func transcribe(
        inputs: [URL],
        language: String,
        output: URL,
        echoCancel: Bool = false,
        progress: @escaping @Sendable (String) -> Void
    ) async throws {
        var args = ["transcribe", "--language", language, "--model", model, "--output", output.path]
        for input in inputs { args += ["--input", input.path] }
        if echoCancel, inputs.count == 2 { args.append("--echo-cancel") }
        progress(L("文字起こしの準備中（初回はモデルのダウンロードに数分かかります）"))
        try await runWorker(args, progress: progress)
        guard FileManager.default.fileExists(atPath: output.path) else {
            throw TranscriberError.failed(L("書き起こしのファイルができませんでした"))
        }
    }

    /// Build the Python environment and download the model (first-run setup).
    func prepare(progress: @escaping @Sendable (String) -> Void) async throws {
        progress(L("Python の環境を準備しています（初回は数分かかります）"))
        try await runWorker(["prepare", "--model", model], progress: progress)
    }

    private func runWorker(_ command: [String], progress: @escaping @Sendable (String) -> Void) async throws {
        guard let uv = locateUV() else { throw TranscriberError.uvNotFound }
        guard let worker = locateWorker() else { throw TranscriberError.workerNotFound }
        try AppPaths.ensure(AppPaths.workerEnvironment)

        var args = ["run", "--quiet", "--project", worker.path]
        if FileManager.default.fileExists(atPath: worker.appendingPathComponent("uv.lock").path) {
            args.append("--frozen")
        }
        args += ["gijiroku-worker"] + command

        let process = Process()
        process.executableURL = uv
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["UV_PROJECT_ENVIRONMENT"] = AppPaths.workerEnvironment.path
        env["PYTHONUNBUFFERED"] = "1"
        env["PATH"] = "\(uv.deletingLastPathComponent().path):/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        process.environment = env

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let lines = LineCollector()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            for line in lines.feed(data) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                switch obj["event"] as? String {
                case "progress": progress(Self.describe(obj))
                case "error": lines.lastError = obj["message"] as? String
                default: break
                }
            }
        }
        let errTail = TailBuffer()
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { errTail.append(data) }
        }

        // Cancelling the task (a recording resumed while it is transcribed) ends the worker.
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                process.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch { cont.resume(throwing: error) }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        try Task.checkCancellation()

        guard status == 0 else {
            throw TranscriberError.failed(lines.lastError ?? errTail.text.suffix(400).description)
        }
    }

    /// The worker's progress event in the app's language.
    private static func describe(_ event: [String: Any]) -> String {
        switch event["stage"] as? String {
        case "loading": return L("音声を読み込んでいます")
        case "aec":
            switch event["result"] as? String {
            case "none": return L("回り込みは見つかりませんでした（ヘッドホン使用など）")
            case "done": return L("エコー除去が完了しました")
            default: return L("スピーカーから回り込んだ音を除去しています")
            }
        case "download": return L("モデルをダウンロードしています")
        case "model": return L("モデルを準備しています")
        case "transcribing":
            if let step = event["step"] as? Int, let steps = event["steps"] as? Int, steps > 1 {
                return L("文字起こし中 (\(step)/\(steps))")
            }
            return L("文字起こし中")
        default: return event["message"] as? String ?? ""
        }
    }
}

/// Splits a byte stream into lines across reads.
private final class LineCollector: @unchecked Sendable {
    private var buffer = Data()
    private let lock = NSLock()
    var lastError: String?

    func feed(_ data: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(data)
        var lines: [String] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self))
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        return lines
    }
}

/// Keeps the last few KB of stderr for error messages.
private final class TailBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > 8_192 { data = data.suffix(8_192) }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
