import SpriteKit
import UIKit
import CoreImage

/// 用代码画的贴图：开局生成一次，之后所有同类精灵共用一张，SpriteKit 会合批绘制。
final class TextureBank {
    static let cell: CGFloat = 24            // 1 格 = 24 pt
    private var cache: [String: SKTexture] = [:]
    private let scale: CGFloat = 3

    static let teamColors: [UIColor] = [UIColor(white: 1, alpha: 1), UIColor(red: 1, green: 0.27, blue: 0.27, alpha: 1)]

    func color(_ f: Faction) -> UIColor { UIColor(red: f.color.0, green: f.color.1, blue: f.color.2, alpha: 1) }

    private func make(_ key: String, _ size: CGSize, _ draw: (CGContext, CGRect) -> Void) -> SKTexture {
        if let t = cache[key] { return t }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = scale
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in draw(ctx.cgContext, CGRect(origin: .zero, size: size)) }
        let t = SKTexture(image: img)
        cache[key] = t
        return t
    }

    // MARK: 3D 预渲染精灵（scripts/art/render.py 生成，放在 Assets.xcassets 的 F0…F4 / Misc 图集里）

    static let spriteDirs = 16
    /// 建筑图：宽 = 占地 × bldW，高 = 占地 × bldH，占地中心在纵向 bldAnchorY 处
    static let bldW: CGFloat = 1.24, bldH: CGFloat = 1.62, bldAnchorY: CGFloat = 0.38
    private var atlases: [Int: SKTextureAtlas] = [:]
    private var atlasNames: [Int: Set<String>] = [:]
    private var frameCache: [String: [SKTexture]] = [:]

    private func atlas(_ f: Faction) -> (SKTextureAtlas, Set<String>) {
        if let a = atlases[f.rawValue], let n = atlasNames[f.rawValue] { return (a, n) }
        let a = SKTextureAtlas(named: "F\(f.rawValue)")
        let n = Set(a.textureNames.map { ($0 as NSString).deletingPathExtension.replacingOccurrences(of: "@3x", with: "") })
        atlases[f.rawValue] = a; atlasNames[f.rawValue] = n
        return (a, n)
    }

    /// 开局把这局用到的阵营图集提前载进显存，避免第一次出兵卡一下
    func preload(_ factions: [Faction], done: @escaping () -> Void) {
        let list = Array(Set(factions)).map { atlas($0).0 } + [miscAtlas, fxAtlas, propAtlas]
        SKTextureAtlas.preloadTextureAtlases(list, withCompletionHandler: done)
    }

    private lazy var miscAtlas = SKTextureAtlas(named: "Misc")
    private lazy var miscNames: Set<String> = Set(miscAtlas.textureNames.map { ($0 as NSString).deletingPathExtension.replacingOccurrences(of: "@3x", with: "") })

    static func roleName(_ r: UnitRole) -> String {
        switch r {
        case .harvester: return "harvester"
        case .infantry, .decoy: return "infantry"
        case .antiArmor: return "antiArmor"
        case .tank: return "tank"
        case .artillery: return "artillery"
        case .special: return "special"
        case .commander: return "commander"
        }
    }

    /// 16 个朝向的单位图；第 k 张朝向 k × 22.5°（0 = 向右，逆时针）。没有图时返回 nil，用代码画的兜底。
    func unitFrames(_ d: UnitDef) -> [SKTexture]? {
        let key = "\(d.faction.rawValue)-\(TextureBank.roleName(d.role))"
        if let c = frameCache[key] { return c }
        let (a, names) = atlas(d.faction)
        var out: [SKTexture] = []
        for k in 0..<TextureBank.spriteDirs {
            let n = String(format: "u%d-%@-%02d", d.faction.rawValue, TextureBank.roleName(d.role), k)
            guard names.contains(n) else { return nil }
            out.append(a.textureNamed(n))
        }
        frameCache[key] = out
        return out
    }

    func buildingSprite(_ d: BuildingDef) -> SKTexture? {
        let n = "b\(d.faction.rawValue)-\(TextureBank.buildingName(d.kind))"
        let (a, names) = atlas(d.faction)
        return names.contains(n) ? a.textureNamed(n) : nil
    }

    static func buildingName(_ k: BuildingKind) -> String {
        ["hq", "power", "refinery", "barracks", "factory", "turret", "radar", "tech"][k.rawValue]
    }

    // MARK: 代码生成的素材（scripts/art/procgen.py 和 render.py 的 props）

    static let factionKey = ["bastion", "tide", "echo", "canopy", "neon"]
    private lazy var fxAtlas = SKTextureAtlas(named: "FX")
    private lazy var propAtlas = SKTextureAtlas(named: "Props")
    lazy var boomFrames: [SKTexture] = (0..<8).map { fxAtlas.textureNamed("boom\($0)") }
    lazy var scorch: SKTexture = fxAtlas.textureNamed("scorch")
    lazy var smoke: SKTexture = fxAtlas.textureNamed("smoke")
    lazy var shock: SKTexture = fxAtlas.textureNamed("shock")
    lazy var spark: SKTexture = fxAtlas.textureNamed("spark")
    private lazy var projectiles: [SKTexture] = TextureBank.factionKey.map { fxAtlas.textureNamed("proj-\($0)") }
    func projectile(_ f: Faction) -> SKTexture { projectiles[f.rawValue] }
    private lazy var props: [SKTexture] = (0..<8).map { propAtlas.textureNamed("prop\($0)") }
    func prop(_ i: Int) -> SKTexture { props[((i % 8) + 8) % 8] }

    /// 建造栏用的小图：直接取 3D 渲染的精灵（建筑整张，单位取朝向左下的那一帧）
    private static var iconCache: [String: UIImage] = [:]
    func buildingIcon(_ d: BuildingDef) -> UIImage? {
        let key = "b\(d.faction.rawValue)-\(d.kind.rawValue)"
        if let c = TextureBank.iconCache[key] { return c }
        guard let t = buildingSprite(d) else { return nil }
        let img = UIImage(cgImage: t.cgImage(), scale: 3, orientation: .up)
        TextureBank.iconCache[key] = img
        return img
    }
    func unitIcon(_ d: UnitDef) -> UIImage? {
        let key = "u\(d.faction.rawValue)-\(d.role.rawValue)"
        if let c = TextureBank.iconCache[key] { return c }
        guard let f = unitFrames(d), f.count == TextureBank.spriteDirs else { return nil }
        let img = UIImage(cgImage: f[TextureBank.frameIndex(-Double.pi * 0.75)].cgImage(), scale: 3, orientation: .up)
        TextureBank.iconCache[key] = img
        return img
    }

    func oreSprite(_ i: Int) -> SKTexture? {
        let n = "ore\(((i % 3) + 3) % 3)"
        return miscNames.contains(n) ? miscAtlas.textureNamed(n) : nil
    }

    static func frameIndex(_ angle: Double) -> Int {
        let step = 2 * Double.pi / Double(spriteDirs)
        var k = Int((angle / step).rounded()) % spriteDirs
        if k < 0 { k += spriteDirs }
        return k
    }

    /// 脚下的敌我光圈（压扁的椭圆，和相机仰角一致）
    lazy var teamDisc: SKTexture = make("teamdisc", CGSize(width: 64, height: 50)) { c, rect in
        let colors = [UIColor.white.withAlphaComponent(0.0).cgColor, UIColor.white.withAlphaComponent(0.9).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.55, 0.82, 1])!
        c.saveGState()
        c.scaleBy(x: 1, y: rect.height / rect.width)
        c.drawRadialGradient(g, startCenter: CGPoint(x: rect.midX, y: rect.midX), startRadius: 0, endCenter: CGPoint(x: rect.midX, y: rect.midX), endRadius: rect.width / 2, options: [])
        c.restoreGState()
    }

    /// 建筑占地四角的敌我标记
    lazy var corners: SKTexture = make("corners", CGSize(width: 48, height: 48)) { c, rect in
        c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(3); c.setLineCap(.round)
        let r = rect.insetBy(dx: 2, dy: 2), l: CGFloat = 10
        for (p, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                            (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
            c.move(to: CGPoint(x: p.x + dx * l, y: p.y)); c.addLine(to: p); c.addLine(to: CGPoint(x: p.x, y: p.y + dy * l))
        }
        c.strokePath()
    }

    static let friendTint = UIColor(red: 0.45, green: 0.95, blue: 1.0, alpha: 1)
    static let foeTint = UIColor(red: 1.0, green: 0.3, blue: 0.3, alpha: 1)

    // MARK: 单位（朝上画，旋转交给 zRotation）

    func unit(_ d: UnitDef, team: Int) -> SKTexture {
        let r = CGFloat(d.radius) * TextureBank.cell
        let s = CGSize(width: r * 2 + 6, height: r * 2 + 6)
        let role = d.role == .decoy ? UnitRole.infantry : d.role
        let key = "u\(d.faction.rawValue)-\(role.rawValue)-\(team)"
        let body = color(d.faction)
        let team = TextureBank.teamColors[team]
        return make(key, s) { c, rect in
            let cx = rect.midX, cy = rect.midY
            c.setLineWidth(1.6)
            c.setStrokeColor(team.cgColor)
            func dark(_ k: CGFloat) -> CGColor { body.withAlphaComponent(1).mixed(with: .black, k).cgColor }
            switch role {
            case .infantry, .antiArmor:
                c.setFillColor(body.cgColor)
                c.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                c.strokeEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                c.setFillColor(dark(0.5))
                let gw: CGFloat = role == .antiArmor ? 3.2 : 1.8
                c.fill(CGRect(x: cx - gw / 2, y: cy - r - 3, width: gw, height: r + 3))
            case .tank, .special where d.faction == .bastion || d.faction == .echo:
                let w = r * 1.5, h = r * 1.9
                let path = UIBezierPath(roundedRect: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), cornerRadius: 3).cgPath
                c.setFillColor(dark(0.35)); c.addPath(path); c.fillPath()
                c.setFillColor(body.cgColor)
                c.fill(CGRect(x: cx - w / 2 + 2, y: cy - h / 2 + 2, width: w - 4, height: h - 4))
                c.addPath(path); c.strokePath()
                c.setFillColor(dark(0.2))
                c.fillEllipse(in: CGRect(x: cx - r * 0.45, y: cy - r * 0.45, width: r * 0.9, height: r * 0.9))
                c.fill(CGRect(x: cx - 1.6, y: cy - h / 2 - 3, width: 3.2, height: h / 2 + 3))
                if role == .special && d.faction == .echo {
                    c.setStrokeColor(UIColor.white.withAlphaComponent(0.7).cgColor)
                    c.strokeEllipse(in: CGRect(x: cx - r * 0.8, y: cy - r * 0.8, width: r * 1.6, height: r * 1.6))
                }
                if role == .special && d.faction == .bastion {
                    c.setFillColor(UIColor.white.withAlphaComponent(0.5).cgColor)
                    c.fill(CGRect(x: cx - w / 2 + 3, y: cy + h / 2 - 6, width: w - 6, height: 3))
                }
            case .tank, .special:
                // 其余阵营的特色单位各有外形
                c.setFillColor(body.cgColor)
                switch d.faction {
                case .tide:
                    let p = UIBezierPath(ovalIn: CGRect(x: cx - r * 0.6, y: cy - r, width: r * 1.2, height: r * 2)).cgPath
                    c.addPath(p); c.fillPath(); c.addPath(p); c.strokePath()
                case .canopy:
                    let p = UIBezierPath()
                    for i in 0..<10 {
                        let a = CGFloat(i) / 10 * .pi * 2
                        let rr = i % 2 == 0 ? r : r * 0.6
                        let pt = CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    p.close(); c.addPath(p.cgPath); c.fillPath(); c.addPath(p.cgPath); c.strokePath()
                default:
                    let p = UIBezierPath()
                    for i in 0..<10 {
                        let a = CGFloat(i) / 10 * .pi * 2 - .pi / 2
                        let rr = i % 2 == 0 ? r : r * 0.45
                        let pt = CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr)
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    p.close(); c.addPath(p.cgPath); c.fillPath(); c.addPath(p.cgPath); c.strokePath()
                }
                c.setFillColor(dark(0.4))
                c.fill(CGRect(x: cx - 1.4, y: cy - r - 2, width: 2.8, height: r * 0.8))
            case .artillery:
                let w = r * 1.4, h = r * 1.6
                c.setFillColor(body.cgColor)
                c.fill(CGRect(x: cx - w / 2, y: cy - h / 2 + 2, width: w, height: h))
                c.stroke(CGRect(x: cx - w / 2, y: cy - h / 2 + 2, width: w, height: h))
                c.setFillColor(dark(0.45))
                c.fill(CGRect(x: cx - 1.8, y: cy - r - 3, width: 3.6, height: r * 1.3))
            case .harvester:
                let w = r * 1.7, h = r * 1.8
                let path = UIBezierPath(roundedRect: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), cornerRadius: 4).cgPath
                c.setFillColor(dark(0.25)); c.addPath(path); c.fillPath()
                c.setFillColor(UIColor(red: 1, green: 0.83, blue: 0.42, alpha: 0.85).cgColor)
                for i in 0..<3 { c.fill(CGRect(x: cx - w / 2 + 3, y: cy - h / 2 + 4 + CGFloat(i) * (h - 8) / 3, width: w - 6, height: (h - 8) / 3 - 2)) }
                c.addPath(path); c.strokePath()
            case .commander:
                c.setFillColor(body.withAlphaComponent(0.35).cgColor)
                c.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
                c.setFillColor(body.cgColor)
                c.fillEllipse(in: rect.insetBy(dx: 4, dy: 4))
                c.setLineWidth(2.2)
                c.strokeEllipse(in: rect.insetBy(dx: 4, dy: 4))
                let name = GameData.commander(d.faction).zh
                let ch = String(name.prefix(1)) as NSString
                let font = UIFont.systemFont(ofSize: r * 1.05, weight: .black)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black.withAlphaComponent(0.8)]
                let sz = ch.size(withAttributes: attrs)
                UIGraphicsPushContext(c)
                ch.draw(at: CGPoint(x: cx - sz.width / 2, y: cy - sz.height / 2), withAttributes: attrs)
                UIGraphicsPopContext()
                c.setFillColor(team.cgColor)
                c.fill(CGRect(x: cx - 1.5, y: 0, width: 3, height: 4))
            case .decoy:
                break
            }
        }
    }

    // MARK: 建筑

    func building(_ d: BuildingDef, team: Int) -> SKTexture {
        let side = CGFloat(d.size) * TextureBank.cell
        let key = "b\(d.faction.rawValue)-\(d.kind.rawValue)-\(team)"
        let body = color(d.faction)
        let teamC = TextureBank.teamColors[team]
        return make(key, CGSize(width: side, height: side)) { c, rect in
            let inset = rect.insetBy(dx: 2, dy: 2)
            let path = UIBezierPath(roundedRect: inset, cornerRadius: d.size == 1 ? 6 : 8).cgPath
            c.setFillColor(UIColor(red: 0.27, green: 0.24, blue: 0.21, alpha: 1).cgColor)
            c.addPath(path); c.fillPath()
            c.setFillColor(body.withAlphaComponent(0.55).cgColor)
            c.addPath(UIBezierPath(roundedRect: inset.insetBy(dx: 3, dy: 3), cornerRadius: 6).cgPath); c.fillPath()
            c.setStrokeColor(teamC.cgColor); c.setLineWidth(2)
            c.addPath(path); c.strokePath()
            if let img = UIImage(named: "emblem-" + TextureBank.factionKey[d.faction.rawValue]) {
                let e = side * 0.6
                UIGraphicsPushContext(c)
                img.draw(in: CGRect(x: rect.midX - e / 2, y: rect.midY - e / 2, width: e, height: e))
                UIGraphicsPopContext()
            }
        }
    }

    // MARK: 杂项

    lazy var ore: SKTexture = make("ore", CGSize(width: 20, height: 20)) { c, rect in
        let cx = rect.midX, cy = rect.midY
        let colors = [UIColor(red: 1, green: 0.88, blue: 0.5, alpha: 1), UIColor(red: 1, green: 0.75, blue: 0.3, alpha: 1)]
        for (i, off) in [CGPoint(x: -4, y: 2), CGPoint(x: 3, y: -3), CGPoint(x: 4, y: 4)].enumerated() {
            let p = UIBezierPath()
            p.move(to: CGPoint(x: cx + off.x, y: cy + off.y - 6))
            p.addLine(to: CGPoint(x: cx + off.x + 3.5, y: cy + off.y))
            p.addLine(to: CGPoint(x: cx + off.x, y: cy + off.y + 5))
            p.addLine(to: CGPoint(x: cx + off.x - 3.5, y: cy + off.y))
            p.close()
            c.setFillColor(colors[i % 2].cgColor)
            c.addPath(p.cgPath); c.fillPath()
        }
    }

    lazy var dot: SKTexture = make("dot", CGSize(width: 16, height: 16)) { c, rect in
        c.setFillColor(UIColor.white.cgColor); c.fillEllipse(in: rect)
    }

    lazy var glow: SKTexture = make("glow", CGSize(width: 64, height: 64)) { c, rect in
        let colors = [UIColor.white.withAlphaComponent(1).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width / 2, options: [])
    }

    lazy var ring: SKTexture = make("ring", CGSize(width: 64, height: 64)) { c, rect in
        c.setStrokeColor(UIColor.white.cgColor); c.setLineWidth(3)
        c.strokeEllipse(in: rect.insetBy(dx: 3, dy: 3))
    }

    lazy var pixel: SKTexture = make("pixel", CGSize(width: 4, height: 4)) { c, rect in
        c.setFillColor(UIColor.white.cgColor); c.fill(rect)
    }

    // MARK: 地形

    /// 整张地图预渲染成一张图（每格 8 像素），之后不再重画
    static func dune(_ x: Int, _ y: Int) -> Double {
        let fx = Double(x), fy = Double(y)
        let warp: Double = sin(fy * 0.17 + fx * 0.05) * 1.8
        let a: Double = sin((fx * 0.8 + fy * 0.45) * 0.42 + warp) * 0.055
        let b: Double = sin(fx * 0.13 - fy * 0.21) * 0.03
        return a + b
    }

    static func groundColor(_ t: Terrain, _ n: CGFloat) -> UIColor {
        switch t {
        case .sand:
            let r: CGFloat = 0.74 + n, g: CGFloat = 0.58 + n * 0.9, b: CGFloat = 0.37 + n * 0.7
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        case .rock:
            let k: CGFloat = n * 0.5
            return UIColor(red: 0.45 + k, green: 0.39 + k, blue: 0.34 + k, alpha: 1)
        case .water:
            let k: CGFloat = n * 0.4
            return UIColor(red: 0.07, green: 0.30 + k, blue: 0.44 + k, alpha: 1)
        case .shallow:
            let k: CGFloat = n * 0.4
            return UIColor(red: 0.27, green: 0.56 + k, blue: 0.58 + k, alpha: 1)
        }
    }

    private static func drawTerrainBase(_ ctx: UIGraphicsImageRendererContext, _ m: GameMap, _ px: Int, _ x0: Int, _ y0: Int, _ w: Int, _ h: Int) {
        let c = ctx.cgContext
        for y in y0..<(y0 + h) {
            for x in x0..<(x0 + w) {
                let cx = clamp(x, m.ox, m.ox + m.width - 1), cy = clamp(y, m.oy, m.oy + m.height - 1)
                let tt = m.terrain[m.idx(cx, cy)]
                let jitter = (GameMap.hash(x, y, 77) - 0.5) * 0.02
                let n = CGFloat(TextureBank.dune(x, y) + jitter)
                c.setFillColor(TextureBank.groundColor(tt, n).cgColor)
                c.fill(CGRect(x: (x - x0) * px, y: (y0 + h - 1 - y) * px, width: px, height: px))
            }
        }
    }

    private static func drawTerrainDetails(_ ctx: UIGraphicsImageRendererContext, _ m: GameMap, _ px: Int, _ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ pad: Int, _ blurred: CGImage?) {
        func t(_ x: Int, _ y: Int) -> Terrain? { m.inBounds(x, y) ? m.terrain[m.idx(x, y)] : nil }
        func wet(_ v: Terrain?) -> Bool { v == .water || v == .shallow }
        var rng = RNG(seed: UInt64(bitPattern: Int64(x0 &* 73856093 ^ y0 &* 19349663)) ^ m.seed)
        let c = ctx.cgContext
        let W = w * px, H = h * px
        if let b = blurred {
            // 模糊图比这块多出 pad 格的边，用来让相邻地块接缝处一致
            let pp = CGFloat(pad * px)
            c.saveGState(); c.translateBy(x: 0, y: CGFloat(H)); c.scaleBy(x: 1, y: -1)
            c.draw(b, in: CGRect(x: -pp, y: -pp, width: CGFloat(W) + 2 * pp, height: CGFloat(H) + 2 * pp)); c.restoreGState()
        }
        let P = CGFloat(px)
        func rect(_ x: Int, _ y: Int) -> CGRect { CGRect(x: CGFloat(x - x0) * P, y: CGFloat(y0 + h - 1 - y) * P, width: P, height: P) }
        for y in y0..<(y0 + h) {
            for x in x0..<(x0 + w) {
                guard m.inBounds(x, y) else { continue }
                let tt = m.terrain[m.idx(x, y)]
                let r = rect(x, y)
            switch tt {
                case .sand:
                    // 挨着水的沙子是湿的
                    if wet(t(x + 1, y)) || wet(t(x - 1, y)) || wet(t(x, y + 1)) || wet(t(x, y - 1)) {
                        c.setFillColor(UIColor(red: 0.35, green: 0.25, blue: 0.15, alpha: 0.22).cgColor)
                        c.fill(r.insetBy(dx: -1, dy: -1))
                    }
                    if rng.chance(0.22) {
                        // 风纹：一小段浅色弧线
                        c.setStrokeColor(UIColor(white: 1, alpha: 0.10).cgColor); c.setLineWidth(1)
                        let ox = r.minX + CGFloat(rng.range(1, 6)), oy = r.minY + CGFloat(rng.range(2, 10))
                        c.move(to: CGPoint(x: ox, y: oy))
                        c.addQuadCurve(to: CGPoint(x: ox + 8, y: oy - 1), control: CGPoint(x: ox + 4, y: oy - 3))
                        c.strokePath()
                    }
                case .water, .shallow:
                    // 岸边白色浪花
                    c.setStrokeColor(UIColor(red: 0.92, green: 0.98, blue: 1, alpha: tt == .water ? 0.55 : 0.4).cgColor)
                    c.setLineWidth(1.6)
                    let nb: [(Int, Int, CGPoint, CGPoint)] = [
                        (0, 1, CGPoint(x: r.minX, y: r.minY + 1), CGPoint(x: r.maxX, y: r.minY + 1)),
                        (0, -1, CGPoint(x: r.minX, y: r.maxY - 1), CGPoint(x: r.maxX, y: r.maxY - 1)),
                        (1, 0, CGPoint(x: r.maxX - 1, y: r.minY), CGPoint(x: r.maxX - 1, y: r.maxY)),
                        (-1, 0, CGPoint(x: r.minX + 1, y: r.minY), CGPoint(x: r.minX + 1, y: r.maxY))]
                    for (dx, dy, a, b) in nb {
                        if let o = t(x + dx, y + dy), !wet(o) || (tt == .water && o == .shallow) {
                            c.move(to: a); c.addLine(to: b)
                        }
                    }
                    c.strokePath()
                    if tt == .water && rng.chance(0.12) {
                        c.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor); c.setLineWidth(1)
                        let ox = r.minX + 2, oy = r.midY
                        c.move(to: CGPoint(x: ox, y: oy)); c.addQuadCurve(to: CGPoint(x: ox + 8, y: oy), control: CGPoint(x: ox + 4, y: oy - 3))
                        c.strokePath()
                    }
                case .rock:
                    // 岩顶亮一点，南面是暗的崖壁，下面投影
                    c.setFillColor(UIColor(white: 1, alpha: 0.10).cgColor)
                    c.fill(r.insetBy(dx: 1, dy: 1))
                    if t(x, y - 1) != .rock {
                        c.setFillColor(UIColor(red: 0.18, green: 0.14, blue: 0.12, alpha: 0.85).cgColor)
                        c.fill(CGRect(x: r.minX, y: r.maxY - P * 0.38, width: P, height: P * 0.38))
                        c.setFillColor(UIColor(red: 0.1, green: 0.07, blue: 0.05, alpha: 0.22).cgColor)
                        c.fill(CGRect(x: r.minX + 2, y: r.maxY, width: P, height: P * 0.35))
                    }
                    if t(x, y + 1) != .rock {
                        c.setFillColor(UIColor(white: 1, alpha: 0.16).cgColor)
                        c.fill(CGRect(x: r.minX, y: r.minY, width: P, height: 2))
                    }
                    if t(x + 1, y) != .rock {
                        c.setFillColor(UIColor(white: 0, alpha: 0.18).cgColor)
                        c.fill(CGRect(x: r.maxX - 2, y: r.minY, width: 2, height: P))
                    }
                }
            }
        }
    }

    /// 一块地形贴图：绝对格子坐标 [x0, x0+w) × [y0, y0+h)。整块只画一次。
    static func terrainChunk(_ m: GameMap, x0: Int, y0: Int, w: Int, h: Int) -> SKTexture {
        let px = 12, pad = 2
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let bw = w + pad * 2, bh = h + pad * 2
        // 第一层：底色 + 大尺度沙丘明暗（多画 pad 格的边），整体模糊
        let base = UIGraphicsImageRenderer(size: CGSize(width: bw * px, height: bh * px), format: fmt).image { ctx in
            drawTerrainBase(ctx, m, px, x0 - pad, y0 - pad, bw, bh)
        }
        var blurred: CGImage? = base.cgImage
        if let ci = CIImage(image: base) {
            let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: ci.clampedToExtent(), kCIInputRadiusKey: 3.6])
            if let out = f?.outputImage?.cropped(to: ci.extent), let cg = CIContext().createCGImage(out, from: ci.extent) { blurred = cg }
        }
        // 第二层：清晰的细节（湿沙、浪花、崖壁、风纹），不模糊
        let img = UIGraphicsImageRenderer(size: CGSize(width: w * px, height: h * px), format: fmt).image { ctx in
            drawTerrainDetails(ctx, m, px, x0, y0, w, h, pad, blurred)
        }
        let tex = SKTexture(image: img)
        tex.filteringMode = .linear
        return tex
    }
}

extension UIColor {
    func mixed(with other: UIColor, _ k: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: a1)
    }
}
