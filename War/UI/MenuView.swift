import SwiftUI

struct GameConfig: Equatable {
    var myFaction: Faction
    var enemyFaction: Faction
    var difficulty: Difficulty
    var autopilot: AutopilotLevel
    var seed: UInt64
    var mapMode: MapMode = .classic
    var style: MapStyle = .classic
    /// 世界地图模式里打的是哪座城（nil = 遭遇战）
    var campaignCity: Int? = nil
    var campaignSeed: UInt64? = nil
}

struct MenuView: View {
    @EnvironmentObject var settings: GameSettings
    let onStart: (GameConfig) -> Void
    let onWorld: (Faction, Difficulty, Bool) -> Void   // 阵营、难度、是否新开
    let hasCampaign: Bool
    @State private var mapMode: MapMode = .classic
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
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 12) {
                                SetupPanel(enemy: $enemy, difficulty: $difficulty, autopilot: $autopilot, mapMode: $mapMode, faction: faction,
                                           start: start, settings: { showSettings = true })
                                WorldModeCard(faction: faction, hasCampaign: hasCampaign, onNew: { onWorld(faction, difficulty, true) }, onContinue: { onWorld(faction, difficulty, false) })
                            }
                        }
                        .frame(width: min(340, geo.size.width * 0.36))
                    }
                    .padding(.horizontal, 28).padding(.vertical, 18)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            TitleBlock()
                            FactionPicker(selected: $faction)
                            SetupPanel(enemy: $enemy, difficulty: $difficulty, autopilot: $autopilot, mapMode: $mapMode, faction: faction,
                                       start: start, settings: { showSettings = true })
                            WorldModeCard(faction: faction, hasCampaign: hasCampaign, onNew: { onWorld(faction, difficulty, true) }, onContinue: { onWorld(faction, difficulty, false) })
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
        var cfg = GameConfig(myFaction: faction, enemyFaction: e, difficulty: difficulty, autopilot: autopilot, seed: UInt64.random(in: 1...UInt64(Int32.max)))
        cfg.mapMode = mapMode
        onStart(cfg)
    }
}

/// 世界地图模式入口
private struct WorldModeCard: View {
    let faction: Faction
    let hasCampaign: Bool
    let onNew: () -> Void
    let onContinue: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "globe.asia.australia.fill").font(.title3)
                Text(L("世界地图", "World map")).font(.title3.weight(.bold))
            }
            Text(L("一块虚构大陆，七个虚构国家。从世界缩放到国家、再到城市，一城一城打下来；每座城按自己的地形生成战场。", "A fictional continent with seven fictional nations. Zoom from world to country to city and take them one by one; each city has its own battlefield."))
                .font(.caption).foregroundStyle(.secondary)
            if hasCampaign {
                Button(action: onContinue) { Label(L("继续战役", "Continue"), systemImage: "arrow.right.circle.fill").frame(maxWidth: .infinity).padding(.vertical, 12) }
                    .liveGlass(.capsule, tint: faction.uiColor).pressBounce()
            }
            Button(action: onNew) { Label(hasCampaign ? L("重新开始", "New campaign") : L("开始战役", "Start campaign"), systemImage: "flag.fill").frame(maxWidth: .infinity).padding(.vertical, 12) }
                .liveGlass(.capsule, tint: hasCampaign ? nil : faction.uiColor).pressBounce()
        }
        .foregroundStyle(.white)
        .padding(16)
        .drawnGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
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
            HStack(spacing: 6) {
                ForEach(Faction.allCases, id: \.self) { f in f.emblem.resizable().frame(width: 22, height: 22) }
            }
            .padding(.top, 2)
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
                faction.pattern.opacity(0.22)
                CommanderFace(faction: faction, letterSize: 44)
                    .frame(height: 86)
                faction.emblem.resizable().frame(width: 30, height: 30)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(6)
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
    @Binding var mapMode: MapMode
    let faction: Faction
    let start: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("遭遇战", "Skirmish")).font(.title3.weight(.bold))
            Picker("", selection: $mapMode) {
                Text(L("经典地图", "Classic")).tag(MapMode.classic)
                Text(L("无尽地图", "Endless")).tag(MapMode.infinite)
            }
            .pickerStyle(.segmented)
            if mapMode == .infinite {
                Text(L("地图没有边界：往外走就会长出新地形和更富的矿。", "No borders: explore outward and new land with richer ore appears."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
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
