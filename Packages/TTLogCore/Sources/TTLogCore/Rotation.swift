/// 3人以上で回すときの、次の2人の決め方。
public enum Rotation: String, Codable, CaseIterable, Sendable {
    /// どの組み合わせも同じ回数になるように回す。
    case even
    /// 勝った人が残り、いちばん長く休んでいる人が入る。
    case winnerStays
    /// 自動では替えない。
    case manual
}

public extension SessionLog {
    /// 画面の左右に立つ2人から始め方を作る。
    ///
    /// 続けて出る人は選手0 / 1 の番号を変えない（色や呼び方が途中で変わらないように）。
    /// - Parameters:
    ///   - left: 画面の左に立つ人（参加者の番号）。
    ///   - right: 画面の右に立つ人（参加者の番号）。
    ///   - forNextGame: 次のゲームなら、最初のサーブをいまのゲームと逆にする。いまのゲームを直すなら変えない。
    func lineup(left: Int, right: Int, forNextGame: Bool) -> Lineup {
        let s = state
        let leftSeat = s.players.firstIndex(of: left)
            ?? s.players.firstIndex(of: right).map { 1 - $0 }
            ?? s.left
        var players = [right, right]
        players[leftSeat] = left
        return Lineup(players: players,
                      firstServer: forNextGame ? 1 - s.gameFirstServer : s.gameFirstServer,
                      firstLeft: leftSeat)
    }

    /// 次のゲームの2人。いまの2人のままなら nil（ふつうの「次のゲーム」でよい）。
    /// 続けて出る人は、いまの側に残る。
    /// - Parameter participants: 出られる人（参加者の番号）。
    func nextLineup(participants: [Int], rotation: Rotation) -> Lineup? {
        guard participants.count >= 2, config.format == .continuous else { return nil }
        let s = state
        let pair: [Int]
        switch rotation {
        case .manual: return nil
        case .even: pair = leastPlayedPair(participants)
        case .winnerStays: pair = winnerAndLongestWaiting(participants)
        }
        guard Set(pair) != Set(s.players) else { return nil }
        let currentLeft = s.players[s.left]
        let currentRight = s.players[1 - s.left]
        if pair[0] == currentRight || pair[1] == currentLeft {
            return lineup(left: pair[1], right: pair[0], forNextGame: true)
        }
        return lineup(left: pair[0], right: pair[1], forNextGame: true)
    }

    /// 対戦がいちばん少ない組。同じなら、2人の出た回数が少ない組、長く休んでいる組の順に選ぶ。
    private func leastPlayedPair(_ participants: [Int]) -> [Int] {
        let played = playedPairs()
        var best = Array(participants.prefix(2))
        var bestKey: [Int]?
        for (i, a) in participants.enumerated() {
            for b in participants.dropFirst(i + 1) {
                let key = [played.filter { Set($0) == [a, b] }.count,
                           played.filter { $0.contains(a) }.count + played.filter { $0.contains(b) }.count,
                           lastPlayed(a, in: played) + lastPlayed(b, in: played)]
                if bestKey.map({ key.lexicographicallyPrecedes($0) }) ?? true {
                    best = [a, b]
                    bestKey = key
                }
            }
        }
        return best
    }

    private func winnerAndLongestWaiting(_ participants: [Int]) -> [Int] {
        let s = state
        let played = playedPairs()
        // 途中で切り上げたゲームは、勝っていた方を残す（同点なら選手0）
        let winner = s.players[s.scores[1] > s.scores[0] ? 1 : 0]
        let loser = s.players[s.scores[1] > s.scores[0] ? 0 : 1]
        // 負けた人は、ほかに入れる人がいないときだけ続ける
        let waiting = participants.filter { $0 != winner && $0 != loser }
            .enumerated()
            .sorted { (lastPlayed($0.element, in: played), $0.offset) < (lastPlayed($1.element, in: played), $1.offset) }
            .map(\.element)
        let order = [winner].filter(participants.contains) + waiting + [loser].filter(participants.contains)
        return Array(order.prefix(2))
    }

    /// 得点の入ったゲームの2人を、古い順に。
    private func playedPairs() -> [[Int]] {
        games().filter { !$0.points.isEmpty }.map(\.players)
    }

    /// 最後に出たのは何番目のゲームか。まだなら -1。
    private func lastPlayed(_ player: Int, in played: [[Int]]) -> Int {
        played.lastIndex { $0.contains(player) } ?? -1
    }
}
