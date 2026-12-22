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

    var body: some View {
        ZStack {
            if let s = session {
                GameScreen(session: s, onExit: { session = nil })
                    .transition(.opacity)
            } else {
                MenuView(onStart: { config in session = GameSession(config: config) })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: session == nil)
        .onAppear(perform: ciHooks)
    }

    /// CI 截图用的启动参数：-autostart 直接开一局全托管；-landscape 转横屏
    private func ciHooks() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-landscape"), let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        if args.contains("-autostart") {
            let f = Faction(rawValue: Int(UserDefaults.standard.string(forKey: "ciFaction") ?? "") ?? 4) ?? .neon
            let s = GameSession(config: GameConfig(myFaction: f, enemyFaction: .tide, difficulty: .normal, autopilot: .full, seed: 7))
            session = s
        }
    }
}
