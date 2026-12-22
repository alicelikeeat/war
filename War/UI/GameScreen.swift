import SwiftUI

struct GameScreen: View {
    @ObservedObject var session: GameSession
    @EnvironmentObject var settings: GameSettings
    let onExit: () -> Void

    var body: some View {
        ZStack {
            GameView(session: session)
                .ignoresSafeArea()
            HUDLayer(session: session, onExit: onExit)
        }
        .background(Color.black)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in session.paused = true }
    }
}

/// HUD 布局：横屏右侧建造坞，竖屏底部建造带。每块拆成小视图，层级保持浅。
struct HUDLayer: View {
    @ObservedObject var session: GameSession
    let onExit: () -> Void

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                AttackEdge(active: session.hud.underAttack)
                if landscape { LandscapeHUD(session: session) } else { PortraitHUD(session: session) }
                if session.placing { PlacingHint(session: session) }
                if session.paused && session.hud.gameOver == nil { PauseOverlay(session: session, onExit: onExit) }
                if let won = session.hud.gameOver { GameOverOverlay(session: session, won: won, onExit: onExit) }
            }
        }
    }
}

private struct LandscapeHUD: View {
    @ObservedObject var session: GameSession
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    ResourceCapsule(session: session)
                    BubbleColumn(session: session)
                }
                CommanderPanel(session: session)
                GroupColumn(session: session)
                Spacer(minLength: 0)
                MinimapView(session: session).frame(width: 110, height: 110)
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                Spacer(minLength: 0)
                SelectionBar(session: session)
            }
            VStack(alignment: .trailing, spacing: 8) {
                TopRightButtons(session: session)
                BuildDock(session: session, vertical: true)
            }
            .frame(width: 138)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
    }
}

private struct PortraitHUD: View {
    @ObservedObject var session: GameSession
    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    ResourceCapsule(session: session)
                    CommanderPanel(session: session)
                }
                Spacer()
                TopRightButtons(session: session)
            }
            BubbleColumn(session: session)
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                MinimapView(session: session).frame(width: 96, height: 96)
                Spacer()
                GroupRow(session: session)
            }
            SelectionBar(session: session)
            BuildDock(session: session, vertical: false)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
    }
}

private struct AttackEdge: View {
    let active: Bool
    var body: some View {
        RoundedRectangle(cornerRadius: 40, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.red.opacity(0.9), .red.opacity(0.1), .red.opacity(0.9)], startPoint: .top, endPoint: .bottom), lineWidth: 5)
            .blur(radius: 4)
            .opacity(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.4), value: active)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

private struct PlacingHint: View {
    @ObservedObject var session: GameSession
    var body: some View {
        VStack {
            HStack(spacing: 12) {
                Text(L("拖动或点地图放下建筑", "Drag or tap to place")).font(.footnote.weight(.semibold))
                Button(L("取消", "Cancel")) { session.placing = false }
                    .font(.footnote.weight(.bold))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .drawnGlass(Capsule())
            .padding(.top, 54)
            Spacer()
        }
    }
}

private struct PauseOverlay: View {
    @ObservedObject var session: GameSession
    @EnvironmentObject var settings: GameSettings
    let onExit: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                Text(L("暂停", "Paused")).font(.title.weight(.heavy))
                Picker(L("画质", "Quality"), selection: $settings.quality) {
                    ForEach(Quality.allCases, id: \.rawValue) { q in Text(L(q.zh, q.en)).tag(q) }
                }
                .pickerStyle(.segmented).frame(width: 260)
                Toggle(L("弹幕气泡", "Chat bubbles"), isOn: $settings.danmaku).frame(width: 260)
                Button { session.paused = false } label: {
                    Label(L("继续", "Resume"), systemImage: "play.fill").frame(width: 220).padding(.vertical, 12)
                }
                .liveGlass(Capsule()).pressBounce()
                Button(role: .destructive, action: onExit) {
                    Text(L("退出对局", "Leave match")).frame(width: 220).padding(.vertical, 10)
                }
                .pressBounce()
            }
            .padding(24)
            .drawnGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }
}

private struct GameOverOverlay: View {
    @ObservedObject var session: GameSession
    let won: Bool
    let onExit: () -> Void
    @State private var show = false
    var body: some View {
        let p = session.world.player(session.me)
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 10) {
                Text(won ? L("胜利", "Victory") : L("战败", "Defeat"))
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .foregroundStyle(won ? LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom) : LinearGradient(colors: [.gray, .red.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                Text(won ? L("直播间热度爆了", "The stream is on fire") : L("下次一定", "Next time"))
                    .foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    stat(L("用时", "Time"), "\(session.hud.time / 60):" + String(format: "%02d", session.hud.time % 60))
                    stat(L("击毁", "Kills"), "\(p.kills)")
                    stat(L("损失", "Losses"), "\(p.losses)")
                    stat(L("采砂", "Mined"), "\(Int(p.earned))")
                }
                .padding(.vertical, 6)
                if session.config.campaignCity != nil {
                    Text(won ? L("这座城归我们了", "The city is ours") : L("没能拿下，回世界地图重新部署", "Regroup on the world map"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(action: onExit) { Text(L("回到世界地图", "Back to world map")).padding(.horizontal, 18).padding(.vertical, 12) }
                        .liveGlass(Capsule(), tint: won ? .yellow : nil).pressBounce()
                } else {
                    HStack(spacing: 12) {
                        Button { session.restart() } label: { Text(L("再来一局", "Rematch")).padding(.horizontal, 18).padding(.vertical, 12) }
                            .liveGlass(Capsule(), tint: won ? .yellow : nil).pressBounce()
                        Button(action: onExit) { Text(L("返回", "Back")).padding(.horizontal, 18).padding(.vertical, 12) }
                            .pressBounce()
                    }
                }
            }
            .padding(26)
            .drawnGlass(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: won ? .yellow : .white)
            .scaleEffect(show ? 1 : 0.85)
            .opacity(show ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { show = true } }
        }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold).monospacedDigit())
            Text(t).font(.caption2).foregroundStyle(.secondary)
        }
    }
}
