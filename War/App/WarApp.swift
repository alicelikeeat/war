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
    }
}
