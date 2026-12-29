import Foundation
import XCTest
@testable import TTLogCore

final class GarbledScoreTests: XCTestCase {
    private func pairs(_ s: String, _ a: Int, _ b: Int) -> Set<[Int]> { GarbledScore.pairs(in: s, scores: [a, b]) }

    func testGarbledCallsFromPractice() {
        // 2026-12 の練習で、iPad が返した読み
        XCTAssertEqual(pairs("じゆうの8", 9, 8), [[10, 8]])
        XCTAssertEqual(pairs("じゆうの7", 6, 10), [[10, 7]])
        XCTAssertEqual(pairs("よくないじゆうの5", 5, 9), [[10, 5]])
        XCTAssertEqual(pairs("せめじゅうの8", 7, 10), [[10, 8]])
        XCTAssertEqual(pairs("これはじゅうのじゅう", 9, 10), [[10, 10]])
        XCTAssertEqual(pairs("なのに", 2, 6), [[7, 2]])
        XCTAssertEqual(pairs("この4", 3, 5), [[5, 4]])
        XCTAssertEqual(pairs("ちの0", 0, 0), [[1, 0]])
        XCTAssertEqual(pairs("ちのに", 1, 1), [[1, 2]])
        XCTAssertEqual(pairs("じゆうのきゅうで", 9, 9), [[10, 9]])
    }

    func testOnlyNextScores() {
        XCTAssertTrue(pairs("じゆうの8", 5, 3).isEmpty)
        XCTAssertTrue(pairs("じゆうの8", 10, 8).isEmpty, "いまのスコアは進む形ではない")
        XCTAssertTrue(pairs("なのに", 3, 6).isEmpty)
    }

    func testTalkIsNotScore() {
        XCTAssertTrue(pairs("たなかさんのに", 2, 2).isEmpty, "数だとはっきりしない言葉は、前に話が付いたら読まない")
        XCTAssertTrue(pairs("すきなのに", 2, 6).isEmpty)
        XCTAssertTrue(pairs("やのさん", 5, 2).isEmpty, "短い名前を 5-3 にしない")
        XCTAssertTrue(pairs("ななめに", 7, 1).isEmpty)
        XCTAssertTrue(pairs("やばい", 9, 8).isEmpty)
        XCTAssertTrue(pairs("じゆう", 9, 8).isEmpty)
        XCTAssertTrue(pairs("", 0, 0).isEmpty)
        XCTAssertTrue(pairs("8", 7, 6).isEmpty, "片方の数だけでは決めない")
    }

    func testClearNumbersAreNotChanged() {
        XCTAssertTrue(pairs("さんのに", 2, 4).isEmpty, "3-2 とはっきり言ったのを 3-4 にしない")
        XCTAssertTrue(pairs("これの1", 0, 0).isEmpty)
    }

    func testTooManyDigits() {
        XCTAssertTrue(pairs("99999999999999999999999の1", 0, 0).isEmpty)
    }
}

final class JoinedCallsTests: XCTestCase {
    func testCallsInOrder() {
        XCTAssertEqual(ScoreCallParser.joinedCalls(in: "1-3からの1-4"), [[[1, 3]], [[1, 4]]])
        XCTAssertEqual(ScoreCallParser.joinedCalls(in: "やばい4-7"), [[[4, 7]]])
        XCTAssertEqual(ScoreCallParser.joinedCalls(in: "2-3-3"), [[[2, 3], [3, 3]]])
    }

    func testNotYetScore() {
        for s in ["10", "10の", "4-", "ゼロの1", "18", "20回", ""] {
            XCTAssertTrue(ScoreCallParser.joinedCalls(in: s).isEmpty, s)
        }
    }
}

final class UtteranceEndTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 0)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testWaitsWhileVoiceContinues() throws {
        // 「危ない」の文字が0秒に出て止まり、「6の5」を0.7秒まで言っていた
        let rest = try XCTUnwrap(UtteranceEnd.remainingWait(now: at(0.8), lastText: at(0), lastVoice: at(0.7)))
        XCTAssertEqual(rest, 0.7 + UtteranceEnd.voiceToText - 0.8, accuracy: 0.001)
    }

    func testDoesNotDelayFinishedCall() {
        // 言い終わりから約1秒後に文字が届き、そこから0.5秒待った
        XCTAssertNil(UtteranceEnd.remainingWait(now: at(1.5), lastText: at(1), lastVoice: at(0)))
        XCTAssertNil(UtteranceEnd.remainingWait(now: at(1), lastText: at(0), lastVoice: nil))
    }

    func testGivesUpWhenNoiseGoesOn() throws {
        let rest = try XCTUnwrap(UtteranceEnd.remainingWait(now: at(2.4), lastText: at(0), lastVoice: at(2.4)))
        XCTAssertEqual(rest, 0.1, accuracy: 0.001)
        XCTAssertNil(UtteranceEnd.remainingWait(now: at(UtteranceEnd.maxWait), lastText: at(0), lastVoice: at(2.5)))
    }
}
