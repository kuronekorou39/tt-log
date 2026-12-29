import SwiftData
import SwiftUI
import TTLogCore

/// 新しい記録を始める。登録済みの選手から、選んだ順に参加者を決める（最初の2人が第1ゲーム）。
struct NewSessionView: View {
    let onStart: ([PlayerRecord], MatchConfig) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<PlayerRecord> { !$0.isHidden }, sort: \PlayerRecord.createdAt)
    private var players: [PlayerRecord]

    /// 選んだ順の選手の ID（カンマ区切り）。
    @AppStorage("newSession.players") private var selectedRaw = ""
    // 2人だけ選べた版（0.9 まで）の選択。初回だけ引き継ぐ
    @AppStorage("newSession.player0") private var player0Raw = ""
    @AppStorage("newSession.player1") private var player1Raw = ""
    @AppStorage("newSession.bestOf") private var bestOf = 0 // 0 = 1ゲームずつ続ける
    @AppStorage(Rotation.storageKey) private var rotation = Rotation.even
    @State private var firstServer = 0
    @State private var firstLeft = 0
    @State private var showPlayers = false

    private var selected: [PlayerRecord] {
        selectedRaw.split(separator: ",").compactMap { id in players.first { $0.id.uuidString == id } }
    }

    /// ゲームマッチは2人のときだけ。
    private var isRotating: Bool { selected.count > 2 }

    var body: some View {
        NavigationStack {
            Form {
                Section("選手") {
                    ForEach(players) { playerRow($0) }
                    Button("選手を登録する") { showPlayers = true }
                }
                if isRotating {
                    Section("交代") { RotationPicker(rotation: $rotation) }
                } else {
                    Section("形式") {
                        Picker("形式", selection: $bestOf) {
                            Text("1ゲームずつ続ける").tag(0)
                            Text("3ゲームマッチ").tag(3)
                            Text("5ゲームマッチ").tag(5)
                            Text("7ゲームマッチ").tag(7)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if selected.count >= 2 {
                    Section("第1ゲーム") {
                        firstPairPicker("最初のサーブ", selection: $firstServer)
                        firstPairPicker("画面の左側", selection: $firstLeft)
                    }
                }
            }
            .navigationTitle("新しい記録")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("始める") {
                        let format: MatchFormat = bestOf == 0 || isRotating ? .continuous : .bestOf(bestOf)
                        onStart(selected, MatchConfig(format: format, firstServer: firstServer, firstLeft: firstLeft))
                        dismiss()
                    }
                    .disabled(selected.count < 2)
                }
            }
            .sheet(isPresented: $showPlayers) {
                NavigationStack { PlayersView() }
            }
            .onAppear {
                if selectedRaw.isEmpty, player0Raw != player1Raw {
                    selectedRaw = [player0Raw, player1Raw].filter { !$0.isEmpty }.joined(separator: ",")
                }
            }
        }
    }

    /// 最初の2人から選ぶ行。区切りの選択だけだと題が出ないので、左に添える。
    private func firstPairPicker(_ title: String, selection: Binding<Int>) -> some View {
        LabeledContent(title) {
            Picker(title, selection: selection) {
                ForEach(Array(selected.prefix(2).enumerated()), id: \.offset) { i, player in
                    Text(player.name).tag(i)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360)
        }
    }

    private func playerRow(_ player: PlayerRecord) -> some View {
        let order = selected.firstIndex { $0.id == player.id }
        return Button {
            var ids = selected.map(\.id)
            if let order { ids.remove(at: order) } else { ids.append(player.id) }
            selectedRaw = ids.map(\.uuidString).joined(separator: ",")
        } label: {
            HStack(spacing: 12) {
                Image(systemName: order.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .font(.title2)
                    .foregroundStyle(order == nil ? Color.secondary : Color.accentColor)
                Text(player.name).foregroundStyle(Color.primary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(order.map { "\($0 + 1)番目" } ?? "選んでいない")
    }
}

/// 選手の登録・編集。何人でも登録できる。
struct PlayersView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PlayerRecord.createdAt) private var players: [PlayerRecord]
    @Query private var sessions: [SessionRecord]

    @State private var newName = ""
    @State private var newCallName = ""
    @State private var showHidden = false

    var body: some View {
        Form {
            Section("追加") {
                HStack {
                    TextField("表示名", text: $newName)
                    TextField("呼び名（ひらがな・任意）", text: $newCallName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("追加") {
                        context.insert(PlayerRecord(name: newName.trimmingCharacters(in: .whitespaces),
                                                    callName: newCallName.trimmingCharacters(in: .whitespaces)))
                        try? context.save()
                        newName = ""
                        newCallName = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                ForEach(players.filter { showHidden || !$0.isHidden }) { p in
                    PlayerRow(player: p)
                        .swipeActions {
                            if hasSessions(p) {
                                Button(p.isHidden ? "表示" : "隠す") {
                                    p.isHidden.toggle()
                                    try? context.save()
                                }
                            } else {
                                Button("削除", role: .destructive) {
                                    context.delete(p)
                                    try? context.save()
                                }
                            }
                        }
                }
                Toggle("隠した選手も表示する", isOn: $showHidden)
            } header: {
                Text("登録済み")
            } footer: {
                Text("記録がある選手は削除できません")
            }
        }
        .navigationTitle("選手")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
            }
        }
    }

    private func hasSessions(_ p: PlayerRecord) -> Bool {
        sessions.contains { $0.playerIDs.contains(p.id) }
    }
}

private struct PlayerRow: View {
    @Bindable var player: PlayerRecord
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("表示名", text: $player.name)
                TextField("呼び名", text: $player.callName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.secondary)
                if player.isHidden {
                    Text("隠し中").font(.caption).foregroundStyle(.secondary)
                }
            }
            .onSubmit { try? context.save() }
            if let note = ScoreOverlapNote.text(callName: player.callName) {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }
}

/// これまでの記録。選ぶと結果（スコア推移・得点の一覧・共有）を見られる。
struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SessionRecord.startedAt, order: .reverse) private var sessions: [SessionRecord]
    @State private var deleting: SessionRecord?

    var body: some View {
        List {
            if sessions.isEmpty {
                Text("まだ記録がありません").foregroundStyle(.secondary)
            }
            ForEach(sessions) { s in
                NavigationLink {
                    SessionDetailView(session: s)
                } label: {
                    let log = s.log
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.startedAt, format: .dateTime.year().month().day().hour().minute())
                                .font(.headline)
                            if s.endedAt == nil {
                                Text("記録中").font(.caption).padding(.horizontal, 6).background(.green.opacity(0.2), in: Capsule())
                            }
                        }
                        Text(log.summary(names: s.playerNames))
                        Text(log.config.format.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    if s.endedAt != nil {
                        Button("削除", role: .destructive) { deleting = s }
                    }
                }
            }
        }
        .navigationTitle("履歴")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("閉じる") { dismiss() }
            }
        }
        .confirmationDialog("この記録を削除しますか？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("削除", role: .destructive) {
                if let deleting { context.delete(deleting); try? context.save() }
                deleting = nil
            }
        }
    }
}
