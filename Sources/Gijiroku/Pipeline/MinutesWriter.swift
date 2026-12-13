import Foundation

/// Writes minutes as Markdown with front matter (works as a plain folder or inside an Obsidian vault).
enum MinutesWriter {
    static func write(_ draft: MinutesDraft, item: RecordingItem, engine: String, to folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = Fmt.dayFormatter.string(from: item.createdAt)
        let base = "\(day)_\(sanitize(draft.title))"
        var url = folder.appendingPathComponent(base + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)_\(n).md")
            n += 1
        }

        let frontMatter = """
        ---
        title: \(yamlString(draft.title))
        date: \(Fmt.isoMinuteFormatter.string(from: item.createdAt))
        type: \(draft.type)
        duration: \(Fmt.minutes(item.duration))
        language: \(item.language)
        engine: \(yamlString(engine))
        transcript: \(yamlString(item.transcriptTextURL.path))
        tags:
          - gijiroku
          - \(draft.type)
        ---

        # \(draft.title)

        """
        try (frontMatter + draft.body + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func sanitize(_ title: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]\n\r\t")
        let cleaned = title.unicodeScalars.map { banned.contains($0) ? "_" : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        return String((cleaned.isEmpty ? L("議事録") : cleaned).prefix(60))
    }

    private static func yamlString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
