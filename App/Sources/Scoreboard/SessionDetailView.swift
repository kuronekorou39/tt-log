import Charts
import SwiftUI
import TTLogCore

/// 1回の記録の結果。ゲームごとのスコア推移・得点の一覧・サーブ別の得点と、共有。
struct SessionDetailView: View {
    let session: SessionRecord

    @State private var shareImage: Image?
    @ObservedObject private var clips = ClipReportStore.shared

    private var log: SessionLog { session.log }
    /// 参加者全員の名前。
    private var names: [String] { session.playerNames }

    var body: some View {
        let log = self.log
        let games = log.games().filter { !$0.points.isEmpty }
        List {
            Section {
                ResultHeader(session: session, log: log, names: names)
            }
            if session.endedAt != nil, !games.isEmpty {
                PCSendSection(sessionId: session.id.uuidString, asksCameraSide: false) { _ in
                    try PCSendJob.scoreboard(session: session)
                }
            }
            if !games.isEmpty {
                Section("内訳") {
                    StatsTable(stats: games.playerStats(count: names.count), names: names)
                }
                if names.count > 2 {
                    Section("対戦") {
                        ForEach(games.pairResults(), id: \.players) { pair in
                            HStack(spacing: 12) {
                                Text(names[pair.players[0]]).frame(maxWidth: .infinity, alignment: .trailing)
                                Text("\(pair.won[0]) - \(pair.won[1])").bold().monospacedDigit()
                                Text(names[pair.players[1]]).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .lineLimit(1)
                        }
                    }
                }
            }
            // カメラをつないで撮った記録だけ、録画の一覧を出す
            if !clips.reports(for: session.id.uuidString).isEmpty {
                Section("録画") {
                    ClipReportRows(sessionId: session.id.uuidString, games: games)
                }
            }
            ForEach(games, id: \.index) { game in
                Section {
                    GameDetail(game: game, names: game.names(names))
                } header: {
                    Text(gameTitle(game))
                }
            }
            if games.isEmpty {
                Text("まだ得点がありません").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("結果")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let shareImage {
                    ShareLink(item: shareImage, preview: SharePreview("卓球の結果", image: shareImage)) {
                        Label("画像で送る", systemImage: "photo")
                    }
                }
                ShareLink(item: ResultText.make(session: session, log: log, names: names)) {
                    Label("文字で送る", systemImage: "text.alignleft")
                }
            }
        }
        .task { renderShareImage() }
        .pcPairSheet()
    }

    private func gameTitle(_ game: GameTimeline) -> String {
        var parts = ["第\(game.index + 1)ゲーム"]
        let pair = game.names(names)
        if let last = game.points.last?.scores {
            let score = "\(last[0]) - \(last[1])"
            parts.append(names.count > 2 ? "\(pair[0]) \(score) \(pair[1])" : score)
        }
        if let w = game.winner {
            parts.append("\(pair[w]) 勝ち")
        } else {
            parts.append("途中")
        }
        if let end = game.endedAt ?? game.points.last?.at {
            parts.append(ResultText.duration(end.timeIntervalSince(game.startedAt)))
        }
        return parts.joined(separator: "　")
    }

    @MainActor
    private func renderShareImage() {
        let renderer = ImageRenderer(content: ResultCard(session: session, log: log, names: names))
        renderer.scale = 2
        if let ui = renderer.uiImage { shareImage = Image(uiImage: ui) }
    }
}

// MARK: - 部品

private struct ResultHeader: View {
    let session: SessionRecord
    let log: SessionLog
    let names: [String]

    var body: some View {
        let won = log.state.gamesWon
        VStack(alignment: .leading, spacing: 6) {
            Text(session.startedAt, format: .dateTime.year().month().day().weekday().hour().minute())
                .foregroundStyle(.secondary)
            if names.count > 2 {
                Standings(log: log, names: names).font(.title2)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(names[0]).font(.title.bold()).lineLimit(1)
                    Text("\(won[0]) - \(won[1])").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(names[1]).font(.title.bold()).lineLimit(1)
                }
            }
            Text(log.config.format.title + (session.endedAt == nil ? "　記録中" : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// 3人以上のときの、それぞれの勝ち負け。
private struct Standings: View {
    let log: SessionLog
    let names: [String]

    var body: some View {
        let stats = log.games().playerStats(count: names.count)
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                GridRow {
                    Text(name).bold().lineLimit(1)
                    Text("\(stats[i].gamesWon)勝\(stats[i].gamesLost)敗").monospacedDigit()
                }
            }
        }
    }
}

private struct StatsTable: View {
    let stats: [PlayerStats]
    let names: [String]

    /// 4人からは横に収まらないので、割合を次の行に送って間を詰める。
    private var isNarrow: Bool { names.count > 3 }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: isNarrow ? 12 : 24, verticalSpacing: 8) {
            GridRow {
                Text("")
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(name).bold().lineLimit(1)
                }
            }
            Divider()
            row("得点") { "\(stats[$0].points)" }
            row("自分のサーブで取った点") { ratio(stats[$0].servePointsWon, stats[$0].servePointsPlayed) }
            row("相手のサーブで取った点") { ratio(stats[$0].receivePointsWon, stats[$0].receivePointsPlayed) }
            row("最大連続得点") { "\(stats[$0].longestRun)" }
        }
        .monospacedDigit()
    }

    private func row(_ title: String, _ value: @escaping (Int) -> String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(names.indices, id: \.self) { Text(value($0)) }
        }
    }

    private func ratio(_ won: Int, _ played: Int) -> String {
        guard played > 0 else { return "-" }
        let percent = Int((Double(won) / Double(played) * 100).rounded())
        return isNarrow ? "\(won) / \(played)\n\(percent)%" : "\(won) / \(played)（\(percent)%）"
    }
}

/// 1ゲームのスコア推移のグラフと、得点の一覧。
private struct GameDetail: View {
    let game: GameTimeline
    let names: [String]

    @State private var showPoints = false

    private static let colors: [Color] = [.blue, .orange]

    var body: some View {
        Chart {
            ForEach(Array(game.points.enumerated()), id: \.offset) { i, point in
                ForEach(0..<2, id: \.self) { p in
                    LineMark(x: .value("点", i + 1), y: .value("得点", point.scores[p]))
                        .foregroundStyle(by: .value("選手", names[p]))
                        .interpolationMethod(.stepEnd)
                }
            }
        }
        .chartForegroundStyleScale(domain: names, range: Self.colors)
        .chartXAxisLabel("何点目")
        .frame(height: 160)
        .padding(.vertical, 4)

        DisclosureGroup("得点の一覧（\(game.points.count)点）", isExpanded: $showPoints) {
            ForEach(Array(game.points.enumerated()), id: \.offset) { i, point in
                HStack(spacing: 12) {
                    Text("\(i + 1)").foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                    Text("\(point.scores[0]) - \(point.scores[1])").bold()
                    Text(names[point.winner])
                        .foregroundStyle(Self.colors[point.winner])
                        .lineLimit(1)
                    Spacer()
                    Text("サーブ \(names[point.server])").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: point.source == .voice ? "mic" : "hand.tap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(point.source == .voice ? "声" : "タップ")
                    Text(point.at, format: .dateTime.hour().minute().second())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
        }
    }
}

/// 画像で共有するときのカード。端末の見た目の設定に左右されないよう、色を固定する。
private struct ResultCard: View {
    let session: SessionRecord
    let log: SessionLog
    let names: [String]

    var body: some View {
        let won = log.state.gamesWon
        let games = log.games().filter { !$0.points.isEmpty }
        let stats = games.playerStats(count: names.count)
        VStack(spacing: 16) {
            Text("卓球の記録　\(session.startedAt.formatted(.dateTime.year().month().day()))")
                .font(.title3)
                .foregroundStyle(.gray)
            if names.count > 2 {
                Standings(log: log, names: names).font(.system(size: 28))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    Text(names[0]).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                    Text("\(won[0]) - \(won[1])").font(.system(size: 56, weight: .heavy, design: .rounded))
                    Text(names[1]).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            VStack(spacing: 6) {
                ForEach(games, id: \.index) { g in
                    let s = g.points.last?.scores ?? [0, 0]
                    let pair = names.count > 2 ? g.names(names) : ["", ""]
                    HStack {
                        Text("第\(g.index + 1)ゲーム").foregroundStyle(.gray)
                        Text(pair[0]).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
                        Text("\(s[0])").fontWeight(g.winner == 0 ? .heavy : .regular)
                        Text("-")
                        Text("\(s[1])").fontWeight(g.winner == 1 ? .heavy : .regular)
                        Text(pair[1]).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(g.winner == nil ? "途中" : "").foregroundStyle(.gray).frame(width: 40)
                    }
                    .font(.title3.monospacedDigit())
                }
            }
            .padding(.horizontal, 40)
            if stats.count == 2, stats[0].points + stats[1].points > 0 {
                Text("得点 \(stats[0].points) - \(stats[1].points)　最大連続 \(stats[0].longestRun) / \(stats[1].longestRun)")
                    .font(.callout)
                    .foregroundStyle(.gray)
            }
        }
        .padding(32)
        .frame(width: 600)
        .background(Color.white)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
    }
}

/// 文字で共有するときの本文。
enum ResultText {
    static func make(session: SessionRecord, log: SessionLog, names: [String]) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        var lines = ["卓球の記録 \(f.string(from: session.startedAt))", log.summary(names: names)]
        for g in log.games() where !g.points.isEmpty {
            if let last = g.points.last?.scores {
                let pair = g.names(names)
                let note = g.winner == nil ? "（途中）" : ""
                lines.append("第\(g.index + 1)ゲーム \(pair[0]) \(last[0]) - \(last[1]) \(pair[1])\(note)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return "\(s / 60)分\(String(format: "%02d", s % 60))秒"
    }
}
