import SwiftUI

// MARK: 资源胶囊（真实玻璃）

struct ResourceCapsule: View {
    @ObservedObject var session: GameSession
    var body: some View {
        let h = session.hud
        let low = h.powerDrain > h.powerSupply
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Image("icon-ore").resizable().frame(width: 18, height: 18)
                Text("\(h.money)").font(.system(.subheadline, design: .rounded).weight(.bold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            HStack(spacing: 4) {
                Image("icon-power").resizable().frame(width: 17, height: 17).colorMultiply(low ? .orange : .white)
                PowerBar(supply: h.powerSupply, drain: h.powerDrain).frame(width: 54, height: 8)
            }
            HStack(spacing: 3) {
                Image("icon-pop").resizable().frame(width: 16, height: 16)
                Text("\(h.pop)/\(GameData.unitCap)").font(.caption.monospacedDigit())
            }
            .foregroundStyle(h.pop >= GameData.unitCap ? Color.orange : Color.secondary)
            Text(String(format: "%d:%02d", h.time / 60, h.time % 60)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .liveGlass(Capsule(), tint: low ? .orange : nil, interactive: false)
        .animation(.snappy, value: h.money)
    }
}

private struct PowerBar: View {
    let supply: Int
    let drain: Int
    var body: some View {
        GeometryReader { g in
            let f = supply == 0 ? 0 : min(1, Double(drain) / Double(max(1, supply)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.35))
                Capsule().fill(drain > supply ? LinearGradient(colors: [.orange, .red], startPoint: .leading, endPoint: .trailing)
                                              : LinearGradient(colors: [.green, .mint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: g.size.width * CGFloat(drain > supply ? 1 : f))
            }
        }
    }
}

// MARK: 指挥官：头像 + 热度环 + 技能 + 大招

struct CommanderPanel: View {
    @ObservedObject var session: GameSession
    var body: some View {
        let h = session.hud
        let cd = session.world.player(session.me).commanderDef
        let f = session.config.myFaction
        HStack(spacing: 8) {
            ZStack {
                Circle().trim(from: 0, to: CGFloat(h.heat / GameData.heatMax))
                    .stroke(f.uiColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 52, height: 52)
                CommanderFace(faction: f, letterSize: 22)
                    .frame(width: 42, height: 42)
                    .drawnGlass(Circle(), tint: f.uiColor)
                    .clipShape(Circle())
                f.emblem.resizable().frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .offset(x: 19, y: 19)
                if !h.commanderAlive {
                    Text("\(h.respawnIn)").font(.caption.weight(.bold)).padding(4).background(Circle().fill(.black.opacity(0.7)))
                }
            }
            .shadow(color: h.ultReady ? f.uiColor.opacity(0.9) : .clear, radius: h.ultReady ? 10 : 0)
            .onTapGesture { if let c = session.world.commander(of: session.me) { session.selection = [c.id]; session.jumpRequest = c.pos; session.refreshHUD(force: true) } }
            VStack(alignment: .leading, spacing: 4) {
                Button { session.skill(ult: false) } label: {
                    Text(h.skillReady ? cd.skillName : (h.commanderAlive ? "\(cd.skillName) \(h.skillCooldown)s" : cd.skillName))
                        .font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .drawnGlass(Capsule(), tint: h.skillReady ? f.uiColor : .gray)
                }
                .disabled(!h.skillReady).pressBounce()
                Button { session.skill(ult: true) } label: {
                    Text(cd.ultName + " · \(Int(h.heat))")
                        .font(.caption.weight(.bold)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .drawnGlass(Capsule(), tint: h.ultReady ? .yellow : .gray)
                }
                .disabled(!h.ultReady).pressBounce()
            }
        }
        .opacity(h.commanderAlive ? 1 : 0.6)
    }
}

// MARK: 弹幕

struct BubbleColumn: View {
    @ObservedObject var session: GameSession
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(session.bubbles) { b in
                Text(b.text).font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .drawnGlass(Capsule())
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: session.bubbles)
        .allowsHitTesting(false)
    }
}

// MARK: 编组

struct GroupColumn: View {
    @ObservedObject var session: GameSession
    var body: some View {
        VStack(spacing: 7) {
            ForEach(0..<5, id: \.self) { i in GroupButton(session: session, index: i) }
            BoxModeButton(session: session)
        }
    }
}

struct GroupRow: View {
    @ObservedObject var session: GameSession
    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<5, id: \.self) { i in GroupButton(session: session, index: i) }
            BoxModeButton(session: session)
        }
    }
}

private struct GroupButton: View {
    @ObservedObject var session: GameSession
    let index: Int
    var body: some View {
        let has = !session.groups[index].isEmpty
        Text("\(index + 1)")
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .frame(width: 34, height: 34)
            .drawnGlass(Circle(), tint: has ? Color(red: 1, green: 0.83, blue: 0.42) : .white)
            .opacity(has ? 1 : 0.65)
            .onTapGesture {
                if let p = session.selectGroup(index) { session.jumpRequest = p }
            }
            .onLongPressGesture(minimumDuration: 0.4) {
                session.saveGroup(index)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
    }
}

private struct BoxModeButton: View {
    @ObservedObject var session: GameSession
    var body: some View {
        Image(systemName: "rectangle.dashed")
            .font(.system(size: 14, weight: .bold))
            .frame(width: 34, height: 34)
            .drawnGlass(Circle(), tint: session.boxMode ? .green : .white)
            .onTapGesture { session.boxMode.toggle() }
    }
}

// MARK: 右上：托管 + 暂停

struct TopRightButtons: View {
    @ObservedObject var session: GameSession
    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(AutopilotLevel.allCases, id: \.rawValue) { a in
                    Button { session.setAutopilot(a) } label: {
                        if a == session.hud.autopilot { Label(a.name, systemImage: "checkmark") } else { Text(a.name) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: session.hud.autopilot == .off ? "hand.tap" : "sparkles")
                    Text(session.hud.autopilot.name).font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .drawnGlass(Capsule(), tint: session.hud.autopilot == .off ? .white : .cyan)
            }
            Button { session.paused = true } label: {
                Image(systemName: "pause.fill").frame(width: 32, height: 32).drawnGlass(Circle())
            }
            .pressBounce()
        }
        .foregroundStyle(.white)
    }
}

// MARK: 选择卡 + 指令

struct SelectionBar: View {
    @ObservedObject var session: GameSession
    var body: some View {
        let s = session.hud.selection
        if s.count > 0 {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.count > 1 ? "\(s.title) ×\(s.count)" : s.title).font(.caption.weight(.bold)).lineLimit(1)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.black.opacity(0.35))
                            Capsule().fill(s.hpFraction > 0.6 ? Color.green : (s.hpFraction > 0.3 ? .yellow : .red)).frame(width: g.size.width * CGFloat(s.hpFraction))
                        }
                    }
                    .frame(width: 80, height: 5)
                }
                if s.building == nil {
                    cmd(session.attackMoveArmed ? "scope" : "arrow.up.right", L("攻击移动", "A-move"), on: session.attackMoveArmed) { session.attackMoveArmed.toggle() }
                    cmd("stop.fill", L("停止", "Stop")) { session.stop() }
                    cmd("shield.lefthalf.filled", L("驻守", "Hold")) { session.hold() }
                    if s.canDeploy { cmd(s.deployed ? "arrow.up.and.down.and.arrow.left.and.right" : "square.stack.3d.down.forward", s.deployed ? L("收起", "Pack") : L("展开", "Deploy"), on: s.deployed) { session.deploy() } }
                    if s.isHarvester { cmd("diamond", L("采砂", "Harvest")) { session.harvest() } }
                } else if s.building == .barracks || s.building == .factory {
                    Text(L("点地图设集结点", "Tap map to set rally")).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .drawnGlass(Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func cmd(_ icon: String, _ label: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.system(size: 13, weight: .bold))
                Text(label).font(.system(size: 9, weight: .medium))
            }
            .frame(width: 44, height: 34)
            .background(Capsule().fill(on ? Color.red.opacity(0.35) : .clear))
        }
        .pressBounce()
        .foregroundStyle(.white)
    }
}

// MARK: 小地图

struct MinimapView: View {
    @ObservedObject var session: GameSession
    @State private var terrain: UIImage? = nil
    var body: some View {
        let m = session.minimap
        GeometryReader { g in
            let W = g.size.width, H = g.size.height
            ZStack {
                if let t = terrain { Image(uiImage: t).resizable().interpolation(.none) }
                Canvas { ctx, size in
                    for r in m.myBuildings { ctx.fill(Path(CGRect(x: r.minX * W, y: r.minY * H, width: max(2, r.width * W), height: max(2, r.height * H))), with: .color(.green)) }
                    for r in m.enemyBuildings { ctx.fill(Path(CGRect(x: r.minX * W, y: r.minY * H, width: max(2, r.width * W), height: max(2, r.height * H))), with: .color(.red)) }
                    for p in m.mine { ctx.fill(Path(CGRect(x: p.x * W - 1, y: p.y * H - 1, width: 2, height: 2)), with: .color(.white)) }
                    for p in m.enemy { ctx.fill(Path(CGRect(x: p.x * W - 1, y: p.y * H - 1, width: 2.4, height: 2.4)), with: .color(Color(red: 1, green: 0.3, blue: 0.3))) }
                    let c = m.camera
                    ctx.stroke(Path(CGRect(x: c.minX * W, y: c.minY * H, width: c.width * W, height: c.height * H)), with: .color(.white.opacity(0.8)), lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.4), lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let mm = session.world.map
                let x = mm.minX + Double(v.location.x / W) * Double(mm.width)
                let y = mm.minY + (1 - Double(v.location.y / H)) * Double(mm.height)
                session.jumpRequest = Vec2(x, y)
            })
        }
        .onAppear { terrain = MinimapView.render(session.world.map) }
        .onChange(of: ObjectIdentifier(session.world)) { _, _ in terrain = MinimapView.render(session.world.map) }
        .onChange(of: m.extent) { _, _ in terrain = MinimapView.render(session.world.map) }
    }

    /// 小地图底图：最大 256×256，无尽地图变大后按比例抽样
    static func render(_ m: GameMap) -> UIImage {
        let step = max(1, (max(m.width, m.height) + 255) / 256)
        let W = (m.width + step - 1) / step, H = (m.height + step - 1) / step
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { ctx in
            for yy in 0..<H { for xx in 0..<W {
                let x = m.ox + xx * step, y = m.oy + yy * step
                let i = m.idx(x, y)
                let c: UIColor
                if m.oreMax[i] > 0 { c = UIColor(red: 0.85, green: 0.7, blue: 0.3, alpha: 1) } else {
                    switch m.terrain[i] {
                    case .sand: c = UIColor(red: 0.45, green: 0.37, blue: 0.25, alpha: 1)
                    case .rock: c = UIColor(red: 0.25, green: 0.22, blue: 0.2, alpha: 1)
                    case .water: c = UIColor(red: 0.08, green: 0.22, blue: 0.35, alpha: 1)
                    case .shallow: c = UIColor(red: 0.2, green: 0.38, blue: 0.4, alpha: 1)
                    }
                }
                c.setFill()
                ctx.fill(CGRect(x: xx, y: H - 1 - yy, width: 1, height: 1))
            } }
        }
    }
}


/// 指挥官头像：有 3D 预渲染的头像就用图，没有就用名字首字。
struct CommanderFace: View {
    let faction: Faction
    var letterSize: CGFloat = 22
    var body: some View {
        if let img = UIImage(named: "portrait-\(faction)") {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            Text(String(GameData.commander(faction).name.prefix(1)))
                .font(.system(size: letterSize, weight: .black, design: .rounded))
                .foregroundStyle(faction.uiColor)
        }
    }
}
