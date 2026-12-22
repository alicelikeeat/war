import SwiftUI

@main
struct WarApp: App {
    @StateObject private var settings = GameSettings.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
        }
    }
}

/// 顶层只在菜单和对局之间切换，层级保持很浅（避免真机主线程栈溢出）。
struct RootView: View {
    @State private var session: GameSession?
    @State private var showWorld = false
    @StateObject private var campaign = CampaignStore()

    var body: some View {
        ZStack {
            if let s = session {
                GameScreen(session: s, onExit: { finishBattle(s) })
                    .transition(.opacity)
            } else if showWorld {
                WorldMapView(store: campaign, onBattle: startCityBattle, onExit: { showWorld = false })
                    .transition(.opacity)
            } else {
                MenuView(onStart: { config in session = GameSession(config: config) }, onWorld: openWorld, hasCampaign: campaign.hasSave)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: session == nil)
        .animation(.easeInOut(duration: 0.35), value: showWorld)
        .onAppear(perform: ciHooks)
    }

    private func openWorld(_ f: Faction, _ d: Difficulty, _ fresh: Bool) {
        if fresh || !campaign.hasSave { campaign.newCampaign(faction: f, difficulty: d) }
        showWorld = true
    }

    private func startCityBattle(_ city: Int) {
        guard let st = campaign.state, let a = campaign.atlas else { return }
        let (setup, diff, enemy) = st.battle(for: city, atlas: a)
        var cfg = GameConfig(myFaction: a.countries[st.player].faction, enemyFaction: enemy, difficulty: diff, autopilot: .off, seed: setup.seed)
        cfg.mapMode = .city
        cfg.style = setup.style
        cfg.campaignCity = city
        cfg.campaignSeed = st.seed
        session = GameSession(config: cfg)
    }

    /// 城市战结束：分出胜负才计入战役；中途退出不算。
    private func finishBattle(_ s: GameSession) {
        if let city = s.config.campaignCity, s.config.campaignSeed == campaign.state?.seed, let won = s.hud.gameOver {
            campaign.resolve(city: city, won: won)
        }
        session = nil
    }

    /// CI 截图用的启动参数：-autostart 直接开一局全托管；-landscape 转横屏
    private func ciHooks() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-landscape"), let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        if args.contains("-autostart") {
            let f = Faction(rawValue: Int(UserDefaults.standard.string(forKey: "ciFaction") ?? "") ?? 4) ?? .neon
            var cfg = GameConfig(myFaction: f, enemyFaction: .tide, difficulty: .normal, autopilot: .full, seed: 7)
            if args.contains("-endless") { cfg.mapMode = .infinite }
            session = GameSession(config: cfg)
        }
        if args.contains("-world") {
            campaign.newCampaign(faction: .bastion, difficulty: .normal)
            showWorld = true
        }
    }
}
