import SwiftData
import SwiftUI
import TTLogCore

/// 台に立つ2人を替える。左右は画面（スコアボード）の左右と同じ。
struct LineupSheet: View {
    @ObservedObject var model: ScoreboardModel

    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<PlayerRecord> { !$0.isHidden }, sort: \PlayerRecord.createdAt)
    private var registered: [PlayerRecord]
    @AppStorage(Rotation.storageKey) private var rotation = Rotation.even

    /// 次のゲームの2人を決めるか。false なら、いま出ているゲームの2人を直す。
    @State private var forNextGame = false
    @State private var left = 0
    @State private var right = 1

    private var isPlaying: Bool { model.state?.phase == .playing }

    private var others: [PlayerRecord] {
        let ids = model.session?.playerIDs ?? []
        return registered.filter { !ids.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isPlaying {
                    Section {
                        Picker("対象", selection: $forNextGame) {
                            Text("次のゲーム").tag(true)
                            Text("終わったゲーム").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Section {
                    HStack(alignment: .top, spacing: 24) {
                        side("左", selected: left) { player in
                            if player == right { right = left }
                            left = player
                        }
                        side("右", selected: right) { player in
                            if player == left { left = right }
                            right = player
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("参加者") {
                    ForEach(Array(model.roster.enumerated()), id: \.offset) { i, name in
                        Toggle(name, isOn: Binding(
                            get: { !model.resting.contains(i) },
                            set: { isOn in
                                model.setResting(i, !isOn)
                                loadSides()
                            }
                        ))
                        // 2人は残す
                        .disabled(!model.resting.contains(i) && model.activePlayers.count <= 2)
                    }
                    if !others.isEmpty {
                        Menu {
                            ForEach(others) { player in
                                Button(player.name) {
                                    model.addPlayer(player)
                                    loadSides()
                                }
                            }
                        } label: {
                            // 文字の上だけでなく、行のどこを押しても開くように
                            Text("追加")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                }
                if model.roster.count > 2 {
                    Section("交代") { RotationPicker(rotation: $rotation) }
                }
            }
            .navigationTitle("選手交代")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("やめる") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(forNextGame ? "次のゲーム" : "決定") {
                        model.changePlayers(left: left, right: right, forNextGame: forNextGame)
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            forNextGame = !isPlaying
            loadSides()
        }
        .onChange(of: forNextGame) { loadSides() }
        .onChange(of: rotation) {
            model.rotation = rotation
            loadSides()
        }
    }

    private func side(_ title: String, selected: Int, onPick: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            ForEach(Array(model.roster.enumerated()), id: \.offset) { i, name in
                let label = Text(name)
                    .font(.title3.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: 36)
                if i == selected {
                    Button { onPick(i) } label: { label }
                        .buttonStyle(.borderedProminent)
                        .accessibilityAddTraits(.isSelected)
                } else {
                    Button { onPick(i) } label: { label }
                        .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// はじめに選んでおく2人。次のゲームなら、決め方どおりの2人（替わらなければエンドを替えたいまの2人）。
    private func loadSides() {
        guard let state = model.state else { return }
        if !forNextGame {
            left = state.players[state.left]
            right = state.players[1 - state.left]
        } else if let next = model.suggestedLineup {
            left = next.players[next.firstLeft]
            right = next.players[1 - next.firstLeft]
        } else {
            left = state.players[1 - state.left]
            right = state.players[state.left]
        }
    }
}

/// 次の2人の決め方。
struct RotationPicker: View {
    @Binding var rotation: Rotation

    var body: some View {
        Picker("交代", selection: $rotation) {
            ForEach(Rotation.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}
