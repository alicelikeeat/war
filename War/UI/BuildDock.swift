import SwiftUI

/// 建造坞（真实玻璃）：建筑 / 步兵 / 载具三个页签。横屏竖排在右侧，竖屏横排在底部。
struct BuildDock: View {
    @ObservedObject var session: GameSession
    let vertical: Bool
    @State private var tab = 0
    @Namespace private var ns

    var body: some View {
        let h = session.hud
        let f = session.config.myFaction
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let label = [L("建筑", "Build"), L("步兵", "Infantry"), L("载具", "Vehicles")][i]
                    Text(label)
                        .font(.system(size: 11, weight: tab == i ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background {
                            if tab == i { Capsule().fill(f.uiColor.opacity(0.4)).matchedGeometryEffect(id: "tab", in: ns) }
                        }
                        .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { tab = i } }
                }
            }
            if vertical {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) { items(h) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { items(h) }
                }
                .frame(height: 64)
            }
        }
        .padding(7)
        .liveGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
    }

    @ViewBuilder
    private func items(_ h: HUDSnapshot) -> some View {
        if tab == 0 {
            ForEach(h.buildOptions) { o in
                let active = h.buildKind == o.kind
                DockItem(title: o.name, cost: o.cost, icon: icon(for: o.kind), image: DockArt.bank.buildingIcon(GameData.building(session.config.myFaction, o.kind)), faction: session.config.myFaction, enabled: o.enabled && (h.buildKind == nil || active),
                         progress: active ? h.buildProgress : 0, ready: active && h.buildReady, badge: 0, vertical: vertical,
                         color: session.config.myFaction.uiColor, affordable: h.money >= o.cost || active)
                    .onTapGesture { session.tapBuild(o.kind) }
                    .onLongPressGesture(minimumDuration: 0.45) { if active { session.cancelBuild() } }
            }
        } else {
            let opts = tab == 1 ? h.infantryOptions : h.vehicleOptions
            ForEach(opts) { o in
                DockItem(title: o.name, cost: o.cost, icon: icon(for: o.role), image: DockArt.unitIcon(o.defId), faction: session.config.myFaction, enabled: o.enabled, progress: o.progress, ready: false, badge: o.queued,
                         vertical: vertical, color: session.config.myFaction.uiColor, affordable: h.money >= o.cost)
                    .onTapGesture { session.tapUnit(o.defId) }
                    .onLongPressGesture(minimumDuration: 0.45) { session.cancelUnit(o.defId) }
            }
            if opts.allSatisfy({ !$0.enabled }) {
                Text(tab == 1 ? L("先造兵营", "Build barracks first") : L("先造车厂", "Build a factory first"))
                    .font(.caption2).foregroundStyle(.secondary).padding(6)
            }
        }
    }

    private func icon(for k: BuildingKind) -> String {
        switch k {
        case .hq: return "building.columns.fill"
        case .power: return "bolt.fill"
        case .refinery: return "diamond.fill"
        case .barracks: return "person.3.fill"
        case .factory: return "gearshape.2.fill"
        case .turret: return "scope"
        case .radar: return "dot.radiowaves.left.and.right"
        case .tech: return "atom"
        }
    }

    private func icon(for r: UnitRole) -> String {
        switch r {
        case .harvester: return "shippingbox.fill"
        case .infantry: return "figure.run"
        case .antiArmor: return "flame.fill"
        case .tank: return "car.side.fill"
        case .artillery: return "scope"
        case .special: return "star.fill"
        case .commander: return "crown.fill"
        case .decoy: return "person.fill"
        }
    }
}

/// 建造栏图标：直接用 3D 渲染的建筑和单位精灵
enum DockArt {
    static let bank = TextureBank()
    static func unitIcon(_ defId: Int) -> UIImage? {
        guard let d = GameData.units.first(where: { $0.id == defId }) else { return nil }
        return bank.unitIcon(d)
    }
}

private struct DockItem: View {
    let title: String
    let cost: Int
    let icon: String
    let image: UIImage?
    let faction: Faction
    let enabled: Bool
    let progress: Double
    let ready: Bool
    let badge: Int
    let vertical: Bool
    let color: Color
    let affordable: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(enabled ? 0.12 : 0.04))
            faction.pattern.opacity(0.1).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            // 进度：从下往上升起的光
            GeometryReader { g in
                VStack { Spacer(minLength: 0)
                    Rectangle().fill(LinearGradient(colors: [color.opacity(0.65), color.opacity(0.15)], startPoint: .bottom, endPoint: .top))
                        .frame(height: g.size.height * CGFloat(progress))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top) {
                    if let img = image {
                        Image(uiImage: img).resizable().scaledToFit().frame(height: vertical ? 22 : 26)
                            .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    } else {
                        Image(systemName: icon).font(.system(size: 14, weight: .bold))
                    }
                    Spacer(minLength: 0)
                    if badge > 0 { Text("\(badge)").font(.system(size: 10, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(color)) }
                }
                Spacer(minLength: 0)
                Text(ready ? L("放置", "Place") : title).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Text("\(cost)").font(.system(size: 9, weight: .medium).monospacedDigit()).foregroundStyle(affordable ? Color.secondary : Color.red)
            }
            .padding(6)
        }
        .frame(width: vertical ? 112 : 78, height: vertical ? 54 : 60)
        .opacity(enabled ? 1 : 0.4)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ready ? Color.yellow : .clear, lineWidth: 2))
        .shadow(color: ready ? .yellow.opacity(0.6) : .clear, radius: 8)
        .contentShape(Rectangle())
    }
}
