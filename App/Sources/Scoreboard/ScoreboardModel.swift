import Foundation
import Speech
import SwiftData
import TTLogCore

/// スコアボードの中心。いまの記録を持ち、操作を反映して保存し、カメラへ状態を送る。
@MainActor
final class ScoreboardModel: ObservableObject {
    @Published private(set) var session: SessionRecord?
    @Published private(set) var log: SessionLog?
    @Published private(set) var state: MatchState?
    @Published private(set) var players: [PlayerRecord] = []
    /// 「戻す」で取り消した操作（新しい操作をしたら捨てる）。
    @Published private(set) var redoStack: [TimedEvent] = []
    /// 休んでいる人（参加者の番号）。次の2人を決めるときに飛ばす。
    @Published private(set) var resting: Set<Int> = []
    /// 3人以上で回すときの、次の2人の決め方。
    @Published var rotation = Rotation.even

    let server = PeerServer()
    let listener = SpeechListener()
    let tones = TonePlayer()

    var soundEnabled = true
    var callStyle = CallStyle.side { didSet { updateVoiceWords() } }
    /// 「自由に決める」のときの言葉（画面の左、右）。
    var customWords = ("ひだり", "みぎ") { didSet { updateVoiceWords() } }
    /// 声でも受け付ける得点以外の操作（下のボタンの長押しで選ぶ）。
    var voiceOperations: Set<VoiceCommand> = [.nextGame] { didSet { updateVoiceWords() } }

    private var context: ModelContext?

    func attach(_ context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        listener.onCommand = { [weak self] command in self?.handle(command, source: .voice) }
        listener.onRejected = { [weak self] _ in self?.playTone(.rejected) }
        listener.onUnmatched = { [weak self] reading in self?.handleScoreCall(ScoreCallParser.pairs(in: reading)) }
        listener.onInstantScore = { [weak self] pairs in self?.handleScoreCall(pairs, advancesOnly: true) }
        listener.onGarbledScore = { [weak self] reading in
            guard let scores = self?.log?.state.scores else { return nil }
            return self?.handleScoreCall(GarbledScore.pairs(in: reading, scores: scores), advancesOnly: true)
        }
        listener.onUnresolvedScore = { [weak self] in
            if self?.log != nil { self?.playTone(.rejected) }
        }
        server.onClipReport = { ClipReportStore.shared.add($0) }
        server.start()
        resumeOrSplit()
    }

    /// 終わっていない記録を引き継ぐ。日付が変わっていたら区切る（押し忘れ対策）。
    func resumeOrSplit() {
        guard let context else { return }
        let open = (try? context.fetch(FetchDescriptor<SessionRecord>(
            predicate: #Predicate { $0.endedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        ))) ?? []
        for s in open {
            if session == nil, Calendar.current.isDateInToday(s.startedAt) {
                load(s)
            } else if s.id != session?.id {
                s.endedAt = s.log.events.last?.at ?? s.startedAt
            }
        }
        if let s = session, !Calendar.current.isDateInToday(s.startedAt) {
            end()
        }
        try? context.save()
        refresh()
    }

    func start(players: [PlayerRecord], config: MatchConfig) {
        guard let context, players.count >= 2 else { return }
        if session != nil { end() }
        let record = SessionRecord(players: players, log: SessionLog(config: config, startedAt: Date()))
        context.insert(record)
        try? context.save()
        load(record)
        playTone(.nextGame)
    }

    /// 記録を終える。終えた記録を返す（結果の画面を出すため）。
    @discardableResult
    func end() -> SessionRecord? {
        guard let session else { return nil }
        session.endedAt = Date()
        try? context?.save()
        self.session = nil
        log = nil
        state = nil
        players = []
        setResting([])
        refresh()
        return session
    }

    func handle(_ command: VoiceCommand, source: InputSource) {
        guard var log else { return }
        let now = Date()
        switch command {
        case .point(let p):
            guard log.append(.point(winner: p), at: now, source: source) else {
                playTone(.rejected)
                return
            }
            playTone(log.state.phase == .playing ? .point : .gameOver)
        case .undo:
            guard let undone = log.popLast() else { return }
            redoStack.append(undone)
            playTone(.undo)
            commit(log, keepRedo: true)
            return
        case .redo:
            redo()
            return
        case .nextGame:
            let next = suggestedLineup.map { MatchEvent.startNextGameWith(lineup: $0) } ?? .startNextGame
            guard log.append(next, at: now, source: source) else {
                playTone(.rejected)
                return
            }
            playTone(.nextGame)
        case .swapEnds:
            swapEnds()
            return
        case .resetGame:
            guard log.append(.resetGame, at: now, source: source) else {
                playTone(.rejected)
                return
            }
            playTone(.undo)
        }
        commit(log)
    }

    /// 「戻す」で取り消した操作をやり直す。
    func redo() {
        guard var log, let event = redoStack.last else { return }
        guard log.redo(event) else {
            redoStack.removeAll()
            playTone(.rejected)
            return
        }
        redoStack.removeLast()
        playTone(.redo)
        commit(log, keepRedo: true)
    }

    /// いまのサーバーを入れ替える。
    func toggleServer() {
        guard var log, log.state.phase == .playing else { return }
        log.toggleServer()
        playTone(.confirm)
        commit(log, keepRedo: true)
    }

    /// 画面の左右（立ち位置）を入れ替える。
    func swapEnds() {
        guard var log else { return }
        log.swapEnds()
        playTone(.confirm)
        commit(log, keepRedo: true)
    }

    // MARK: - 3人以上で回す

    /// 参加者全員の名前。
    var roster: [String] { session?.playerNames ?? [] }

    /// 出られる人（参加者の番号）。
    var activePlayers: [Int] { roster.indices.filter { !resting.contains($0) } }

    /// ゲームマッチは同じ2人で数えるので、途中で替えられない。
    var canChangePlayers: Bool { log?.config.format == .continuous }

    /// 次のゲームで替わる2人。替わらないなら nil。
    var suggestedLineup: Lineup? { log?.nextLineup(participants: activePlayers, rotation: rotation) }

    /// 台に立つ2人を、画面の左右で決める。
    /// - Parameter forNextGame: 次のゲームを始めるか。false なら、いま出ているゲームの2人を直す。
    func changePlayers(left: Int, right: Int, forNextGame: Bool) {
        guard var log, let state else { return }
        // 画面を開いている間に声で次のゲームへ進んでいたら、そのゲームの2人を替える
        let startsNext = forNextGame && !(state.phase == .playing && state.scores == [0, 0])
        if !startsNext, state.players[state.left] == left, state.players[1 - state.left] == right { return }
        let lineup = log.lineup(left: left, right: right, forNextGame: startsNext)
        let event: MatchEvent = startsNext ? .startNextGameWith(lineup: lineup) : .changePlayers(lineup: lineup)
        guard log.append(event, at: Date(), source: .tap) else {
            playTone(.rejected)
            return
        }
        playTone(startsNext ? .nextGame : .confirm)
        commit(log)
    }

    /// 途中から来た人を参加者に加える。
    func addPlayer(_ player: PlayerRecord) {
        guard let session, !session.playerIDs.contains(player.id) else { return }
        session.playerIDs.append(player.id)
        session.playerNames.append(player.name)
        players.append(player)
        try? context?.save()
    }

    func setResting(_ player: Int, _ isResting: Bool) {
        setResting(isResting ? resting.union([player]) : resting.subtracting([player]))
    }

    private static let restingKey = "lineup.resting"

    /// 休んでいる人は、アプリを開き直しても残るよう記録の ID と一緒に覚える。
    private func setResting(_ players: Set<Int>) {
        resting = players
        let stored = session.map { ["session": $0.id.uuidString, "players": players.sorted()] as [String: Any] }
        UserDefaults.standard.set(stored, forKey: Self.restingKey)
    }

    private func loadResting(_ record: SessionRecord) {
        let stored = UserDefaults.standard.dictionary(forKey: Self.restingKey)
        let isSame = stored?["session"] as? String == record.id.uuidString
        resting = isSame ? Set(stored?["players"] as? [Int] ?? []) : []
    }

    // MARK: -

    /// 口で言ったスコア（「ななきゅう」など）を反映する。受け付けたら説明を返す。
    /// - Parameter advancesOnly: 点が進むときだけ受け付ける（いまのスコアの確認では鳴らさない）。
    private func handleScoreCall(_ pairs: Set<[Int]>, advancesOnly: Bool = false) -> String? {
        guard var log, !pairs.isEmpty else { return nil }
        // 決められないときは鳴らさない（他の候補で決まるかもしれない。最後に listener が知らせる）
        guard let resolution = ScoreCallResolver.resolve(pairs: pairs, log: log, allowsUndo: voiceOperations.contains(.undo)) else { return nil }
        if advancesOnly {
            guard case .points = resolution else { return nil }
        }
        let now = Date()
        switch resolution {
        case .confirm:
            playTone(.confirm)
            return "スコア確認"
        case .undo:
            handle(.undo, source: .voice)
            return "スコアから取り消し"
        case .points(let p, let count):
            for _ in 0..<count { log.append(.point(winner: p), at: now, source: .voice) }
            playTone(log.state.phase == .playing ? .point : .gameOver)
            commit(log)
            let s = log.state.scores
            return "スコア \(s[0])-\(s[1])（\(name(p)) +\(count)）"
        }
    }

    /// 選手の呼び方の札（パネルの上の帯）。記録していないときは空。
    var callTags: [CallTag] {
        guard let state else { return [] }
        return [0, 1].map { callStyle.tag(for: $0, left: state.left, customWords: customWords) }
    }

    /// 画面に出す名前（いま台にいる選手0 / 1）。
    func name(_ player: Int) -> String {
        let index = state?.players[player] ?? player
        if roster.indices.contains(index) { return roster[index] }
        return player == 0 ? "A" : "B"
    }

    // MARK: -

    private func load(_ record: SessionRecord) {
        session = record
        let ids = record.playerIDs
        let all = (try? context?.fetch(FetchDescriptor<PlayerRecord>())) ?? []
        players = ids.compactMap { id in all.first { $0.id == id } }
        loadResting(record)
        commit(record.log, save: false)
    }

    private func commit(_ newLog: SessionLog, save: Bool = true, keepRedo: Bool = false) {
        if !keepRedo { redoStack.removeAll() }
        log = newLog
        state = newLog.state
        session?.log = newLog
        if save { try? context?.save() }
        refresh()
    }

    /// 音声の言葉とカメラへの送信を、いまの状態に合わせる。
    private func refresh() {
        updateVoiceWords()
        if let session, let log {
            server.broadcast(log.snapshot(sessionId: session.id.uuidString, playerNames: session.playerNames, now: Date()))
        } else {
            server.broadcast(.idle(sentAt: Date().epochMilliseconds))
        }
    }

    private func updateVoiceWords() {
        // 呼び方の言葉（左右・色）と選手の呼び名を、いつでも両方受け付ける
        // （練習で、呼び名のモードにしていないのに名前で呼んで反応しないことが続いたため）
        let left = state?.left ?? 0
        let words: [[String]] = [0, 1].map { p in
            let index = state?.players[p] ?? p
            return [callStyle.tag(for: p, left: left, customWords: customWords).word]
                + (index < players.count ? [players[index].callName] : [])
        }
        listener.matcher = VoiceCommandMatcher(playerWords: words, operations: voiceOperations)
        listener.contextualStrings = SpeechListener.hints(callNames: words.flatMap { $0 })
        listener.wordsSummary = zip(["A", "B"], words)
            .map { label, list in label + ":" + list.filter { !$0.isEmpty }.joined(separator: "/") }
            .joined(separator: " ")
    }

    private func playTone(_ kind: TonePlayer.Kind) {
        if soundEnabled { tones.play(kind) }
    }
}
