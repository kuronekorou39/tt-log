import Foundation
import XCTest
@testable import TTLogCore

/// 3人以上で回すとき（2人の入れ替え・次の2人の決め方）。
final class LineupTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func newLog(_ config: MatchConfig = MatchConfig()) -> SessionLog {
        SessionLog(config: config, startedAt: t0)
    }

    private func win(_ seat: Int, _ log: inout SessionLog) {
        for _ in 0..<11 { log.append(.point(winner: seat), at: t0, source: .tap) }
    }

    /// ゲームを winner（参加者の番号）の勝ちにして、決め方どおりに次へ進む。進んだ先の2人を返す。
    private func playAndRotate(_ winner: Int, _ log: inout SessionLog, _ participants: [Int], _ rotation: Rotation) -> Set<Int> {
        win(log.state.players.firstIndex(of: winner)!, &log)
        if let next = log.nextLineup(participants: participants, rotation: rotation) {
            XCTAssertTrue(log.append(.startNextGameWith(lineup: next), at: t0, source: .tap))
        } else {
            XCTAssertTrue(log.append(.startNextGame, at: t0, source: .tap))
        }
        return Set(log.state.players)
    }

    // MARK: - 2人の入れ替え

    func testNextGameWithNewPlayers() {
        var log = newLog()
        let next = Lineup(players: [0, 2], firstServer: 1, firstLeft: 1)
        XCTAssertFalse(log.append(.startNextGameWith(lineup: next), at: t0, source: .tap), "0-0 では進めない")
        win(0, &log)
        XCTAssertTrue(log.append(.startNextGameWith(lineup: next), at: t0, source: .tap))
        XCTAssertEqual(log.state.gameIndex, 1)
        XCTAssertEqual(log.state.players, [0, 2])
        XCTAssertEqual(log.state.scores, [0, 0])
        XCTAssertEqual(log.state.server, 1)
        XCTAssertEqual(log.state.left, 1)
        XCTAssertNil(log.lastScorer)
        XCTAssertEqual(log.games().map(\.players), [[0, 1], [0, 2]])

        log.undo()
        XCTAssertEqual(log.state.phase, .gameOver(winner: 0))
        XCTAssertEqual(log.state.players, [0, 1])
    }

    func testAlternatesFromTheNewPairsFirstGame() {
        var log = newLog()
        win(0, &log)
        log.append(.startNextGameWith(lineup: Lineup(players: [0, 2], firstServer: 0, firstLeft: 1)), at: t0, source: .tap)
        XCTAssertEqual(log.state.server, 0)
        XCTAssertEqual(log.state.left, 1)
        win(1, &log)
        log.append(.startNextGame, at: t0, source: .tap)
        XCTAssertEqual(log.state.players, [0, 2], "替えなければ同じ2人")
        XCTAssertEqual(log.state.server, 1)
        XCTAssertEqual(log.state.left, 0)
    }

    func testChangePlayersKeepsScore() {
        var log = newLog()
        log.append(.point(winner: 1), at: t0, source: .tap)
        XCTAssertTrue(log.append(.changePlayers(lineup: Lineup(players: [0, 2], firstServer: 0, firstLeft: 0)), at: t0, source: .tap))
        XCTAssertEqual(log.state.scores, [0, 1])
        XCTAssertEqual(log.state.gameIndex, 0)
        XCTAssertEqual(log.state.server, 0)
        XCTAssertEqual(log.games().map(\.players), [[0, 2]])
        XCTAssertEqual(log.games()[0].points.count, 1)
    }

    func testChangePlayersOfFinishedGame() {
        var log = newLog()
        win(1, &log)
        XCTAssertTrue(log.append(.changePlayers(lineup: Lineup(players: [0, 2], firstServer: 0, firstLeft: 0)), at: t0, source: .tap))
        XCTAssertEqual(log.state.phase, .gameOver(winner: 1))
        XCTAssertNil(log.state.server)
        XCTAssertEqual(log.state.gamesWon, [0, 1])
        XCTAssertEqual(log.games().playerStats(count: 3).map(\.gamesWon), [0, 0, 1])
    }

    func testRejectsInvalidLineup() {
        var log = newLog()
        win(0, &log)
        for players in [[0, 0], [0], [0, 1, 2], [-1, 0]] {
            XCTAssertFalse(log.append(.startNextGameWith(lineup: Lineup(players: players, firstServer: 0, firstLeft: 0)), at: t0, source: .tap))
        }
        var match = newLog(MatchConfig(format: .bestOf(3)))
        win(0, &match)
        XCTAssertFalse(match.append(.startNextGameWith(lineup: Lineup(players: [0, 2], firstServer: 0, firstLeft: 0)), at: t0, source: .tap),
                       "ゲームマッチの途中では替えられない")
    }

    func testToggleAffectsOnlyTheCurrentPair() {
        var log = newLog()
        win(0, &log)
        log.append(.startNextGameWith(lineup: Lineup(players: [0, 2], firstServer: 0, firstLeft: 0)), at: t0, source: .tap)
        log.toggleServer()
        log.swapEnds()
        XCTAssertEqual(log.state.server, 1)
        XCTAssertEqual(log.state.left, 1)
        XCTAssertEqual(log.config, MatchConfig(), "前の2人のゲームの左右は変えない")
    }

    func testGamesWonCountsOnlyThisPair() {
        var log = newLog()
        win(0, &log)
        log.append(.startNextGameWith(lineup: Lineup(players: [2, 0], firstServer: 0, firstLeft: 0)), at: t0, source: .tap)
        XCTAssertEqual(log.state.gamesWon, [0, 0])
        win(1, &log)
        XCTAssertEqual(log.state.gamesWon, [0, 1])
        log.append(.startNextGameWith(lineup: Lineup(players: [1, 0], firstServer: 0, firstLeft: 0)), at: t0, source: .tap)
        XCTAssertEqual(log.state.gamesWon, [0, 1], "選手0・1 が逆でも同じ2人として数える")
    }

    func testStatsByParticipant() {
        var log = newLog()
        win(0, &log)
        log.append(.startNextGameWith(lineup: Lineup(players: [2, 0], firstServer: 0, firstLeft: 0)), at: t0, source: .tap)
        win(0, &log)
        let stats = log.games().playerStats(count: 3)
        XCTAssertEqual(stats.map(\.points), [11, 0, 11])
        XCTAssertEqual(stats.map(\.gamesWon), [1, 0, 1])
        XCTAssertEqual(stats.map(\.gamesLost), [1, 1, 0])
        XCTAssertEqual(log.games().pairResults(), [PairResult(players: [0, 1], won: [1, 0]), PairResult(players: [0, 2], won: [0, 1])])
    }

    // MARK: - 立ち位置

    func testLineupKeepsSeatOfStayingPlayer() {
        let log = newLog() // 左が 0、右が 1
        XCTAssertEqual(log.lineup(left: 0, right: 2, forNextGame: true), Lineup(players: [0, 2], firstServer: 1, firstLeft: 0))
        XCTAssertEqual(log.lineup(left: 2, right: 0, forNextGame: true), Lineup(players: [0, 2], firstServer: 1, firstLeft: 1))
        XCTAssertEqual(log.lineup(left: 2, right: 1, forNextGame: false), Lineup(players: [2, 1], firstServer: 0, firstLeft: 0))
        XCTAssertEqual(log.lineup(left: 1, right: 0, forNextGame: false), Lineup(players: [0, 1], firstServer: 0, firstLeft: 1))
        XCTAssertEqual(log.lineup(left: 2, right: 3, forNextGame: true), Lineup(players: [2, 3], firstServer: 1, firstLeft: 0))
    }

    func testStayingPlayerStaysOnTheSameSide() {
        for winner in [0, 1] {
            var log = newLog(MatchConfig(firstLeft: 1)) // 左が 1、右が 0
            win(winner, &log)
            let next = log.nextLineup(participants: [0, 1, 2], rotation: .winnerStays)!
            log.append(.startNextGameWith(lineup: next), at: t0, source: .tap)
            let s = log.state
            XCTAssertEqual(s.players[winner == 1 ? s.left : 1 - s.left], winner)
            XCTAssertEqual(s.players[winner], winner, "番号も変わらない")
        }
    }

    // MARK: - 次の2人

    func testEvenRotationWithThree() {
        var log = newLog()
        var pairs = [Set(log.state.players)]
        for _ in 0..<5 { pairs.append(playAndRotate(log.state.players[0], &log, [0, 1, 2], .even)) }
        XCTAssertEqual(Set(pairs[0..<3]), [[0, 1], [0, 2], [1, 2]], "3ゲームで一回り")
        XCTAssertEqual(Set(pairs[3..<6]), [[0, 1], [0, 2], [1, 2]])
    }

    func testEvenRotationWithFour() {
        var log = newLog()
        var pairs = [Set(log.state.players)]
        for _ in 0..<5 { pairs.append(playAndRotate(log.state.players[1], &log, [0, 1, 2, 3], .even)) }
        XCTAssertEqual(pairs[1], [2, 3], "休んでいた2人が先")
        XCTAssertEqual(Set(pairs).count, 6, "6ゲームで全部の組み合わせ")
    }

    func testWinnerStays() {
        var log = newLog()
        XCTAssertEqual(playAndRotate(1, &log, [0, 1, 2, 3], .winnerStays), [1, 2])
        XCTAssertEqual(playAndRotate(2, &log, [0, 1, 2, 3], .winnerStays), [2, 3])
        XCTAssertEqual(playAndRotate(2, &log, [0, 1, 2, 3], .winnerStays), [2, 0], "長く休んでいる人から")
        XCTAssertEqual(playAndRotate(0, &log, [0, 1, 2, 3], .winnerStays), [0, 1])
    }

    func testRestingPlayersAreSkipped() {
        var log = newLog()
        win(0, &log)
        XCTAssertNil(log.nextLineup(participants: [0, 1], rotation: .even), "2人だけなら替えない")
        XCTAssertNil(log.nextLineup(participants: [0, 1], rotation: .winnerStays))
        XCTAssertEqual(log.nextLineup(participants: [1, 2], rotation: .even).map { Set($0.players) }, [1, 2])
        XCTAssertEqual(log.nextLineup(participants: [1, 2], rotation: .winnerStays).map { Set($0.players) }, [1, 2], "勝った人が休むとき")
        XCTAssertNil(log.nextLineup(participants: [0], rotation: .even))
        XCTAssertNil(log.nextLineup(participants: [0, 1, 2], rotation: .manual))
    }

    // MARK: - 保存と通信

    func testLineupJSONShape() throws {
        // PC のまとめ作成（tools/share/make_share.py）が読む形
        let l = Lineup(players: [0, 2], firstServer: 1, firstLeft: 0)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        XCTAssertEqual(String(decoding: try e.encode(MatchEvent.startNextGameWith(lineup: l)), as: UTF8.self),
                       #"{"startNextGameWith":{"lineup":{"firstLeft":0,"firstServer":1,"players":[0,2]}}}"#)
        XCTAssertEqual(String(decoding: try e.encode(MatchEvent.changePlayers(lineup: l)), as: UTF8.self),
                       #"{"changePlayers":{"lineup":{"firstLeft":0,"firstServer":1,"players":[0,2]}}}"#)
        for event in [MatchEvent.startNextGameWith(lineup: l), .changePlayers(lineup: l)] {
            XCTAssertEqual(try JSONDecoder().decode(MatchEvent.self, from: e.encode(event)), event)
        }
    }

    func testReadsLogsFromBeforeLineups() throws {
        let old = #"{"config":{"format":{"continuous":{}},"firstServer":1,"firstLeft":0,"pointsToWin":11},"startedAt":0,"events":[{"event":{"point":{"winner":1}},"at":5,"source":"tap"}]}"#
        let log = try JSONDecoder().decode(SessionLog.self, from: Data(old.utf8))
        XCTAssertEqual(log.state.scores, [0, 1])
        XCTAssertEqual(log.state.players, [0, 1])
    }

    func testSnapshotNamesTheTwoAtTheTable() {
        var log = newLog()
        win(0, &log)
        log.append(.startNextGameWith(lineup: Lineup(players: [2, 1], firstServer: 0, firstLeft: 0)), at: t0, source: .tap)
        XCTAssertEqual(log.snapshot(sessionId: "S", playerNames: ["A", "B", "C"], now: t0).playerNames, ["C", "B"])
    }
}
