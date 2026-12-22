import SwiftUI

struct GameConfig: Equatable {
    var myFaction: Faction
    var enemyFaction: Faction
    var difficulty: Difficulty
    var autopilot: AutopilotLevel
    var seed: UInt64
}

struct MenuView: View {
    @EnvironmentObject var settings: GameSettings
    let onStart: (GameConfig) -> Void
    @State private var faction: Faction = .bastion
    @State private var enemy: Int = -1          // -1 = 随机
    @State private var difficulty: Difficulty = .normal
    @State private var autopilot: AutopilotLevel = .off
    @State private var showSettings = false
    @State private var appear = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                MenuBackground(color: faction.uiColor)
                if landscape {
                    HStack(alignment: .top, spacing: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            TitleBlock()
                            FactionPicker(selected: $faction)
                        }
                        .frame(maxWidth: .infinity)
                        SetupPanel(enemy: $enemy, difficulty: $difficulty, autopilot: $autopilot, faction: faction,
                                   start: start, settings: { showSettings = true })
                            .frame(width: min(340, geo.size.width * 0.36))
                    }
                    .padding(.horizontal, 28).padding(.vertical, 18)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            TitleBlock()
                            FactionPicker(selected: $faction)
                            SetupPanel(enemy: $enemy, difficulty: $difficulty, autopilot: $autopilot, faction: faction,
                                       start: start, settings: { showSettings = true })
                        }
                        .padding(20)
                    }
                }
            }
            .opacity(appear ? 1 : 0)
            .offset(y: appear ? 0 : 12)
        }
        .sheet(isPresented: $showSettings) { SettingsSheet().environmentObject(settings) }
        .onAppear {
            faction = Faction(rawValue: settings.lastFaction) ?? .bastion
            enemy = settings.lastEnemy
            difficulty = Difficulty(rawValue: settings.lastDifficulty) ?? .normal
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { appear = true }
        }
    }

    private func start() {
        settings.lastFaction = faction.rawValue
        settings.lastEnemy = enemy
        settings.lastDifficulty = difficulty.rawValue
        let e = enemy >= 0 ? Faction(rawValue: enemy)! : Faction.allCases.randomElement()!
        onStart(GameConfig(myFaction: faction, enemyFaction: e, difficulty: difficulty, autopilot: autopilot, seed: UInt64.random(in: 1...UInt64(Int32.max))))
    }
}

private struct MenuBackground: View {
    let color: Color
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.13, green: 0.11, blue: 0.09)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [color.opacity(0.45), .clear], center: .topTrailing, startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color(red: 1, green: 0.83, blue: 0.42).opacity(0.25), .clear], center: .bottomLeading, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: color)
    }
}

private struct TitleBlock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("辉砂战线", "Glimsand Front"))
                .font(.system(size: 40, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.55), .white], startPoint: .leading, endPoint: .trailing))
            Text(L("银雨之后第七年 · 晨环带直播中", "Year 7 after the Silver Rain · Live from the Dawn Ring"))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct FactionPicker: View {
    @Binding var selected: Faction
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Faction.allCases, id: \.rawValue) { f in
                    FactionCard(faction: f, selected: f == selected)
                        .onTapGesture { withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { selected = f } }
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 2)
        }
    }
}

private struct FactionCard: View {
    let faction: Faction
    let selected: Bool
    var body: some View {
        let cmd = GameData.commander(faction)
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(faction.uiColor.opacity(0.28))
                CommanderFace(faction: faction, letterSize: 44)
                    .frame(height: 86)
            }
            .frame(height: 86)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(faction.name).font(.headline)
            Text(faction.motto).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Divider().opacity(0.4)
            Text(L("指挥官 ", "Commander ") + cmd.name).font(.caption.weight(.semibold))
            Text(L(cmd.archetypeZh, cmd.skillName + " / " + cmd.ultName)).font(.caption2).foregroundStyle(.secondary)
            Text(faction.trait).font(.caption2).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 176, alignment: .topLeading)
        .drawnGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: selected ? faction.uiColor : .white)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(faction.uiColor, lineWidth: selected ? 2 : 0))
        .scaleEffect(selected ? 1.0 : 0.95)
        .shadow(color: selected ? faction.uiColor.opacity(0.4) : .clear, radius: 14)
    }
}

private struct SetupPanel: View {
    @Binding var enemy: Int
    @Binding var difficulty: Difficulty
    @Binding var autopilot: AutopilotLevel
    let faction: Faction
    let start: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("遭遇战", "Skirmish")).font(.title3.weight(.bold))
            Text(L("对手阵营", "Opponent")).font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $enemy) {
                Text(L("随机", "Random")).tag(-1)
                ForEach(Faction.allCases, id: \.rawValue) { f in Text(f.name).tag(f.rawValue) }
            }
            .pickerStyle(.menu)
            Text(L("对手 AI", "Opponent AI")).font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $difficulty) {
                ForEach(Difficulty.allCases, id: \.rawValue) { d in Text(d.name).tag(d) }
            }
            .pickerStyle(.segmented)
            Text(L("开局托管", "Autopilot at start")).font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $autopilot) {
                ForEach(AutopilotLevel.allCases, id: \.rawValue) { a in Text(a.name).tag(a) }
            }
            .pickerStyle(.segmented)
            Text(L("对局中随时可以在右上角切换托管。全托管对老练 AI 胜率目标 ≥ 60%。", "Switch autopilot anytime in game. Full auto targets ≥ 60% wins vs Veteran."))
                .font(.caption2).foregroundStyle(.secondary)
            Button(action: start) {
                HStack {
                    Image(systemName: "play.fill")
                    Text(L("开战", "Deploy")).font(.headline)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .liveGlass(.capsule, tint: faction.uiColor)
            .pressBounce()
            Button(action: settings) {
                Label(L("设置", "Settings"), systemImage: "gearshape").font(.subheadline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .pressBounce()
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .drawnGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct SettingsSheet: View {
    @EnvironmentObject var settings: GameSettings
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section(L("画面", "Graphics")) {
                    Picker(L("画质", "Quality"), selection: $settings.quality) {
                        ForEach(Quality.allCases, id: \.rawValue) { q in Text(L(q.zh, q.en)).tag(q) }
                    }
                    Text(L("省电 30 帧；均衡和流畅 60 帧。手机发烫时会自动降到省电。", "Saver runs at 30 fps; others at 60. Drops to saver automatically when the phone gets hot."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(L("直播", "Broadcast")) {
                    Toggle(L("弹幕气泡", "Chat bubbles"), isOn: $settings.danmaku)
                }
                Section(L("操作", "Controls")) {
                    VStack(alignment: .leading) {
                        Text(L("镜头拖动速度", "Camera pan speed"))
                        Slider(value: $settings.cameraSpeed, in: 0.6...1.8)
                    }
                }
                Section(L("关于", "About")) {
                    Text(L("辉砂战线", "Glimsand Front") + " " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") +
                         " (" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") + ")")
                }
            }
            .navigationTitle(L("设置", "Settings"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成", "Done")) { dismiss() } } }
        }
    }
}
