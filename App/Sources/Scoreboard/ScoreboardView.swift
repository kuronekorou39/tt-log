import Speech
import SwiftData
import SwiftUI
import TTLogCore
import UIKit

/// スコアボード（iPad を台の横に置く想定）。
///
/// 画面の左右 = 台の側から画面を見たときの2人の立ち位置。エンドチェンジのたびに入れ替わる。
struct ScoreboardView: View {
    let onChangeRole: () -> Void
    /// 見本（起動引数 `-demo`）で、はじめから開いておく画面。
    var demoSheet: Sheet?

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = ScoreboardModel()

    @State private var sheet: Sheet?
    @State private var showEndConfirm = false

    @AppStorage(ScoreboardTheme.storageKey) private var themeRaw = ScoreboardTheme.simple.rawValue
    @AppStorage("sound.enabled") private var soundEnabled = true
    @AppStorage("sound.volume") private var volume = 0.3
    @AppStorage(CallStyle.storageKey) private var callStyle = CallStyle.side.rawValue
    @AppStorage("voice.leftWord") private var leftWord = "ひだり"
    @AppStorage("voice.rightWord") private var rightWord = "みぎ"
    @AppStorage("voice.deadTime") private var deadTime = 1.5
    @AppStorage("voice.silenceMs") private var silenceMs = 600
    @AppStorage("voice.instant") private var instantMode = true
    @AppStorage("voice.recordsAudio") private var recordsAudio = true
    @AppStorage("voice.taskHint") private var taskHint = SFSpeechRecognitionTaskHint.confirmation.rawValue
    @AppStorage(MicMode.storageKey) private var micMode = MicMode.standard.rawValue
    @AppStorage(MicPick.storageKey) private var micPick = MicPick.both.rawValue
    /// 声でも受け付ける得点以外の操作（キーをカンマ区切り）。誤反応しやすいので既定は「次のゲーム」だけ。
    @AppStorage("voice.operations") private var voiceOperationsRaw = "nextGame"
    @AppStorage(Rotation.storageKey) private var rotation = Rotation.even

    enum Sheet: Identifiable {
        case newSession, players, history, settings, design
        /// 台に立つ2人を替える。
        case lineup
        /// いまの記録の録画の一覧（撮れているかの確認）。
        case clips
        /// 記録を終えた直後の結果。
        case result(SessionRecord)

        var id: String {
            switch self {
            case .newSession: return "newSession"
            case .players: return "players"
            case .history: return "history"
            case .settings: return "settings"
            case .design: return "design"
            case .lineup: return "lineup"
            case .clips: return "clips"
            case .result(let record): return "result-\(record.id)"
            }
        }
    }

    private var theme: ScoreboardTheme { ScoreboardTheme(rawValue: themeRaw) ?? .simple }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 1000 || proxy.size.height < 500
            VStack(spacing: 0) {
                topBar(compact: compact)
                Divider()
                if let state = model.state {
                    // ゲーム終了でも画面は覆わない（最後の点が間違いで「戻す」こともあるため）。
                    // 勝った側のパネルに帯と紙吹雪を出し、次のゲームは下のボタンか声で始める。
                    ScoreboardDisplay(theme: theme, state: state,
                                      playerNames: [model.name(0), model.name(1)],
                                      lastScorer: model.log?.lastScorer,
                                      callTags: model.callTags,
                                      onPoint: { player in model.handle(.point(player: player), source: .tap) },
                                      onUndo: { model.handle(.undo, source: .tap) })
                        .overlay(alignment: .top) {
                            HeardBanner(listener: model.listener,
                                        height: max(44, min(96, proxy.size.height * 0.13)))
                                .padding(.top, 6)
                        }
                    Divider()
                    if compact {
                        bottomBar(state, compact: true).labelStyle(.iconOnly)
                    } else {
                        bottomBar(state, compact: false)
                    }
                } else {
                    idleView
                }
            }
            .background(theme.background)
            .foregroundStyle(theme.foreground)
        }
        .preferredColorScheme(theme.colorScheme)
        .sheet(item: $sheet) { s in
            switch s {
            case .newSession: NewSessionView { players, config in model.start(players: players, config: config) }
            case .players: NavigationStack { PlayersView() }
            case .lineup: LineupSheet(model: model)
            case .history: NavigationStack { HistoryView() }
            case .result(let record):
                NavigationStack {
                    SessionDetailView(session: record)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("閉じる") { sheet = nil }
                            }
                        }
                }
            case .settings: ScoreboardSettingsView(listener: model.listener, onChangeRole: onChangeRole)
            case .clips:
                if let session = model.session, let log = model.log {
                    ClipReportSheet(sessionId: session.id.uuidString,
                                    games: log.games().filter { !$0.points.isEmpty })
                }
            case .design:
                ScoreboardDesignSheet(state: model.state,
                                      playerNames: model.state == nil ? ["プレーヤー A", "プレーヤー B"] : [model.name(0), model.name(1)],
                                      lastScorer: model.log?.lastScorer,
                                      callTags: model.callTags)
            }
        }
        // iPad ではメニューから出す confirmationDialog が出ないことがあるので alert にする
        .alert("記録を終えますか？", isPresented: $showEndConfirm) {
            Button("終える", role: .destructive) { endAndShowResult() }
            Button("キャンセル", role: .cancel) {}
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            model.attach(context)
            applySettings()
            if let demoSheet { sheet = demoSheet }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.resumeOrSplit() }
        }
        .onChange(of: settingsKey) { applySettings() }
    }

    // MARK: - 上の帯

    private func topBar(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 14) {
            if let state = model.state {
                Text("第\(state.gameIndex + 1)ゲーム")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if state.phase != .playing {
                    Text(gameOverHint(state))
                        .font(.headline)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let next = model.suggestedLineup {
                        Text("次 \(model.roster[next.players[next.firstLeft]]) - \(model.roster[next.players[1 - next.firstLeft]])")
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                } else if state.switchedEndsMidGame, max(state.scores[0], state.scores[1]) == 5 {
                    Text("エンドチェンジ")
                        .font(.headline)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else {
                Text("TTLog").font(.headline)
            }
            Spacer()
            Button { if model.session != nil { sheet = .clips } } label: {
                CameraBadge(server: model.server, playing: model.state?.phase == .playing, compact: compact)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("録画の確認")
            MicButton(listener: model.listener)
            Button { sheet = .design } label: {
                Image(systemName: "paintpalette")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("スコアボードのデザイン")
            .accessibilityValue(theme.title)
            Menu {
                Button { sheet = .newSession } label: { Label("新しい記録", systemImage: "plus") }
                Button { sheet = .players } label: { Label("選手", systemImage: "person.2") }
                Button { sheet = .history } label: { Label("履歴", systemImage: "clock") }
                Button { sheet = .design } label: { Label("デザイン", systemImage: "paintpalette") }
                Button { sheet = .settings } label: { Label("設定", systemImage: "gearshape") }
                if model.state != nil {
                    Divider()
                    if model.canChangePlayers {
                        Button { sheet = .lineup } label: { Label("選手交代", systemImage: "arrow.triangle.swap") }
                    }
                    Button(role: .destructive) {
                        // メニューが閉じきってから出す（閉じる途中だと出ない）
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showEndConfirm = true }
                    } label: { Label("記録を終える", systemImage: "stop.circle") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("メニュー")
        }
        .padding(.horizontal)
        .padding(.vertical, compact ? 0 : 4)
    }

    // MARK: - 下の帯

    private func bottomBar(_ state: MatchState, compact: Bool) -> some View {
        // 押し間違えないよう、ボタンの間は広めにあける
        HStack(spacing: compact ? 20 : 40) {
            barButton("Undo", "arrow.uturn.backward", voice: .undo) { model.handle(.undo, source: .tap) }
                .disabled(model.log?.events.isEmpty ?? true)
            barButton("Redo", "arrow.uturn.forward", voice: .redo) { model.redo() }
                .disabled(model.redoStack.isEmpty)
            Spacer(minLength: 0)
            if state.phase == .playing {
                barButton("サーブ交代", "circle.lefthalf.filled", voice: nil) { model.toggleServer() }
            }
            if case .matchOver = state.phase {
                Button {
                    showEndConfirm = true
                } label: {
                    Label("記録を終える", systemImage: "flag.checkered").font(.body.bold())
                }
                .buttonStyle(.borderedProminent)
            } else if case .gameOver = state.phase {
                Button {
                    model.handle(.nextGame, source: .tap)
                } label: {
                    barLabel("次のゲーム", "forward.fill", voice: .nextGame).font(.body.bold())
                }
                .buttonStyle(.borderedProminent)
                .contextMenu { voiceToggle(.nextGame) }
            } else {
                // 途中で切り上げて次へ（0-0 のままでは進めない）
                barButton("次のゲーム", "forward.fill", voice: .nextGame) { model.handle(.nextGame, source: .tap) }
                    .disabled(state.scores == [0, 0])
            }
            if model.roster.count > 2 {
                barButton("選手交代", "arrow.triangle.swap", voice: nil) { sheet = .lineup }
            }
            barButton("入れ替え", "arrow.left.arrow.right", voice: .swapEnds) { model.swapEnds() }
            barButton("リセット", "arrow.counterclockwise", voice: .resetGame) { model.handle(.resetGame, source: .tap) }
                .disabled(state.scores == [0, 0])
            Spacer(minLength: 0)
            PartialTextView(listener: model.listener)
                .font(compact ? .caption : .body)
                .frame(maxWidth: compact ? 160 : 240)
                .layoutPriority(-1)
        }
        .padding(.horizontal)
        .padding(.vertical, compact ? 2 : 4)
    }

    /// 下の帯の控えめなボタン（スコアより目立たせない）。長押しで、声でも操作するかを切り替える。
    private func barButton(_ title: String, _ icon: String, voice: VoiceCommand?,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            barLabel(title, icon, voice: voice)
                .font(.callout)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .tint(Color.secondary)
        .accessibilityLabel(title)
        .contextMenu { if let voice { voiceToggle(voice) } }
    }

    /// 声でも操作できるボタンには、マイクの印を付ける。
    private func barLabel(_ title: String, _ icon: String, voice: VoiceCommand?) -> some View {
        HStack(spacing: 4) {
            Label(title, systemImage: icon)
            if let voice, voiceOperations.contains(voice) {
                Image(systemName: "mic.fill").font(.caption2)
            }
        }
    }

    private func voiceToggle(_ command: VoiceCommand) -> some View {
        let on = voiceOperations.contains(command)
        return Button {
            var set = voiceOperations
            if on { set.remove(command) } else { set.insert(command) }
            voiceOperationsRaw = set.compactMap(\.key).sorted().joined(separator: ",")
        } label: {
            Label(on ? "声では操作しない" : "声でも操作する", systemImage: on ? "mic.slash" : "mic")
        }
    }

    private var voiceOperations: Set<VoiceCommand> {
        Set(voiceOperationsRaw.split(separator: ",").compactMap { VoiceCommand(key: String($0)) })
    }

    private var idleView: some View {
        VStack(spacing: 20) {
            Spacer()
            Button {
                sheet = .newSession
            } label: {
                Label("記録を始める", systemImage: "play.fill")
                    .font(.largeTitle.bold())
                    .padding(.horizontal, 30)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            HStack(spacing: 16) {
                Button("選手") { sheet = .players }
                Button("履歴") { sheet = .history }
                Button("設定") { sheet = .settings }
            }
            .buttonStyle(.bordered)
            Spacer()
            ConnectionHelp(server: model.server)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private func gameOverHint(_ state: MatchState) -> String {
        switch state.phase {
        case .playing: return ""
        case .gameOver(let w): return "\(model.name(w)) 勝ち"
        case .matchOver(let w): return "\(model.name(w)) 試合の勝ち"
        }
    }

    private func endAndShowResult() {
        guard let record = model.end() else { return }
        // 確認の表示が閉じきってから結果を出す
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sheet = .result(record) }
    }

    // MARK: - 設定の反映

    private var settingsKey: [String] {
        [String(soundEnabled), String(volume), callStyle, leftWord, rightWord, String(deadTime),
         String(silenceMs), String(instantMode), String(recordsAudio), String(taskHint), micMode, micPick, voiceOperationsRaw, rotation.rawValue]
    }

    private func applySettings() {
        model.soundEnabled = soundEnabled
        model.tones.volume = Float(volume)
        model.callStyle = CallStyle(rawValue: callStyle) ?? .side
        model.customWords = (leftWord, rightWord)
        model.voiceOperations = voiceOperations
        model.rotation = rotation
        model.listener.gate.deadTime = deadTime
        model.listener.silenceInterval = .milliseconds(silenceMs)
        model.listener.instantMode = instantMode
        model.listener.recordsAudio = recordsAudio
        model.listener.taskHint = SFSpeechRecognitionTaskHint(rawValue: taskHint) ?? .confirmation
        model.listener.micMode = MicMode(rawValue: micMode) ?? .standard
        model.listener.micPick = MicPick(rawValue: micPick) ?? .both
    }
}

// モデルの中のオブジェクトの変化は、モデル経由では画面に伝わらないので、直接見る部品に分ける。

/// カメラが本当に録画しているか。ゲーム中に撮れていなければ目立たせる。
private struct CameraBadge: View {
    @ObservedObject var server: PeerServer
    let playing: Bool
    let compact: Bool

    /// カメラの知らせがこれだけ途絶えたら、様子が分からないとみなす（カメラは2秒ごとに送る）。
    private static let staleSeconds = 8.0
    /// ゲームが始まってから録画が始まるまでの猶予。この間は警告を出さない。
    private static let startGraceSeconds = 6.0

    @State private var playingSince: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            badge(now: context.date)
        }
        .onAppear { playingSince = playing ? Date() : nil }
        .onChange(of: playing) { _, now in playingSince = now ? Date() : nil }
    }

    private func shouldWarn(_ now: Date) -> Bool {
        guard playing, let since = playingSince else { return false }
        return now.timeIntervalSince(since) > Self.startGraceSeconds
    }

    @ViewBuilder private func badge(now: Date) -> some View {
        if server.cameraNames.isEmpty {
            label("カメラなし", "video.slash", .secondary)
        } else if let info = server.cameraStatus,
                  now.timeIntervalSince(info.receivedAt) < Self.staleSeconds {
            if info.status.recording {
                let seconds = (info.status.clipSeconds ?? 0) + now.timeIntervalSince(info.receivedAt)
                label("録画 " + Self.clock(seconds), "record.circle", .red)
            } else if shouldWarn(now) {
                warning("録画していません")
            } else {
                label("カメラ待機", "video", .secondary)
            }
        } else if shouldWarn(now) {
            warning("カメラの様子が不明")
        } else {
            label("カメラ", "video", .secondary)
        }
    }

    private func label(_ title: String, _ icon: String, _ color: Color) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(CompactAwareLabelStyle(compact: compact))
            .font(.callout.monospacedDigit())
            .foregroundStyle(color)
    }

    /// 撮れていないことは、狭い画面でも文字で出す。
    private func warning(_ title: String) -> some View {
        Label(title, systemImage: "exclamationmark.triangle.fill")
            .font(.callout.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.orange))
    }

    private static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct CompactAwareLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            Label(configuration)
        }
    }
}

private struct MicButton: View {
    @ObservedObject var listener: SpeechListener

    var body: some View {
        Button {
            if listener.isListening {
                listener.stop()
            } else {
                Task { await listener.start() }
            }
        } label: {
            Label(listener.isListening ? "声 ON" : "声 OFF",
                  systemImage: listener.isListening ? "mic.fill" : "mic.slash")
        }
        .buttonStyle(.bordered)
        .tint(listener.isListening ? .green : .secondary)
    }
}

private struct PartialTextView: View {
    @ObservedObject var listener: SpeechListener

    var body: some View {
        if !listener.partialText.isEmpty {
            Text("聞き取り中: \(listener.partialText)")
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if !listener.statusMessage.isEmpty, listener.isListening == false {
            Text(listener.statusMessage)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct ConnectionHelp: View {
    @ObservedObject var server: PeerServer

    var body: some View {
        let ips = NetworkInfo.localIPv4Addresses()
        VStack(spacing: 4) {
            Text("カメラ: \(server.statusMessage)")
            if !ips.isEmpty {
                Text("IP アドレス: \(ips.joined(separator: " / "))")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}
