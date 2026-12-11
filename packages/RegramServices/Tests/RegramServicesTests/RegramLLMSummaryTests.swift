import XCTest
@testable import RegramServices

final class RegramLLMSummaryTests: XCTestCase {
    func testPromptReplacesPlaceholdersInSinglePassWithoutDoubleExpansion() {
        let prompt = rgLLMSummaryUserPrompt(
            template: "Reply in @toLang.\nQuestion: @question\nBody:\n@text",
            text: "User wrote literal @toLang and @question and @text here.",
            toLang: "en",
            question: "What did @text decide?"
        )
        XCTAssertTrue(prompt.contains("Reply in English."))
        XCTAssertTrue(prompt.contains("Question: What did @text decide?"))
        XCTAssertTrue(prompt.contains("User wrote literal @toLang and @question and @text here."))
    }

    func testPromptInsertsFocusQuestionWhenTemplateHasNoQuestionPlaceholder() {
        let withQuestion = rgLLMSummaryUserPrompt(
            template: rgLLMSummaryDefaultPrompt,
            text: "Message body",
            toLang: "en",
            question: "List blockers"
        )
        XCTAssertTrue(withQuestion.contains("Focus specifically on answering this question based on the messages:\nList blockers\n\nMessage body"))

        let blankQuestion = rgLLMSummaryUserPrompt(
            template: rgLLMSummaryDefaultPrompt,
            text: "Message body",
            toLang: "en",
            question: "   \n  "
        )
        XCTAssertFalse(blankQuestion.contains("Focus specifically on answering"))
        XCTAssertTrue(blankQuestion.hasSuffix("\n\nMessage body"))
    }

    func testSplitChunksRespectsMessageBoundariesAndUTF8() {
        let blockA = String(repeating: "你", count: 10)
        let blockB = String(repeating: "好", count: 10)
        let blockC = String(repeating: "世", count: 10)
        let joined = [blockA, blockB, blockC].joined(separator: "\n\n---\n\n")
        let chunks = rgSummarySplitChunks(joined, maxChunkBytes: 40)
        XCTAssertEqual(chunks, [blockA, blockB, blockC])

        let oversizedLine = String(repeating: "界", count: 25)
        let splitOversized = rgSummarySplitChunks(oversizedLine, maxChunkBytes: 30)
        XCTAssertGreaterThan(splitOversized.count, 1)
        XCTAssertEqual(splitOversized.joined(), oversizedLine)
        for chunk in splitOversized {
            XCTAssertLessThanOrEqual(chunk.utf8.count, 30)
        }
    }

    func testFormatSummaryExportTextAndFilename() {
        let entries = [
            RGSummaryExportEntry(timestamp: 0, sender: "Alice", text: "  Hello world  "),
            RGSummaryExportEntry(timestamp: 60, sender: "   ", text: "Line 1\nLine 2")
        ]
        let formatted = rgFormatSummaryExportText(entries, timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(
            formatted,
            "[1970-01-01 00:00:00] Alice\n  Hello world  \n\n---\n\n[1970-01-01 00:01:00]\nLine 1\nLine 2"
        )

        let filename = rgSummaryExportFilename(
            date: Date(timeIntervalSince1970: 0),
            timeZone: TimeZone(secondsFromGMT: 0)!
        )
        XCTAssertEqual(filename, "Regram-messages-19700101-000000.txt")
    }
}
