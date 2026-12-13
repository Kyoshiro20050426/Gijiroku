import Foundation

/// The built-in templates, written to the templates folder on first launch.
/// `auto` lets the model decide between meeting and lecture.
enum MinutesTemplate: String, CaseIterable, Identifiable, Codable {
    case auto, meeting, lecture
    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: "自動判定"
        case .meeting: "ミーティング"
        case .lecture: "授業ノート"
        }
    }

    var structure: String {
        switch self {
        case .meeting:
            return Self.meetingStructure
        case .lecture:
            return Self.lectureStructure
        case .auto:
            return """
            まず内容がミーティング（会議・打ち合わせ・ゼミ）か、授業（講義・説明会）か、その他かを判断してください。
            ミーティングなら次の構成:
            \(Self.meetingStructure)

            授業なら次の構成:
            \(Self.lectureStructure)

            その他なら、内容に合った見出しを自分で選んでください。
            どの場合も、中身のない見出しは省いてください。
            """
        }
    }

    private static let meetingStructure = """
    ## 概要
    （2〜3文）
    ## 要点
    （箇条書き）
    ## 決定事項
    （箇条書き）
    ## TODO
    - [ ] 内容（担当: 名前 / 期限: 日付）※担当・期限は発言にある場合だけ書く
    ## 保留・次回の議題
    （箇条書き）
    """

    private static let lectureStructure = """
    ## 概要
    （2〜3文）
    ## 要点
    （箇条書き。説明の流れが分かる順に）
    ## 重要な用語・概念
    （用語: 説明）
    ## 課題・連絡事項
    （提出物、締切、次回の予告など）
    ## 復習ポイント
    （箇条書き）
    """
}

struct MinutesDraft {
    var title: String
    var type: String
    var body: String
}

/// Turns a transcript into minutes, splitting long transcripts to fit the model's input budget.
struct Summarizer {
    let provider: LLMProvider
    var progress: (String) -> Void = { _ in }

    /// `structure` is the body of a template file: the headings and how to fill them.
    func summarize(_ transcript: Transcript, structure: String, recordedAt: Date) async throws -> MinutesDraft {
        let text = transcript.timestampedText
        // Japanese is roughly one token per character; keep half the budget for the prompt and the answer.
        let budget = max(2_000, provider.config.maxInputTokens / 2)
        let language = Self.languageName(transcript.language)

        var material = text
        var materialKind = "書き起こし"
        if text.count > budget {
            material = try await condense(text, budget: budget, language: language)
            materialKind = "書き起こしを部分ごとにまとめたメモ"
        }

        progress("議事録を作成中")
        let system = """
        あなたは会議や授業の音声書き起こしから議事録を作るアシスタントです。
        - 書き起こしは音声認識の結果なので、誤変換や言い間違いを含みます。文脈から正しい語に直して読んでください。
        - 書き起こしにないことを推測で付け足さないでください。
        - 出力は\(language)で書いてください。
        - 出力は必ず次の形式にしてください。最初の3行は固定です。

        TITLE: 内容を表す短いタイトル（30文字以内）
        TYPE: meeting / lecture / other のどれか
        ---
        （ここから本文。Markdown。見出しは ## から）

        本文の構成:
        \(structure)
        """
        let user = """
        録音日時: \(Fmt.isoMinuteFormatter.string(from: recordedAt))
        録音時間: \(Fmt.minutes(transcript.duration))

        以下が\(materialKind)です。

        \(material)
        """
        let raw = try await provider.complete(system: system, user: user)
        return Self.parse(raw)
    }

    /// Map step: summarise each chunk into dense notes, repeating until the notes fit the budget.
    private func condense(_ text: String, budget: Int, language: String) async throws -> String {
        var current = text
        var round = 1
        while current.count > budget {
            let chunks = Self.split(current, maxChars: budget)
            var notes: [String] = []
            for (i, chunk) in chunks.enumerated() {
                progress("長い書き起こしを分割して要約中 (\(i + 1)/\(chunks.count))" + (round > 1 ? " 第\(round)段" : ""))
                let system = """
                あなたは長い会議や授業の書き起こしを、後で議事録にまとめるためのメモに圧縮します。
                - 書き起こしは音声認識の結果なので、誤変換は文脈から直してください。
                - 話題、主張、数字、固有名詞、決まったこと、頼まれたこと（誰が・いつまでに）、課題や締切は落とさないでください。
                - 雑談や繰り返しは省いてください。
                - 箇条書きで、各項目の先頭に元の時刻 [mm:ss] を残してください。
                - \(language)で書いてください。
                """
                let user = "以下は書き起こし全体の \(i + 1)/\(chunks.count) 番目の部分です。\n\n\(chunk)"
                notes.append(try await provider.complete(system: system, user: user))
            }
            current = notes.joined(separator: "\n\n")
            round += 1
            if round > 4 { break }
        }
        return current
    }

    /// Split on line boundaries into pieces of at most `maxChars` characters.
    static func split(_ text: String, maxChars: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if !current.isEmpty, current.count + line.count + 1 > maxChars {
                chunks.append(current)
                current = ""
            }
            if line.count > maxChars {
                // A single huge line (no segment breaks): hard-split it.
                var rest = Substring(line)
                while rest.count > maxChars {
                    chunks.append(String(rest.prefix(maxChars)))
                    rest = rest.dropFirst(maxChars)
                }
                current = String(rest)
            } else {
                current += current.isEmpty ? String(line) : "\n" + line
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Read the TITLE / TYPE header; tolerate models that wrap the answer or skip the header.
    static func parse(_ raw: String) -> MinutesDraft {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
        }
        var title = "議事録"
        var type = "other"
        var bodyLines: [Substring] = []
        var inHeader = true
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inHeader {
                if trimmed.uppercased().hasPrefix("TITLE:") {
                    title = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                    continue
                }
                if trimmed.uppercased().hasPrefix("TYPE:") {
                    type = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces).lowercased()
                    continue
                }
                if trimmed == "---" { inHeader = false; continue }
                if trimmed.isEmpty { continue }
                inHeader = false
            }
            bodyLines.append(line)
        }
        if !["meeting", "lecture", "other"].contains(type) { type = "other" }
        if title.isEmpty { title = "議事録" }
        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return MinutesDraft(title: title, type: type, body: body)
    }

    static func languageName(_ code: String?) -> String {
        switch code {
        case "en": "英語"
        case "ja", nil: "日本語"
        default: "書き起こしと同じ言語"
        }
    }
}
