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
            let symbol: String
            switch d.kind {
            case .hq: symbol = "building.columns.fill"
            case .power: symbol = "bolt.fill"
            case .refinery: symbol = "diamond.fill"
            case .barracks: symbol = "person.3.fill"
            case .factory: symbol = "gearshape.2.fill"
            case .turret: symbol = d.faction == .neon ? "light.beacon.max.fill" : "scope"
            case .radar: symbol = "dot.radiowaves.left.and.right"
            case .tech: symbol = "atom"
            }
            let cfg = UIImage.SymbolConfiguration(pointSize: side * 0.38, weight: .bold)
            if let img = UIImage(systemName: symbol, withConfiguration: cfg)?.withTintColor(UIColor.white.withAlphaComponent(0.92), renderingMode: .alwaysOriginal) {
                UIGraphicsPushContext(c)
                img.draw(at: CGPoint(x: rect.midX - img.size.width / 2, y: rect.midY - img.size.height / 2))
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
    static func terrain(_ m: GameMap, seed: UInt64) -> SKTexture {
        let px = 8
        let W = m.width * px, H = m.height * px
        var rng = RNG(seed: seed ^ 0x7E44)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: fmt).image { ctx in
            let c = ctx.cgContext
            for y in 0..<m.height {
                for x in 0..<m.width {
                    let t = m.terrain[m.idx(x, y)]
                    let n = CGFloat(rng.range(-0.015, 0.015)) + CGFloat(sin(Double(x) * 0.35) * cos(Double(y) * 0.27)) * 0.03
                    let col: UIColor
                    switch t {
                    case .sand: col = UIColor(red: 0.64 + n, green: 0.52 + n, blue: 0.35 + n, alpha: 1)
                    case .rock: col = UIColor(red: 0.36 + n, green: 0.32 + n, blue: 0.29 + n, alpha: 1)
                    case .water: col = UIColor(red: 0.10, green: 0.30 + n, blue: 0.45 + n, alpha: 1)
                    case .shallow: col = UIColor(red: 0.30, green: 0.52 + n, blue: 0.55 + n, alpha: 1)
                    }
                    c.setFillColor(col.cgColor)
                    // CGImage 第 0 行在上面，地图 y 朝上，所以翻转
                    c.fill(CGRect(x: x * px, y: (m.height - 1 - y) * px, width: px, height: px))
                    if t == .rock {
                        c.setFillColor(UIColor(white: 0, alpha: 0.18).cgColor)
                        c.fill(CGRect(x: x * px + 1, y: (m.height - 1 - y) * px + 5, width: px - 2, height: 2))
                    }
                    if t == .sand && rng.chance(0.08) {
                        c.setFillColor(UIColor(white: 1, alpha: 0.06).cgColor)
                        c.fill(CGRect(x: x * px + 2, y: (m.height - 1 - y) * px + 2, width: 3, height: 1))
                    }
                }
            }
        }
        // 整张图轻微模糊一次，去掉一格一格的方块感（只在开局做一次）
        var final = img
        if let ci = CIImage(image: img) {
            let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: ci.clampedToExtent(), kCIInputRadiusKey: 2.2])
            if let out = f?.outputImage?.cropped(to: ci.extent), let cg = CIContext().createCGImage(out, from: ci.extent) { final = UIImage(cgImage: cg) }
        }
        let t = SKTexture(image: final)
        t.filteringMode = .linear
        return t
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
