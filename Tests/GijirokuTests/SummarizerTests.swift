import XCTest
@testable import Gijiroku

final class SplitTests: XCTestCase {
    func testShortTextStaysWhole() {
        XCTAssertEqual(Summarizer.split("a\nb", maxChars: 100), ["a\nb"])
    }

    func testSplitsOnLinesWithinTheLimit() {
        let lines = (1...50).map { "[00:\(String(format: "%02d", $0))] 行\($0)" }
        let chunks = Summarizer.split(lines.joined(separator: "\n"), maxChars: 100)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 100 })
        // No line is lost or cut.
        XCTAssertEqual(chunks.flatMap { $0.split(separator: "\n").map(String.init) }, lines)
    }

    func testCutsALineLongerThanTheLimit() {
        let chunks = Summarizer.split(String(repeating: "あ", count: 250), maxChars: 100)
        XCTAssertEqual(chunks.map(\.count), [100, 100, 50])
    }
}

final class ProviderBudgetTests: XCTestCase {
    private func config(_ kind: ProviderConfig.Kind, _ tokens: Int) -> ProviderConfig {
        var c = ProviderConfig()
        c.kind = kind
        c.maxInputTokens = tokens
        return c
    }

    func testOllamaDefaultContextIs32k() {
        XCTAssertEqual(ProviderConfig.Kind.ollama.defaultMaxInputTokens, 32_768)
    }

    func testOllamaChunkFitsTheContext() {
        // A timestamped Japanese transcript measured 0.63 tokens per character, and
        // 12,000 tokens are kept for the prompt, thinking and the minutes.
        let budget = config(.ollama, 32_768).inputCharBudget
        XCTAssertLessThanOrEqual(Double(budget) * 0.63 + 12_000, 32_768)
        // A 90-minute lecture (about 42,000 characters) goes in two pieces, not more.
        XCTAssertGreaterThan(budget, 21_000)
    }

    func testSmallContextStillHasAFloor() {
        XCTAssertEqual(config(.ollama, 4_096).inputCharBudget, 2_000)
    }

    func testOtherProvidersUseHalfTheBudget() {
        XCTAssertEqual(config(.openAICompatible, 32_000).inputCharBudget, 16_000)
    }
}
