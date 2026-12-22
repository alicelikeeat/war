import SpriteKit
import UIKit

/// 战场渲染。模拟在 GameSession 里，这里只读状态画出来。
final class GameScene: SKScene {
    let session: GameSession
    let bank = TextureBank()
    let cs = TextureBank.cell
    let cam = SKCameraNode()
    private let worldNode = SKNode()
    private var terrainChunks: [Int: (SKSpriteNode, Int, Int)] = [:]   // key → (节点, 已画的宽, 已画的高)
    private var chunkOre: [Int: [(SKSpriteNode, Int, Int)]] = [:]       // 每块地形上的矿（节点, x, y）
    /// 场景坐标原点对应的世界格子：无尽地图的坐标很大，场景里一律用相对坐标，避免精度问题
    private(set) var org = Vec2(0, 0)
    private var extentSeen = -1
    private var fogRect = (x: 0, y: 0, w: 0, h: 0)
    private var fog = SKSpriteNode()
    private var unitNodes: [Int: UnitNode] = [:]
    private var buildingNodes: [Int: BuildingNode] = [:]
    private var effects: [EffectNode] = []
    private var effectPool: [EffectNode] = []
    private var lastTime: TimeInterval = 0
    private var fogTimer: Double = 0
    private var oreTimer: Double = 0
    private var fogBuffer: [UInt8] = []
    let ghost = SKSpriteNode()
    let boxNode = SKShapeNode()
    let pathNode = SKShapeNode()
    private var markerNodes: [SKSpriteNode] = []
    var quality: Quality = GameSettings.shared.quality
    private var worldID = ObjectIdentifier(NSObject())

    init(session: GameSession, size: CGSize) {
        self.session = session
        super.init(size: size)
        scaleMode = .resizeFill
        backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        addChild(cam)
        camera = cam
        addChild(worldNode)
        buildStatic()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildStatic() {
        worldNode.removeAllChildren()
        unitNodes.removeAll(); buildingNodes.removeAll(); effects.removeAll(); effectPool.removeAll()
        scorches.removeAll(); scorchAge.removeAll(); scorchNext = 0
        let w = session.world
        worldID = ObjectIdentifier(w)
        let m = w.map
        bank.preload(w.players.map { $0.faction }) {}
        org = m.infinite ? Vec2(Double(Int(m.center.x)), Double(Int(m.center.y))) : Vec2(0, 0)
        terrainChunks.removeAll(); chunkOre.removeAll(); extentSeen = -1
        fog = SKSpriteNode()
        fog.anchorPoint = .zero
        fog.zPosition = 50
        worldNode.addChild(fog)
        ghost.zPosition = 60; ghost.alpha = 0.6; ghost.isHidden = true
        worldNode.addChild(ghost)
        boxNode.strokeColor = UIColor(white: 1, alpha: 0.9); boxNode.fillColor = UIColor(white: 1, alpha: 0.08); boxNode.lineWidth = 1.5
        boxNode.zPosition = 70; boxNode.isHidden = true
        worldNode.addChild(boxNode)
        pathNode.strokeColor = UIColor(red: 1, green: 0.88, blue: 0.5, alpha: 0.9); pathNode.lineWidth = 3; pathNode.zPosition = 70
        pathNode.isHidden = true
        worldNode.addChild(pathNode)
        if let hq = w.buildingsOf(session.me).first { cam.position = scenePoint(hq.center) }
        cam.setScale(1.0)
        updateChunks(limit: 1000)
        updateFog()
    }

    override func didMove(to view: SKView) {
        view.preferredFramesPerSecond = quality.fps
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
    }

    func apply(quality q: Quality) {
        quality = q
        view?.preferredFramesPerSecond = q.fps
    }

    // MARK: 坐标

    /// 地形分块和辉砂矿：只保留镜头附近的块，走远的块释放掉（无尽地图可以很大）。
    /// 每帧最多新画 limit 块，避免拖动镜头时卡一下。
    private func updateChunks(limit: Int = 2) {
        let m = session.world.map
        let C = 32
        if m.extentVersion != extentSeen {
            extentSeen = m.extentVersion
            // 地图变大：边缘那几块的大小变了，下面会按需重画
        }
        let r = visibleWorldRect.insetBy(dx: -CGFloat(C) / 2, dy: -CGFloat(C) / 2)
        let ex0 = max(m.ox, Int(r.minX)), ey0 = max(m.oy, Int(r.minY))
        let ex1 = min(m.ox + m.width - 1, Int(r.maxX)), ey1 = min(m.oy + m.height - 1, Int(r.maxY))
        guard ex1 >= ex0 && ey1 >= ey0 else { return }
        let cx0 = ex0 / C, cy0 = ey0 / C, cx1 = ex1 / C, cy1 = ey1 / C
        var built = 0
        for cy in cy0...cy1 {
            for cx in cx0...cx1 {
                let x0 = max(cx * C, m.ox), y0 = max(cy * C, m.oy)
                let x1 = min(cx * C + C, m.ox + m.width), y1 = min(cy * C + C, m.oy + m.height)
                guard x1 > x0 && y1 > y0 else { continue }
                let key = cx * 1_000_000 + cy
                if let old = terrainChunks[key], old.1 == x1 - x0, old.2 == y1 - y0 { continue }
                guard built < limit else { continue }
                built += 1
                dropChunk(key)
                let n = SKSpriteNode(texture: TextureBank.terrainChunk(m, x0: x0, y0: y0, w: x1 - x0, h: y1 - y0))
                n.anchorPoint = .zero
                n.position = scenePoint(Vec2(Double(x0), Double(y0)))
                n.size = CGSize(width: CGFloat(x1 - x0) * cs, height: CGFloat(y1 - y0) * cs)
                n.zPosition = 0
                worldNode.addChild(n)
                terrainChunks[key] = (n, x1 - x0, y1 - y0)
                addProps(to: n, m, x0, y0, x1, y1)
                var ores: [(SKSpriteNode, Int, Int)] = []
                for y in y0..<y1 { for x in x0..<x1 where m.oreMax[m.idx(x, y)] > 0 {
                    let o: SKSpriteNode
                    if let t = bank.oreSprite(abs(x &* 31 &+ y &* 17)) { o = SKSpriteNode(texture: t); o.size = t.size() }
                    else { o = SKSpriteNode(texture: bank.ore); o.size = CGSize(width: cs * 0.9, height: cs * 0.9) }
                    o.position = scenePoint(Vec2(Double(x) + 0.5, Double(y) + 0.5))
                    o.zPosition = 1
                    worldNode.addChild(o)
                    ores.append((o, x, y))
                } }
                chunkOre[key] = ores
            }
        }
        // 离镜头三块以外的释放掉
        if terrainChunks.count > (cx1 - cx0 + 7) * (cy1 - cy0 + 7) {
            for key in Array(terrainChunks.keys) {
                let kx = key / 1_000_000, ky = key % 1_000_000
                if kx < cx0 - 3 || kx > cx1 + 3 || ky < cy0 - 3 || ky > cy1 + 3 { dropChunk(key) }
            }
        }
        if built > 0 { updateOre() }
    }

    /// 地面点缀（岩石、灌木、残骸……）：按格子坐标哈希摆放，同一块地每次重画都一样。
    /// 挂在地形块上，块释放时一起走，不额外占节点。
    private func addProps(to n: SKSpriteNode, _ m: GameMap, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
        guard quality != .saver else { return }
        let sandKinds = [2, 3, 7, 7, 2, 4, 5, 0, 1, 6]
        let rockKinds = [0, 1, 0, 1, 6, 5]
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = m.idx(x, y)
                guard m.oreMax[i] == 0 else { continue }
                var h = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F ^ m.seed
                h ^= h >> 29; h = h &* 0xBF58476D1CE4E5B9; h ^= h >> 32
                let r = Int(h % 1000)
                let kind: Int
                switch m.terrain[i] {
                case .sand: guard r < 20 else { continue }; kind = sandKinds[Int((h >> 12) % UInt64(sandKinds.count))]
                case .rock: guard r < 70 else { continue }; kind = rockKinds[Int((h >> 12) % UInt64(rockKinds.count))]
                default: continue
                }
                let t = bank.prop(kind)
                let p = SKSpriteNode(texture: t)
                let sc = 0.8 + CGFloat((h >> 20) % 40) / 100
                p.size = CGSize(width: t.size().width * sc, height: t.size().height * sc)
                p.xScale = (h >> 27) & 1 == 0 ? 1 : -1
                let jx = CGFloat((h >> 33) % 50) / 100 - 0.25, jy = CGFloat((h >> 40) % 50) / 100 - 0.25
                p.position = CGPoint(x: (CGFloat(x - x0) + 0.5 + jx) * cs, y: (CGFloat(y - y0) + 0.5 + jy) * cs)
                p.zPosition = 1
                n.addChild(p)
            }
        }
    }

    private func dropChunk(_ key: Int) {
        terrainChunks[key]?.0.removeFromParent()
        terrainChunks[key] = nil
        for (n, _, _) in chunkOre[key] ?? [] { n.removeFromParent() }
        chunkOre[key] = nil
    }

    func worldPoint(_ scenePoint: CGPoint) -> Vec2 { Vec2(Double(scenePoint.x / cs) + org.x, Double(scenePoint.y / cs) + org.y) }
    func scenePoint(_ v: Vec2) -> CGPoint { CGPoint(x: CGFloat(v.x - org.x) * cs, y: CGFloat(v.y - org.y) * cs) }

    var visibleWorldRect: CGRect {
        let s = cam.xScale
        let w = size.width * s / cs, h = size.height * s / cs
        return CGRect(x: cam.position.x / cs + CGFloat(org.x) - w / 2, y: cam.position.y / cs + CGFloat(org.y) - h / 2, width: w, height: h)
    }

    func clampCamera() {
        let m = session.world.map
        let X0 = CGFloat(m.minX - org.x) * cs, Y0 = CGFloat(m.minY - org.y) * cs
        let W = CGFloat(m.width) * cs, H = CGFloat(m.height) * cs
        let s = cam.xScale
        let hw = size.width * s / 2, hh = size.height * s / 2
        let x = hw * 2 >= W ? X0 + W / 2 : min(max(cam.position.x, X0 + hw - cs * 2), X0 + W - hw + cs * 2)
        let y = hh * 2 >= H ? Y0 + H / 2 : min(max(cam.position.y, Y0 + hh - cs * 2), Y0 + H - hh + cs * 2)
        cam.position = CGPoint(x: x, y: y)
    }

    func jump(to v: Vec2) { cam.position = scenePoint(v); clampCamera() }

    // MARK: 每帧

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime == 0 ? 1.0 / 60 : min(0.1, currentTime - lastTime)
        lastTime = currentTime
        if session.resetRequested { session.resetRequested = false; buildStatic() }
        if ObjectIdentifier(session.world) != worldID { buildStatic() }
        if let j = session.jumpRequest { session.jumpRequest = nil; jump(to: j) }
        session.advance(dt)
        updateChunks()
        syncUnits()
        syncBuildings()
        if GameScene.fxDemo { demoEffects(dt) }
        spawnEffects()
        tickEffects(dt)
        tickMarkers()
        fogTimer += dt; oreTimer += dt
        if fogTimer >= 0.2 { fogTimer = 0; updateFog() }
        if oreTimer >= 1.0 { oreTimer = 0; updateOre() }
        let r = visibleWorldRect
        let m = session.world.map
        session.cameraRect = CGRect(x: (r.minX - CGFloat(m.minX)) / CGFloat(m.width), y: 1 - (r.maxY - CGFloat(m.minY)) / CGFloat(m.height), width: r.width / CGFloat(m.width), height: r.height / CGFloat(m.height))
        if session.selectionChanged { session.selectionChanged = false; refreshSelectionMarks() }
    }

    private func syncUnits() {
        let w = session.world
        let me = session.me
        let a = CGFloat(session.alpha)
        var seen = Set<Int>()
        let visible = visibleWorldRect.insetBy(dx: -2, dy: -2)
        for u in w.units where u.alive {
            seen.insert(u.id)
            let node: UnitNode
            if let n = unitNodes[u.id] { node = n } else {
                if let frames = bank.unitFrames(u.def) {
                    node = UnitNode(frames: frames, bank: bank, unit: u, cs: cs, friend: u.owner == me)
                } else {
                    node = UnitNode(texture: bank.unit(u.def, team: u.owner == me ? 0 : 1), bank: bank, unit: u, cs: cs)
                }
                node.zPosition = u.def.role == .commander ? 12 : 10
                worldNode.addChild(node)
                unitNodes[u.id] = node
                node.setSelected(session.selection.contains(u.id))
            }
            let x = u.prevPos.x + (u.pos.x - u.prevPos.x) * Double(a)
            let y = u.prevPos.y + (u.pos.y - u.prevPos.y) * Double(a)
            // 视野外的不动它（省 CPU）
            let onScreen = visible.contains(CGPoint(x: x, y: y))
            let hidden: Bool
            if u.owner == me { hidden = false } else { hidden = !w.targetable(u, by: me) }
            node.isHidden = hidden || !onScreen
            guard !node.isHidden else { continue }
            node.position = scenePoint(Vec2(x, y))
            if node.hasFrames { node.setFacing(u.facing) } else { node.zRotation = CGFloat(u.facing) - .pi / 2 }
            var alpha: CGFloat = 1
            if u.owner == me && ((u.def.stealth && w.time > u.revealedUntil && w.time - u.lastFireTime > 1.5) || (u.def.burrows && w.burrowed(u))) { alpha = 0.45 }
            if node.alpha != alpha { node.alpha = alpha }
            node.updateHealth(u.hp / u.maxHp)
            node.setDeployed(u.deployed)
        }
        if seen.count != unitNodes.count {
            for (id, n) in unitNodes where !seen.contains(id) { n.removeFromParent(); unitNodes.removeValue(forKey: id) }
        }
    }

    private func syncBuildings() {
        let w = session.world
        let me = session.me
        var seen = Set<Int>()
        for b in w.buildings where b.alive {
            seen.insert(b.id)
            let node: BuildingNode
            if let n = buildingNodes[b.id] { node = n } else {
                if let t = bank.buildingSprite(b.def) {
                    node = BuildingNode(sprite: t, bank: bank, size: CGFloat(b.def.size) * cs, friend: b.owner == me)
                } else {
                    node = BuildingNode(texture: bank.building(b.def, team: b.owner == me ? 0 : 1), bank: bank, size: CGFloat(b.def.size) * cs)
                }
                node.position = scenePoint(b.center)
                // 南边的建筑盖住北边的（3D 图往上伸）
                node.zPosition = 5 - CGFloat(max(-900, min(900, b.center.y - org.y))) * 0.001
                worldNode.addChild(node)
                buildingNodes[b.id] = node
                node.setScale(0.6)
                node.run(.scale(to: 1, duration: 0.35))
            }
            node.isHidden = b.owner != me && w.player(me).knownBuildings[b.id] == nil && !w.buildingVisible(b, to: me)
            node.updateHealth(b.hp / b.maxHp)
            node.setSelected(session.selectedBuilding == b.id)
        }
        if seen.count != buildingNodes.count {
            for (id, n) in buildingNodes where !seen.contains(id) { n.removeFromParent(); buildingNodes.removeValue(forKey: id) }
        }
    }

    private func refreshSelectionMarks() {
        let sel = Set(session.selection)
        for (id, n) in unitNodes { n.setSelected(sel.contains(id)) }
    }

    private func updateOre() {
        let m = session.world.map
        for (_, list) in chunkOre {
            for (n, x, y) in list {
                guard m.inBounds(x, y) else { continue }
                let i = m.idx(x, y)
                let f = m.ore[i] / max(1, m.oreMax[i])
                let a = CGFloat(f < 0.03 ? 0 : 0.35 + 0.65 * f)
                if abs(n.alpha - a) > 0.05 { n.alpha = a }
            }
        }
    }


    /// 迷雾：只画镜头附近一块（2 倍分辨率，每个点取周围格子的平均，边缘是柔和的渐变），每秒 5 次。
    private func updateFog() {
        let w = session.world
        let m = w.map
        let vis = w.player(session.me).visibility
        guard vis.count == m.cellCount else { return }
        let reveal = w.time < w.player(session.me).revealUntil
        // 窗口：镜头看到的范围外扩 6 格，限制在已生成区域里
        let r = visibleWorldRect.insetBy(dx: -6, dy: -6)
        let x0 = max(m.ox, Int(floor(r.minX))), y0 = max(m.oy, Int(floor(r.minY)))
        let x1 = min(m.ox + m.width, Int(ceil(r.maxX))), y1 = min(m.oy + m.height, Int(ceil(r.maxY)))
        let W = x1 - x0, H = y1 - y0
        guard W > 0 && H > 0 else { fog.isHidden = true; return }
        fog.isHidden = false
        func a(_ x: Int, _ y: Int) -> Int {
            let cx = min(max(x, m.ox), m.ox + m.width - 1), cy = min(max(y, m.oy), m.oy + m.height - 1)
            let v = vis[m.idx(cx, cy)]
            return reveal ? 0 : (v == 2 ? 0 : (v == 1 ? 120 : 235))
        }
        let W2 = W * 2, H2 = H * 2
        if fogBuffer.count != W2 * H2 * 4 { fogBuffer = Array(repeating: 0, count: W2 * H2 * 4) }
        for y2 in 0..<H2 {
            let row = (H2 - 1 - y2) * W2
            let y = y0 + y2 / 2, dy = y2 % 2 == 0 ? -1 : 1
            for x2 in 0..<W2 {
                let x = x0 + x2 / 2, dx = x2 % 2 == 0 ? -1 : 1
                let v = (a(x, y) * 2 + a(x + dx, y) + a(x, y + dy)) / 4
                let o = (row + x2) * 4
                // 预乘 alpha
                fogBuffer[o] = UInt8(4 * v / 255); fogBuffer[o + 1] = UInt8(6 * v / 255); fogBuffer[o + 2] = UInt8(12 * v / 255); fogBuffer[o + 3] = UInt8(v)
            }
        }
        let cfData = Data(fogBuffer) as CFData
        guard let provider = CGDataProvider(data: cfData),
              let img = CGImage(width: W2, height: H2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W2 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return }
        let t = SKTexture(cgImage: img)
        t.filteringMode = .linear
        fog.texture = t
        fog.position = scenePoint(Vec2(Double(x0), Double(y0)))
        fog.size = CGSize(width: CGFloat(W) * cs, height: CGFloat(H) * cs)
        fogRect = (x0, y0, W, H)
    }

    // MARK: 特效（对象池）

    private func effectNode() -> EffectNode {
        if let n = effectPool.popLast() { return n }
        let n = EffectNode()
        worldNode.addChild(n)
        return n
    }

    private func spawnEffects() {
        let evs = session.pendingEffects
        guard !evs.isEmpty else { return }
        session.pendingEffects.removeAll(keepingCapacity: true)
        let vis = visibleWorldRect.insetBy(dx: -3, dy: -3)
        let me = session.me
        let rich = quality != .saver
        for e in evs {
            guard effects.count < quality.maxEffects else { break }
            switch e.kind {
            case let .shot(from, to, faction, splash, role):
                guard vis.contains(CGPoint(x: from.x, y: from.y)) || vis.contains(CGPoint(x: to.x, y: to.y)) else { continue }
                guard session.world.isVisible(from, to: me) || session.world.isVisible(to, to: me) else { continue }
                if quality == .saver && role == .infantry && splash == 0 { continue }
                let a = scenePoint(from), b = scenePoint(to)
                let n = effectNode()
                // 阵营弹头：代码画的小图，按飞行方向转
                let small = role == .infantry || role == .antiArmor || role == .commander
                n.configureBolt(from: a, to: b, texture: bank.projectile(faction), size: cs * (small ? 0.55 : 0.85))
                effects.append(n)
                let flight = n.flightTime
                if splash > 0 {
                    let x = effectNode()
                    x.configureAnim(at: b, radius: max(cs * 0.7, CGFloat(splash) * cs * 1.2), frames: bank.boomFrames, life: 0.45, delay: flight)
                    effects.append(x)
                    if rich { addScorch(at: b, radius: min(cs * 1.4, max(cs * 0.5, CGFloat(splash) * cs * 0.6))) }
                } else if rich && !small {
                    let x = effectNode()
                    x.configureBurst(at: b, radius: cs * 0.35, color: .white, texture: bank.spark, life: 0.18, delay: flight)
                    effects.append(x)
                }
            case let .death(pos, building, size, _):
                guard vis.contains(CGPoint(x: pos.x, y: pos.y)) else { continue }
                let p = scenePoint(pos)
                let r = CGFloat(building ? size * 0.8 : size * 2.2) * cs
                let n = effectNode()
                n.configureAnim(at: p, radius: r, frames: bank.boomFrames, life: building ? 0.9 : 0.55, delay: 0)
                effects.append(n)
                if building {
                    let w = effectNode()
                    w.configureRing(at: p, radius: r * 1.6, color: UIColor(white: 1, alpha: 1), texture: bank.shock, life: 0.6)
                    effects.append(w)
                    if rich {
                        for i in 0..<3 where effects.count < quality.maxEffects {
                            let sm = effectNode()
                            let off = CGPoint(x: p.x + CGFloat(i - 1) * r * 0.35, y: p.y + CGFloat(i % 2) * r * 0.2)
                            sm.configurePuff(at: off, radius: r * 0.55, texture: bank.smoke, life: 1.6 + Double(i) * 0.3, delay: 0.2 + Double(i) * 0.12)
                            effects.append(sm)
                        }
                    }
                }
                if rich { addScorch(at: p, radius: building ? r * 0.6 : min(cs * 0.9, r * 0.5)) }
            case let .skill(_, pos, radius, _, ult):
                let n = effectNode()
                n.configureRing(at: scenePoint(pos), radius: CGFloat(max(radius, ult ? 8 : 3)) * cs, color: ult ? UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1) : UIColor(white: 1, alpha: 1), texture: bank.shock, life: ult ? 1.0 : 0.6)
                effects.append(n)
                if ult {
                    let s = effectNode()
                    s.configureBurst(at: scenePoint(pos), radius: cs * 2.2, color: UIColor(red: 1, green: 0.9, blue: 0.6, alpha: 1), texture: bank.spark, life: 0.5, delay: 0)
                    effects.append(s)
                }
            default: break
            }
        }
    }

    // MARK: 截图用的特效演示（只在 CI 带 -fxdemo 启动时打开，不碰模拟）

    static let fxDemo = ProcessInfo.processInfo.arguments.contains("-fxdemo")
    private var demoTimer: Double = 0
    private var demoTick = 0

    private func demoEffects(_ dt: Double) {
        demoTimer += dt
        guard demoTimer >= 0.1 else { return }
        demoTimer = 0
        demoTick += 1
        let c = worldPoint(cam.position)
        let t = Double(demoTick)
        let f = Faction(rawValue: (demoTick / 3) % 5) ?? .bastion
        let a = Vec2(c.x - 4 + sin(t * 1.7) * 2, c.y - 3 + cos(t * 1.3) * 2)
        let b = Vec2(c.x + 3 + sin(t * 0.9) * 2.5, c.y + 2 + cos(t * 2.1) * 2)
        let roles: [UnitRole] = [.infantry, .tank, .artillery, .antiArmor]
        let role = roles[demoTick % roles.count]
        session.pendingEffects.append(SimEvent(time: 0, kind: .shot(from: a, to: b, faction: f, splash: role == .artillery ? 1.5 : 0, role: role)))
        if demoTick % 3 == 0 {
            let big = demoTick % 30 == 0
            session.pendingEffects.append(SimEvent(time: 0, kind: .death(pos: Vec2(c.x + sin(t) * 4, c.y + cos(t * 0.7) * 3), building: big, size: big ? 2 : 0.5, faction: f)))
        }
    }

    // MARK: 焦痕（地面上慢慢淡掉，数量有上限）

    private var scorches: [SKSpriteNode] = []
    private var scorchAge: [Double] = []
    private var scorchNext = 0

    private func addScorch(at p: CGPoint, radius: CGFloat) {
        let cap = quality == .smooth ? 40 : 20
        let n: SKSpriteNode
        if scorches.count < cap {
            n = SKSpriteNode(texture: bank.scorch)
            n.zPosition = 2
            worldNode.addChild(n)
            scorches.append(n); scorchAge.append(0)
            scorchNext = scorches.count - 1
        } else {
            scorchNext = (scorchNext + 1) % scorches.count
            n = scorches[scorchNext]
        }
        let i = scorches.firstIndex(of: n) ?? scorchNext
        scorchAge[i] = 0
        n.position = p
        n.size = CGSize(width: radius * 2, height: radius * 2 * 0.8)
        n.zRotation = CGFloat.random(in: 0..<(2 * .pi))
        n.alpha = 0.6; n.isHidden = false
    }

    private func tickScorches(_ dt: Double) {
        for i in scorches.indices where !scorches[i].isHidden {
            scorchAge[i] += dt
            let t = scorchAge[i]
            if t > 9 { scorches[i].isHidden = true } else if t > 5 { scorches[i].alpha = CGFloat(0.6 * (9 - t) / 4) }
        }
    }

    private func tickEffects(_ dt: Double) {
        if !scorches.isEmpty { tickScorches(dt) }
        guard !effects.isEmpty else { return }
        var i = 0
        while i < effects.count {
            let e = effects[i]
            if e.tick(dt) { i += 1 } else {
                e.isHidden = true
                effectPool.append(e)
                effects.swapAt(i, effects.count - 1)
                effects.removeLast()
            }
        }
    }

    private func tickMarkers() {
        let now = Date()
        while markerNodes.count < session.markers.count {
            let n = SKSpriteNode(texture: bank.ring)
            n.zPosition = 65
            worldNode.addChild(n)
            markerNodes.append(n)
        }
        session.markers.removeAll { now.timeIntervalSince($0.2) > 0.6 }
        for (i, n) in markerNodes.enumerated() {
            if i < session.markers.count {
                let (p, attack, t) = session.markers[i]
                let k = CGFloat(now.timeIntervalSince(t) / 0.6)
                n.isHidden = false
                n.position = scenePoint(p)
                n.size = CGSize(width: cs * (1.6 - k), height: cs * (1.6 - k))
                n.color = attack ? .systemRed : .systemGreen
                n.colorBlendFactor = 1
                n.alpha = 1 - k
            } else { n.isHidden = true }
        }
    }

    // MARK: 放建筑的虚影

    func updateGhost(at v: Vec2?) {
        let p = session.world.player(session.me)
        guard let v = v, session.placing, let j = p.buildJob else { ghost.isHidden = true; return }
        let d = GameData.building(p.faction, j.kind)
        let origin = ghostOrigin(v, size: d.size)
        let side = CGFloat(d.size) * cs
        if let t = bank.buildingSprite(d) {
            ghost.texture = t
            ghost.size = CGSize(width: side * TextureBank.bldW, height: side * TextureBank.bldH)
            ghost.anchorPoint = CGPoint(x: 0.5, y: TextureBank.bldAnchorY)
        } else {
            ghost.texture = bank.building(d, team: 0)
            ghost.size = CGSize(width: side, height: side)
            ghost.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
        ghost.position = scenePoint(Vec2(Double(origin.x) + Double(d.size) / 2, Double(origin.y) + Double(d.size) / 2))
        let ok = session.world.validPlacement(session.me, j.kind, origin)
        ghost.color = ok ? .systemGreen : .systemRed
        ghost.colorBlendFactor = 0.5
        ghost.isHidden = false
    }

    func ghostOrigin(_ v: Vec2, size: Int) -> Cell {
        Cell(Int((v.x - Double(size) / 2).rounded()), Int((v.y - Double(size) / 2).rounded()))
    }
}

// MARK: 节点

final class UnitNode: SKSpriteNode {
    private let hpBar = SKSpriteNode()
    private let hpBack = SKSpriteNode()
    private let ring = SKSpriteNode()
    private var lastHp: Double = 1
    private var selected = false
    private var deployedShown = false

    private(set) var hasFrames = false
    private var frames: [SKTexture] = []
    private var frameIdx = -1
    private let teamDisc = SKSpriteNode()

    /// 3D 预渲染：16 个朝向的图，按朝向换图，不转节点
    convenience init(frames: [SKTexture], bank: TextureBank, unit: Unit, cs: CGFloat, friend: Bool) {
        self.init(texture: frames[0], bank: bank, unit: unit, cs: cs)
        self.frames = frames
        hasFrames = true
        let fs = frames[0].size()
        size = CGSize(width: fs.width * 1.2, height: fs.height * 1.2)   // 小屏上稍微放大，更好认
        let r = CGFloat(unit.def.radius) * cs
        teamDisc.texture = bank.teamDisc
        teamDisc.size = CGSize(width: r * 2.5, height: r * 2.5 * 0.78)
        teamDisc.color = friend ? TextureBank.friendTint : TextureBank.foeTint
        teamDisc.colorBlendFactor = 1
        teamDisc.alpha = friend ? 0.55 : 0.75
        teamDisc.zPosition = -2
        addChild(teamDisc)
        zRotation = 0   // 触发血条定位
    }

    func setFacing(_ angle: Double) {
        let k = TextureBank.frameIndex(angle)
        guard k != frameIdx else { return }
        frameIdx = k
        texture = frames[k]
    }

    init(texture: SKTexture, bank: TextureBank, unit: Unit, cs: CGFloat) {
        let r = CGFloat(unit.def.radius) * cs
        super.init(texture: texture, color: .clear, size: CGSize(width: r * 2 + 6, height: r * 2 + 6))
        ring.texture = bank.ring
        ring.size = CGSize(width: r * 2 + 12, height: r * 2 + 12)
        ring.color = .systemGreen; ring.colorBlendFactor = 1
        ring.isHidden = true; ring.zPosition = -1
        addChild(ring)
        hpBack.texture = bank.pixel; hpBack.color = .black; hpBack.colorBlendFactor = 1; hpBack.alpha = 0.6
        hpBack.size = CGSize(width: r * 2, height: 3)
        hpBar.texture = bank.pixel; hpBar.colorBlendFactor = 1; hpBar.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpBar.size = CGSize(width: r * 2, height: 3)
        hpBack.zPosition = 2; hpBar.zPosition = 3
        hpBack.isHidden = true; hpBar.isHidden = true
        addChild(hpBack); addChild(hpBar)
        self.r = r
    }
    private var r: CGFloat = 8

    required init?(coder: NSCoder) { fatalError() }

    override var zRotation: CGFloat {
        didSet {
            // 血条不跟着转
            let p = CGPoint(x: 0, y: r + 5)
            let c = cos(-zRotation), s = sin(-zRotation)
            hpBack.position = CGPoint(x: p.x * c - p.y * s, y: p.x * s + p.y * c)
            hpBack.zRotation = -zRotation
            hpBar.zRotation = -zRotation
            let start = CGPoint(x: -r, y: r + 5)
            hpBar.position = CGPoint(x: start.x * c - start.y * s, y: start.x * s + start.y * c)
        }
    }

    func setSelected(_ s: Bool) {
        guard s != selected else { return }
        selected = s
        ring.isHidden = !s
        refreshBar()
    }

    func setDeployed(_ d: Bool) {
        guard d != deployedShown else { return }
        deployedShown = d
        run(.scale(to: d ? 1.25 : 1.0, duration: 0.25))
    }

    func updateHealth(_ f: Double) {
        guard abs(f - lastHp) > 0.01 else { return }
        lastHp = f
        refreshBar()
    }

    private func refreshBar() {
        let show = selected || lastHp < 0.999
        hpBack.isHidden = !show; hpBar.isHidden = !show
        guard show else { return }
        hpBar.xScale = CGFloat(max(0.02, lastHp))
        hpBar.color = lastHp > 0.6 ? .systemGreen : (lastHp > 0.3 ? .systemYellow : .systemRed)
    }
}

final class BuildingNode: SKSpriteNode {
    private let hpBar = SKSpriteNode()
    private let ring = SKSpriteNode()
    private var lastHp: Double = 1
    private var selected = false

    convenience init(sprite: SKTexture, bank: TextureBank, size: CGFloat, friend: Bool) {
        self.init(texture: sprite, bank: bank, size: size)
        self.size = CGSize(width: size * TextureBank.bldW, height: size * TextureBank.bldH)
        anchorPoint = CGPoint(x: 0.5, y: TextureBank.bldAnchorY)
        // 血条放到图的顶上
        let top = size * TextureBank.bldH * (1 - TextureBank.bldAnchorY)
        hpBar.position = CGPoint(x: -size / 2 + 3, y: min(top, size * 0.95) + 3)
        let mark = SKSpriteNode(texture: bank.corners)
        mark.size = CGSize(width: size * 0.98, height: size * 0.98)
        mark.color = friend ? TextureBank.friendTint : TextureBank.foeTint
        mark.colorBlendFactor = 1
        mark.alpha = friend ? 0.4 : 0.7
        mark.zPosition = 1
        addChild(mark)
    }

    init(texture: SKTexture, bank: TextureBank, size: CGFloat) {
        super.init(texture: texture, color: .clear, size: CGSize(width: size, height: size))
        hpBar.texture = bank.pixel; hpBar.colorBlendFactor = 1; hpBar.anchorPoint = CGPoint(x: 0, y: 0.5)
        hpBar.size = CGSize(width: size - 6, height: 3)
        hpBar.position = CGPoint(x: -size / 2 + 3, y: size / 2 + 3)
        hpBar.isHidden = true; hpBar.zPosition = 2
        addChild(hpBar)
        ring.texture = bank.pixel; ring.color = .systemGreen; ring.colorBlendFactor = 1; ring.alpha = 0.25
        ring.size = CGSize(width: size + 6, height: size + 6); ring.zPosition = -1; ring.isHidden = true
        addChild(ring)
    }
    required init?(coder: NSCoder) { fatalError() }

    func updateHealth(_ f: Double) {
        guard abs(f - lastHp) > 0.005 else { return }
        lastHp = f
        hpBar.isHidden = f > 0.999 && !selected
        hpBar.xScale = CGFloat(max(0.02, f))
        hpBar.color = f > 0.6 ? .systemGreen : (f > 0.3 ? .systemYellow : .systemRed)
    }

    func setSelected(_ s: Bool) {
        guard s != selected else { return }
        selected = s
        ring.isHidden = !s
        hpBar.isHidden = lastHp > 0.999 && !s
    }
}

final class EffectNode: SKSpriteNode {
    private var life: Double = 0
    private var age: Double = 0
    private var delay: Double = 0
    private enum Kind { case bolt, burst, ring, anim, puff }
    private var kind: Kind = .bolt
    private var maxSize: CGFloat = 0
    private var from = CGPoint.zero, to = CGPoint.zero
    private var frames: [SKTexture] = []
    private(set) var flightTime: Double = 0

    private func start(_ k: Kind, life l: Double, delay d: Double) {
        kind = k; life = max(0.01, l); age = 0; delay = d
        isHidden = d > 0
        colorBlendFactor = 0; color = .white
    }

    /// 阵营弹头从 a 飞到 b
    func configureBolt(from a: CGPoint, to b: CGPoint, texture: SKTexture, size s: CGFloat) {
        let dist = hypot(b.x - a.x, b.y - a.y)
        flightTime = Double(min(0.32, max(0.07, dist / (TextureBank.cell * 22))))
        start(.bolt, life: flightTime, delay: 0)
        self.texture = texture
        from = a; to = b
        size = CGSize(width: s, height: s)
        position = a
        zRotation = atan2(b.y - a.y, b.x - a.x)
        zPosition = 30; alpha = 1; blendMode = .alpha
    }

    func configureBurst(at p: CGPoint, radius: CGFloat, color: UIColor, texture: SKTexture, life l: Double, delay d: Double = 0) {
        start(.burst, life: l, delay: d)
        self.texture = texture; self.color = color; colorBlendFactor = 1
        position = p; zRotation = 0; maxSize = radius * 2
        size = CGSize(width: maxSize * 0.3, height: maxSize * 0.3)
        zPosition = 31; alpha = 1; blendMode = .add
    }

    /// 逐帧火球（8 帧，代码生成）
    func configureAnim(at p: CGPoint, radius: CGFloat, frames f: [SKTexture], life l: Double, delay d: Double) {
        start(.anim, life: l, delay: d)
        frames = f
        texture = f.first
        position = p; zRotation = CGFloat.random(in: 0..<(2 * .pi)); maxSize = radius * 2
        size = CGSize(width: maxSize, height: maxSize)
        zPosition = 31; alpha = 1; blendMode = .alpha
    }

    /// 往上飘的烟
    func configurePuff(at p: CGPoint, radius: CGFloat, texture: SKTexture, life l: Double, delay d: Double) {
        start(.puff, life: l, delay: d)
        self.texture = texture
        from = p; position = p; maxSize = radius * 2
        size = CGSize(width: maxSize * 0.5, height: maxSize * 0.5)
        zRotation = CGFloat.random(in: 0..<(2 * .pi))
        zPosition = 33; alpha = 0.8; blendMode = .alpha
    }

    func configureRing(at p: CGPoint, radius: CGFloat, color: UIColor, texture: SKTexture, life l: Double) {
        start(.ring, life: l, delay: 0)
        self.texture = texture; self.color = color; colorBlendFactor = 1
        position = p; zRotation = 0; maxSize = radius * 2
        size = CGSize(width: 10, height: 10)
        zPosition = 32; alpha = 1; blendMode = .alpha
    }

    /// 返回 false 表示寿命到了
    func tick(_ dt: Double) -> Bool {
        age += dt
        if age < delay { return true }
        if isHidden { isHidden = false }
        let k = CGFloat(min(1, (age - delay) / life))
        switch kind {
        case .bolt:
            position = CGPoint(x: from.x + (to.x - from.x) * k, y: from.y + (to.y - from.y) * k)
        case .burst:
            let s = maxSize * (0.3 + 0.7 * k)
            size = CGSize(width: s, height: s); alpha = 1 - k
        case .anim:
            let i = min(frames.count - 1, Int(k * CGFloat(frames.count)))
            if texture !== frames[i] { texture = frames[i] }
            let s = maxSize * (0.85 + 0.25 * k)
            size = CGSize(width: s, height: s)
        case .puff:
            let s = maxSize * (0.5 + 0.7 * k)
            size = CGSize(width: s, height: s)
            position = CGPoint(x: from.x + k * 6, y: from.y + k * maxSize * 0.8)
            alpha = 0.8 * (1 - k)
        case .ring:
            let s = maxSize * k
            size = CGSize(width: s, height: s); alpha = 1 - k * k
        }
        return age < delay + life
    }
}
