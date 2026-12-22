import SwiftUI

/// 世界地图模式的进度：虚构大陆 + 占领情况，存在本机。
final class CampaignStore: ObservableObject {
    @Published var state: CampaignState?
    @Published private(set) var atlas: WorldAtlas?
    @Published private(set) var generating = false
    private static let key = "campaign.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: CampaignStore.key), let s = try? JSONDecoder().decode(CampaignState.self, from: d) {
            state = s
            DispatchQueue.global(qos: .utility).async {
                let a = WorldAtlas(seed: s.seed)
                DispatchQueue.main.async { if self.state?.seed == s.seed { self.atlas = a } }
            }
        }
    }

    var hasSave: Bool { state != nil && !(state!.won || state!.lost) }

    /// 新开战役：大陆在后台生成，好了再显示
    func newCampaign(faction: Faction, difficulty: Difficulty) {
        let seed = UInt64.random(in: 1...UInt64(Int32.max))
        generating = true
        atlas = nil; state = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let a = WorldAtlas(seed: seed)
            let home = a.countries.first { $0.faction == faction }?.id ?? 0
            var st = CampaignState(seed: seed, player: home, atlas: a, difficulty: difficulty)
            st.log.append(L("你成为\(a.countries[home].zh)的统帅。先从相邻的城市打起。", "You now lead \(a.countries[home].en). Start with a neighboring city."))
            DispatchQueue.main.async {
                self.atlas = a; self.state = st; self.generating = false
                self.save()
            }
        }
    }

    func resolve(city: Int, won: Bool) {
        guard var s = state, let a = atlas else { return }
        s.resolve(city: city, won: won, atlas: a, isZh: L10n.isZh)
        state = s
        save()
    }

    func save() {
        guard let s = state, let d = try? JSONEncoder().encode(s) else { return }
        UserDefaults.standard.set(d, forKey: CampaignStore.key)
    }
}

/// 世界地图：从整块大陆缩放到国家、再到城市，逐城作战。国家和城市全部虚构。
struct WorldMapView: View {
    @ObservedObject var store: CampaignStore
    let onBattle: (Int) -> Void
    let onExit: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var center = WPoint(WorldAtlas.widthKm / 2, WorldAtlas.heightKm / 2)
    @State private var pinchStart: CGFloat? = nil
    @State private var dragStart: WPoint? = nil
    @State private var selected: Int? = nil
    @State private var mapImage: MapLayer? = nil

    static let countryColors: [Color] = [
        Color(red: 1.0, green: 0.54, blue: 0.24), Color(red: 0.18, green: 0.78, blue: 0.94), Color(red: 0.65, green: 0.42, blue: 1.0),
        Color(red: 0.36, green: 0.77, blue: 0.35), Color(red: 1.0, green: 0.31, blue: 0.71), Color(red: 0.78, green: 0.7, blue: 0.55),
        Color(red: 1.0, green: 0.79, blue: 0.29),
    ]
    static let countryRGB: [(CGFloat, CGFloat, CGFloat)] = [(1.0, 0.54, 0.24), (0.18, 0.78, 0.94), (0.65, 0.42, 1.0), (0.36, 0.77, 0.35),
                                                           (1.0, 0.31, 0.71), (0.78, 0.7, 0.55), (1.0, 0.79, 0.29)]

    var body: some View {
        GeometryReader { geo in
            if let a = store.atlas, let s = store.state {
                // 竖屏按高度铺满（左右拖动看全图），横屏整块大陆放得下
                let portrait = geo.size.height > geo.size.width
                let base = portrait ? geo.size.height / WorldAtlas.heightKm : min(geo.size.width / WorldAtlas.widthKm, geo.size.height / WorldAtlas.heightKm)
                let k = base * zoom
                let level = WorldMapView.level(k)
                ZStack {
                    Color(red: 0.05, green: 0.13, blue: 0.2).ignoresSafeArea()
                    MapCanvas(atlas: a, state: s, image: mapImage, center: center, k: k, level: level, selected: selected)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .gesture(dragGesture(k: k))
                        .simultaneousGesture(pinchGesture())
                        .simultaneousGesture(SpatialTapGesture().onEnded { v in tap(v.location, size: geo.size, k: k, atlas: a) })
                    VStack(spacing: 0) {
                        TopBar(atlas: a, state: s, level: level, center: center, selected: selected, onExit: onExit)
                        Spacer(minLength: 0)
                        HStack(alignment: .bottom) {
                            ScaleBar(k: k)
                            Spacer()
                            ZoomButtons(zoom: $zoom)
                        }
                        .padding(.horizontal, 14).padding(.bottom, 8)
                        if let c = selected {
                            CityCard(atlas: a, state: s, city: c, onBattle: { onBattle(c) }, onFocus: { focus(c, a) }, onClose: { selected = nil })
                                .frame(maxWidth: 520)
                                .padding(.horizontal, 12).padding(.bottom, 8)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    if s.won || s.lost { EndBanner(won: s.won, onExit: onExit) }
                }
                .onAppear {
                    if mapImage == nil { WorldMapView.renderAsync(a, s) { mapImage = $0 } }
                    // 竖屏一开始镜头对准自己的首都
                    if zoom == 1 && geo.size.height > geo.size.width {
                        center = WPoint(a.cities[a.countries[s.player].capital].pos.x, WorldAtlas.heightKm / 2)
                    }
                }
                // 转屏后没缩放过就重新摆镜头：竖屏对准首都，横屏放回整块大陆中间
                .onChange(of: geo.size.height > geo.size.width) { _, nowPortrait in
                    guard zoom == 1 else { return }
                    center = nowPortrait ? WPoint(a.cities[a.countries[s.player].capital].pos.x, WorldAtlas.heightKm / 2)
                                         : WPoint(WorldAtlas.widthKm / 2, WorldAtlas.heightKm / 2)
                }
                .onChange(of: s.owner) { _, _ in WorldMapView.renderAsync(a, s) { mapImage = $0 } }
                .onChange(of: s.seed) { _, _ in mapImage = nil; WorldMapView.renderAsync(a, s) { mapImage = $0 } }
            } else {
                ZStack {
                    Color(red: 0.05, green: 0.13, blue: 0.2).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text(L("正在生成大陆…", "Shaping the continent…")).font(.headline)
                        Button(L("返回", "Back"), action: onExit).padding(.top, 8)
                    }
                    .foregroundStyle(.white)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: selected)
    }

    /// 比例尺档位：世界 → 国家 → 城市
    /// 比例尺档位按每公里多少点算，横竖屏一致
    static func level(_ k: CGFloat) -> Int { k < 0.33 ? 0 : (k < 0.75 ? 1 : 2) }

    private func dragGesture(k: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                if dragStart == nil { dragStart = center }
                guard let st = dragStart else { return }
                center = clampCenter(WPoint(st.x - Double(v.translation.width / k), st.y - Double(v.translation.height / k)))
            }
            .onEnded { _ in dragStart = nil }
    }

    private func pinchGesture() -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = zoom }
                zoom = min(14, max(1, (pinchStart ?? 1) * v.magnification))
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func clampCenter(_ p: WPoint) -> WPoint {
        WPoint(min(max(p.x, 0), WorldAtlas.widthKm), min(max(p.y, 0), WorldAtlas.heightKm))
    }

    private func tap(_ pt: CGPoint, size: CGSize, k: CGFloat, atlas: WorldAtlas) {
        var best: Int? = nil, bd: CGFloat = 30
        for c in atlas.cities {
            let sp = MapCanvas.screen(c.pos, center: center, k: k, size: size)
            let d = hypot(sp.x - pt.x, sp.y - pt.y)
            if d < bd { bd = d; best = c.id }
        }
        selected = best
    }

    private func focus(_ c: Int, _ a: WorldAtlas) {
        withAnimation(.easeInOut(duration: 0.5)) {
            center = a.cities[c].pos
            zoom = max(zoom, 6)
        }
    }

    /// 国家版图底图（360×240，后台线程画，开局和占领变化时重画一次）
    static func render(_ a: WorldAtlas, _ s: CampaignState) -> MapLayer? {
        let W = 360, H = 240
        let sx = WorldAtlas.widthKm / Double(W), sy = WorldAtlas.heightKm / Double(H)
        var hgt = [Double](repeating: 0, count: W * H)
        var owner = [Int](repeating: -1, count: W * H)
        let pts = a.cities.map { ($0.pos.x, $0.pos.y, s.owner[$0.id]) }
        for y in 0..<H {
            for x in 0..<W {
                let px = (Double(x) + 0.5) * sx, py = (Double(y) + 0.5) * sy
                let h = a.height(px, py)
                hgt[y * W + x] = h
                guard h > 0.5 else { continue }
                var best = -1, bd = Double.infinity
                for (cx, cy, o) in pts {
                    let d = (cx - px) * (cx - px) + (cy - py) * (cy - py)
                    if d < bd { bd = d; best = o }
                }
                owner[y * W + x] = best
            }
        }
        var buf = [UInt8](repeating: 255, count: W * H * 4)
        for y in 0..<H {
            for x in 0..<W {
                let i = y * W + x
                let o = owner[i]
                var r: CGFloat, g: CGFloat, b: CGFloat
                if o < 0 {
                    if hgt[i] > 0.42 { r = 0.12; g = 0.32; b = 0.42 } else { r = 0.06; g = 0.16; b = 0.25 }
                } else {
                    let rgb = countryRGB[o % countryRGB.count]
                    let border = (x > 0 && owner[i - 1] != o) || (y > 0 && owner[i - W] != o) || (x < W - 1 && owner[i + 1] != o) || (y < H - 1 && owner[i + W] != o)
                    let shade = 0.5 + min(0.25, CGFloat(hgt[i] - 0.5) * 0.6)
                    let k: CGFloat = border ? 0.25 : (o == s.player ? shade + 0.12 : shade)
                    r = rgb.0 * k + 0.08; g = rgb.1 * k + 0.07; b = rgb.2 * k + 0.05
                }
                buf[i * 4] = UInt8(min(255, r * 255)); buf[i * 4 + 1] = UInt8(min(255, g * 255)); buf[i * 4 + 2] = UInt8(min(255, b * 255))
            }
        }
        guard let provider = CGDataProvider(data: Data(buf) as CFData),
              let cg = CGImage(width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return MapLayer(image: UIImage(cgImage: cg), owner: owner.map { Int8(clamping: $0) }, w: W, h: H)
    }

    /// 在后台画底图，画好再换上，不卡界面
    static func renderAsync(_ a: WorldAtlas, _ s: CampaignState, done: @escaping (MapLayer?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let img = render(a, s)
            DispatchQueue.main.async { done(img) }
        }
    }
}

// MARK: 地图本体

private struct MapCanvas: View {
    let atlas: WorldAtlas
    let state: CampaignState
    let image: MapLayer?
    let center: WPoint
    let k: CGFloat
    let level: Int
    let selected: Int?

    static func labelFont(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy, design: .rounded) }

    static func screen(_ p: WPoint, center: WPoint, k: CGFloat, size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat(p.x - center.x) * k, y: size.height / 2 + CGFloat(p.y - center.y) * k)
    }

    var body: some View {
        Canvas { ctx, size in
            func sp(_ p: WPoint) -> CGPoint { MapCanvas.screen(p, center: center, k: k, size: size) }
            // 底图
            if let img = image?.image {
                let o = sp(WPoint(0, 0)), e = sp(WPoint(WorldAtlas.widthKm, WorldAtlas.heightKm))
                ctx.draw(Image(uiImage: img).interpolation(.medium), in: CGRect(x: o.x, y: o.y, width: e.x - o.x, height: e.y - o.y))
            }
            // 道路
            var roads = Path()
            for c in atlas.cities { for n in c.neighbors where n > c.id {
                roads.move(to: sp(c.pos)); roads.addLine(to: sp(atlas.cities[n].pos))
            } }
            ctx.stroke(roads, with: .color(.white.opacity(level == 0 ? 0.12 : 0.28)), style: StrokeStyle(lineWidth: level == 2 ? 2 : 1, dash: [4, 4]))
            // 可以进攻的路线高亮
            var front = Path()
            for c in atlas.cities where state.owner[c.id] == state.player { for n in c.neighbors where state.owner[n] != state.player {
                front.move(to: sp(c.pos)); front.addLine(to: sp(atlas.cities[n].pos))
            } }
            ctx.stroke(front, with: .color(Color(red: 1, green: 0.85, blue: 0.4).opacity(0.55)), style: StrokeStyle(lineWidth: level == 0 ? 1.2 : 2, dash: [6, 4]))
            // 国家名（世界档）：只画在本国领土看得见的那一块上，放不下就不画
            if level == 0, let layer = image {
                let cityPts = atlas.cities.map { sp($0.pos) }
                for p in layer.labelSpots(atlas: atlas, state: state, center: center, k: k, size: size, cityPts: cityPts,
                                          measure: { text, fs in
                    // 多行按行分别量，宽取最宽一行，高按行数叠
                    let lines = text.split(separator: "\n").map { ctx.resolve(Text(String($0)).font(MapCanvas.labelFont(fs))).measure(in: size) }
                    return CGSize(width: lines.map(\.width).max() ?? 0, height: lines.reduce(0) { $0 + $1.height })
                }) {
                    let f = MapCanvas.labelFont(p.size)
                    let lines = p.text.split(separator: "\n").map(String.init)
                    let lh = p.size * 1.2
                    for (i, line) in lines.enumerated() {
                        let at = CGPoint(x: p.at.x, y: p.at.y + (CGFloat(i) - CGFloat(lines.count - 1) / 2) * lh)
                        var shadow = ctx
                        shadow.opacity = 0.55
                        shadow.draw(Text(line).font(f).foregroundStyle(.black), at: CGPoint(x: at.x + 1, y: at.y + 1.5))
                        ctx.draw(Text(line).font(f).foregroundStyle(.white), at: at)
                    }
                }
            }
            // 城市
            for c in atlas.cities {
                let p = sp(c.pos)
                guard p.x > -40 && p.y > -40 && p.x < size.width + 40 && p.y < size.height + 40 else { continue }
                let o = state.owner[c.id]
                let col = WorldMapView.countryColors[o % WorldMapView.countryColors.count]
                let r: CGFloat = (c.capital ? 7 : 4.5) * (level == 2 ? 1.6 : (level == 1 ? 1.25 : 1))
                if let left = state.threats[c.id] {
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r - 6, y: p.y - r - 6, width: (r + 6) * 2, height: (r + 6) * 2)), with: .color(.red), lineWidth: 2.5)
                    if level > 0 { ctx.draw(Text(L("反攻 \(left)", "Siege \(left)")).font(.caption2.weight(.bold)).foregroundStyle(.red), at: CGPoint(x: p.x, y: p.y + r + 16)) }
                }
                if state.canAttack(c.id, atlas) {
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r - 4, y: p.y - r - 4, width: (r + 4) * 2, height: (r + 4) * 2)), with: .color(Color(red: 1, green: 0.85, blue: 0.4)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                }
                if c.capital {
                    var star = Path()
                    for i in 0..<10 {
                        let a = -Double.pi / 2 + Double(i) * .pi / 5
                        let rr = i % 2 == 0 ? r * 1.4 : r * 0.6
                        let q = CGPoint(x: p.x + CGFloat(cos(a)) * rr, y: p.y + CGFloat(sin(a)) * rr)
                        if i == 0 { star.move(to: q) } else { star.addLine(to: q) }
                    }
                    star.closeSubpath()
                    ctx.fill(star, with: .color(col)); ctx.stroke(star, with: .color(.white), lineWidth: 1.2)
                } else {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(col))
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(o == state.player ? 1 : 0.6)), lineWidth: o == state.player ? 1.6 : 1)
                }
                if c.id == selected {
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r - 9, y: p.y - r - 9, width: (r + 9) * 2, height: (r + 9) * 2)), with: .color(.white), lineWidth: 2)
                }
                if level >= 1 {
                    let label = Text(L(c.zh, c.en)).font(.system(size: level == 2 ? 13 : 11, weight: c.capital ? .bold : .semibold)).foregroundStyle(.white)
                    ctx.draw(label, at: CGPoint(x: p.x, y: p.y - r - 10))
                }
                if level == 2 {
                    let info = Text(L(c.terrain.zh, c.terrain.en) + " · " + String(repeating: "★", count: c.tier)).font(.system(size: 10)).foregroundStyle(.white.opacity(0.75))
                    ctx.draw(info, at: CGPoint(x: p.x, y: p.y + r + 10))
                }
            }
        }
    }
}

// MARK: 顶栏、比例尺、缩放、城市卡片

private struct TopBar: View {
    let atlas: WorldAtlas
    let state: CampaignState
    let level: Int
    let center: WPoint
    let selected: Int?
    let onExit: () -> Void

    var body: some View {
        let mine = state.owner.filter { $0 == state.player }.count
        let here = atlas.countryAt(center.x, center.y, owners: state.owner)
        let levelName = [L("世界", "World"), L("国家", "Country"), L("城市", "City")][level]
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: onExit) { Image(systemName: "chevron.left").font(.headline).frame(width: 40, height: 40) }
                    .liveGlass(.circle, tint: nil).pressBounce()
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("世界地图 · 第 \(state.turn) 回合", "World map · Turn \(state.turn)")).font(.headline)
                    Text(L("\(atlas.countries[state.player].zh) · \(mine)/\(atlas.cities.count) 座城", "\(atlas.countries[state.player].en) · \(mine)/\(atlas.cities.count) cities"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text(levelName).font(.caption.weight(.bold))
                if level >= 1, here >= 0 {
                    Image(systemName: "chevron.right").font(.caption2)
                    Text(L(atlas.countries[here].zh, atlas.countries[here].en)).font(.caption)
                }
                if level >= 2, let s = selected {
                    Image(systemName: "chevron.right").font(.caption2)
                    Text(L(atlas.cities[s].zh, atlas.cities[s].en)).font(.caption)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .drawnGlass(Capsule())
            if let last = state.log.last {
                Text(last).font(.caption).lineLimit(2)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .drawnGlass(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 14).padding(.top, 6)
    }
}

private struct ScaleBar: View {
    let k: CGFloat     // 每公里多少点
    var body: some View {
        let nice: [Double] = [20, 50, 100, 200, 500, 1000, 2000]
        let km = nice.first { CGFloat($0) * k >= 70 } ?? 2000
        let w = CGFloat(km) * k
        VStack(alignment: .leading, spacing: 3) {
            Text(L("\(Int(km)) 公里", "\(Int(km)) km")).font(.caption2.weight(.semibold))
            ZStack(alignment: .leading) {
                Rectangle().fill(.white).frame(width: w, height: 3)
                HStack(spacing: 0) {
                    Rectangle().fill(.white).frame(width: 2, height: 9)
                    Spacer(minLength: 0)
                    Rectangle().fill(.white).frame(width: 2, height: 9)
                }
                .frame(width: w)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .drawnGlass(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct ZoomButtons: View {
    @Binding var zoom: CGFloat
    var body: some View {
        VStack(spacing: 8) {
            Button { withAnimation(.easeInOut(duration: 0.3)) { zoom = min(14, zoom * 1.8) } } label: { Image(systemName: "plus").frame(width: 40, height: 40) }
                .liveGlass(.circle, tint: nil).pressBounce()
            Button { withAnimation(.easeInOut(duration: 0.3)) { zoom = max(1, zoom / 1.8) } } label: { Image(systemName: "minus").frame(width: 40, height: 40) }
                .liveGlass(.circle, tint: nil).pressBounce()
        }
        .foregroundStyle(.white)
    }
}

private struct CityCard: View {
    let atlas: WorldAtlas
    let state: CampaignState
    let city: Int
    let onBattle: () -> Void
    let onFocus: () -> Void
    let onClose: () -> Void

    var body: some View {
        let c = atlas.cities[city]
        let o = state.owner[city]
        let co = atlas.countries[o]
        let mine = o == state.player
        let canAttack = state.canAttack(city, atlas)
        let threat = state.threats[city]
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L(c.zh, c.en)).font(.title3.weight(.bold))
                if c.capital { Text(L("首都", "Capital")).font(.caption.weight(.bold)).padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(.yellow.opacity(0.3))) }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.subheadline.weight(.bold)).frame(width: 30, height: 30) }
            }
            HStack(spacing: 6) {
                co.faction.emblem.resizable().frame(width: 20, height: 20)
                Text(L(co.zh, co.en) + " · " + co.faction.name).font(.subheadline).foregroundStyle(WorldMapView.countryColors[o % WorldMapView.countryColors.count])
            }
            HStack(spacing: 14) {
                Label(L(c.terrain.zh, c.terrain.en), systemImage: c.terrain.symbol)
                Label(L("\(c.population) 万人", "\(c.population)0k"), systemImage: "person.2.fill")
                Label(String(repeating: "★", count: c.tier), systemImage: "shield.fill")
            }
            .font(.caption).foregroundStyle(.secondary)
            Group {
                if let t = threat { Text(L("\(atlas.countries[enemyNear(c)].zh)正在反攻，\(t) 回合内去守城，不然会失守。", "Under attack. Defend within \(t) turns or it falls.")) }
                else if mine { Text(L("我方城市。", "Our city.")) }
                else if canAttack { Text(L("和我方城市相邻，可以进攻。地图按这座城的地形生成。", "Next to our territory. The battle map follows this city's terrain.")) }
                else { Text(L("先打下和它相邻的城市，才能进攻这里。", "Take a neighboring city first.")) }
            }
            .font(.caption)
            HStack(spacing: 10) {
                if threat != nil {
                    Button(action: onBattle) { Label(L("去守城", "Defend"), systemImage: "shield.lefthalf.filled").frame(maxWidth: .infinity).padding(.vertical, 12) }
                        .liveGlass(.capsule, tint: .red).pressBounce()
                } else if canAttack {
                    Button(action: onBattle) { Label(L("进攻", "Attack"), systemImage: "flag.fill").frame(maxWidth: .infinity).padding(.vertical, 12) }
                        .liveGlass(.capsule, tint: co.faction.uiColor).pressBounce()
                }
                Button(action: onFocus) { Label(L("放大", "Zoom in"), systemImage: "plus.magnifyingglass").padding(.vertical, 12).padding(.horizontal, 14) }
                    .liveGlass(.capsule, tint: nil).pressBounce()
            }
            .foregroundStyle(.white)
        }
        .padding(16)
        .drawnGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func enemyNear(_ c: WCity) -> Int { c.neighbors.map { state.owner[$0] }.first { $0 != state.player } ?? 0 }
}

private struct EndBanner: View {
    let won: Bool
    let onExit: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: won ? "crown.fill" : "flag.slash.fill").font(.system(size: 44)).foregroundStyle(won ? .yellow : .red)
            Text(won ? L("统一大陆！", "The continent is yours!") : L("首都失守，战役结束", "Capital lost. Campaign over")).font(.title2.weight(.bold))
            Button(action: onExit) { Text(L("回到主菜单", "Main menu")).padding(.horizontal, 22).padding(.vertical, 12) }
                .liveGlass(.capsule, tint: nil).pressBounce()
        }
        .padding(28)
        .drawnGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

// MARK: 版图底图 + 国名摆放

/// 底图和每个格子归哪国（同一份 360×240 网格），国名据此只落在本国领土上。
struct MapLayer {
    let image: UIImage
    let owner: [Int8]
    let w: Int
    let h: Int

    struct Spot { let text: String; let size: CGFloat; let at: CGPoint }

    func ownerAt(_ x: Double, _ y: Double) -> Int {
        let gx = Int(x / WorldAtlas.widthKm * Double(w)), gy = Int(y / WorldAtlas.heightKm * Double(h))
        guard gx >= 0, gy >= 0, gx < w, gy < h else { return -1 }
        return Int(owner[gy * w + gx])
    }

    /// 每个国家找一处：标签整块都压在本国可见领土上、不碰城市点，尽量靠近可见领土的中心。
    func labelSpots(atlas: WorldAtlas, state: CampaignState, center: WPoint, k: CGFloat, size: CGSize,
                    cityPts: [CGPoint], measure: (String, CGFloat) -> CGSize) -> [Spot] {
        let kd = Double(k)
        func world(_ p: CGPoint) -> (Double, Double) {
            (center.x + Double(p.x - size.width / 2) / kd, center.y + Double(p.y - size.height / 2) / kd)
        }
        func own(_ p: CGPoint) -> Int { let q = world(p); return ownerAt(q.0, q.1) }
        // 屏幕上每 6pt 取一个点，按国家归堆
        let step: CGFloat = 6, margin: CGFloat = 10
        let top: CGFloat = min(150, size.height * 0.3), bottom = size.height - 90   // 避开顶栏、提示条、比例尺和缩放按钮
        var cells = [Int: [CGPoint]]()
        var y = top
        while y <= bottom {
            var x = margin
            while x <= size.width - margin {
                let p = CGPoint(x: x, y: y), o = own(p)
                if o >= 0 { cells[o, default: []].append(p) }
                x += step
            }
            y += step
        }
        var out = [Spot]()
        for co in atlas.countries where state.alive(co.id) {
            guard let pts = cells[co.id], pts.count >= 12 else { continue }
            let name = L(co.zh, co.en)
            // 先试 14pt 一行；放不下换 11pt，再放不下拆成两行；都放不下就不画
            var variants: [(String, CGFloat)] = [(name, 14), (name, 11)]
            if let sp = name.firstIndex(of: " ") { variants.append((name.replacingCharacters(in: sp...sp, with: "\n"), 11)) }
            let cx = pts.reduce(0) { $0 + $1.x } / CGFloat(pts.count), cy = pts.reduce(0) { $0 + $1.y } / CGFloat(pts.count)
            let order = pts.sorted { hypot($0.x - cx, $0.y - cy) < hypot($1.x - cx, $1.y - cy) }.prefix(400)
            for (text, fs) in variants {
                let sz = measure(text, fs)
                let hw = sz.width / 2 + 4, hh = sz.height / 2 + 2
                let pad: CGFloat = fs >= 14 ? 9 : 6
                func fits(_ c: CGPoint) -> Bool {
                    guard c.x - hw >= margin, c.x + hw <= size.width - margin, c.y - hh >= top - 10, c.y + hh <= bottom + 10 else { return false }
                    // 标签四周和中线采样，全部都得是本国领土
                    for fx in stride(from: -1.0, through: 1.0, by: 0.25) {
                        for fy in [-1.0, 0, 1.0] {
                            if own(CGPoint(x: c.x + hw * CGFloat(fx), y: c.y + hh * CGFloat(fy))) != co.id { return false }
                        }
                    }
                    // 不压城市点（留出星标和圈的位置）
                    for q in cityPts where abs(q.x - c.x) < hw + pad && abs(q.y - c.y) < hh + pad { return false }
                    // 不和已经放好的国名挤在一起
                    for o in out where abs(o.at.x - c.x) < hw + 40 && abs(o.at.y - c.y) < hh + 10 { return false }
                    return true
                }
                if let best = order.first(where: fits) { out.append(Spot(text: text, size: fs, at: best)); break }
            }
        }
        return out
    }
}
