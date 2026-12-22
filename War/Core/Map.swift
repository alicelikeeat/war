import Foundation

public enum Terrain: UInt8 { case sand = 0, rock, water, shallow }

/// 网格地图。陆地单位走 sand/shallow；两栖单位还能走 water；rock 谁都不能走。
public final class GameMap {
    public let width: Int
    public let height: Int
    public var terrain: [Terrain]
    /// 每格辉砂储量（0 表示没有）
    public var ore: [Double]
    public var oreMax: [Double]
    /// 被建筑占用的格子（建筑 id，-1 = 空）
    public var occupant: [Int]
    public var startCells: [Cell] = []
    public var version = 0            // 地形或建筑变化时递增，寻路缓存据此失效

    public init(width: Int, height: Int) {
        self.width = width; self.height = height
        terrain = Array(repeating: .sand, count: width * height)
        ore = Array(repeating: 0, count: width * height)
        oreMax = Array(repeating: 0, count: width * height)
        occupant = Array(repeating: -1, count: width * height)
    }

    @inline(__always) public func idx(_ x: Int, _ y: Int) -> Int { y * width + x }
    @inline(__always) public func inBounds(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height }
    @inline(__always) public func cellOf(_ p: Vec2) -> Cell { Cell(clamp(Int(p.x), 0, width - 1), clamp(Int(p.y), 0, height - 1)) }

    @inline(__always) public func passable(_ x: Int, _ y: Int, _ mc: MoveClass) -> Bool {
        guard inBounds(x, y) else { return false }
        let i = idx(x, y)
        if occupant[i] >= 0 { return false }
        switch terrain[i] {
        case .sand, .shallow: return true
        case .water: return mc != .land
        case .rock: return mc == .air
        }
    }

    public func buildable(_ x: Int, _ y: Int) -> Bool {
        guard inBounds(x, y) else { return false }
        let i = idx(x, y)
        return occupant[i] < 0 && terrain[i] == .sand && ore[i] <= 0
    }

    // MARK: 生成

    /// 两人中心对称地图：中间一条河，三处浅滩，每家门口一片矿，左右各一片扩张矿，中央一片高纯度矿。
    public static func generate(seed: UInt64, width: Int = 64, height: Int = 64) -> GameMap {
        let m = GameMap(width: width, height: height)
        var rng = RNG(seed: seed)
        let w = width, h = height

        func setSym(_ x: Int, _ y: Int, _ t: Terrain) {
            guard m.inBounds(x, y) else { return }
            m.terrain[m.idx(x, y)] = t
            m.terrain[m.idx(w - 1 - x, h - 1 - y)] = t
        }
        // 河：沿对角线的弯曲水带
        let phase = rng.range(0, 6.28)
        let amp = rng.range(2, 5)
        for x in 0..<w {
            for y in 0..<h {
                let d = Double(x + y) - Double(w - 1)  // 到反对角线的距离（×√2）
                let wobble = amp * sin(Double(x) * 0.18 + phase)
                if abs(d + wobble) < 4.2 { setSym(x, y, .water) }
            }
        }
        // 三处浅滩（陆地单位能过的地方）：沿垂直于河的方向整条切过去，不管河怎么弯都能连通
        let fords = [0.25, 0.5, 0.75]
        for f in fords {
            let cx = Int(Double(w) * f), cy = h - 1 - cx
            for k in -10...10 {
                for off in [(0, 0), (1, 0), (0, 1), (-1, 0), (0, -1)] {
                    let x = cx + k + off.0, y = cy + k + off.1
                    if m.inBounds(x, y) && m.terrain[m.idx(x, y)] == .water { setSym(x, y, .shallow) }
                }
            }
        }
        // 岩石簇（避开基地和河）
        let start = Cell(8, 8)
        for _ in 0..<14 {
            let cx = rng.int(w), cy = rng.int(h)
            if abs(cx - start.x) + abs(cy - start.y) < 16 { continue }
            if abs(cx - (w - 1 - start.x)) + abs(cy - (h - 1 - start.y)) < 16 { continue }
            let r = rng.range(1.2, 2.8)
            for dx in -3...3 { for dy in -3...3 where Double(dx * dx + dy * dy) <= r * r {
                let x = cx + dx, y = cy + dy
                if m.inBounds(x, y) && m.terrain[m.idx(x, y)] == .sand { setSym(x, y, .rock) }
            } }
        }
        // 基地附近清空
        for dx in -7...7 { for dy in -7...7 { setSym(start.x + dx, start.y + dy, .sand) } }

        func oreField(_ cx: Int, _ cy: Int, _ r: Double, _ amount: Double) {
            for dx in -4...4 { for dy in -4...4 where Double(dx * dx + dy * dy) <= r * r {
                let x = cx + dx, y = cy + dy
                guard m.inBounds(x, y) else { continue }
                for (px, py) in [(x, y), (w - 1 - x, h - 1 - y)] {
                    let i = m.idx(px, py)
                    if m.terrain[i] == .sand { m.ore[i] = amount; m.oreMax[i] = amount }
                }
            } }
        }
        oreField(start.x + 9, start.y + 2, 2.6, 500)     // 门口矿
        oreField(start.x + 2, start.y + 22, 2.8, 500)    // 扩张矿 A
        oreField(start.x + 22, start.y + 1, 2.8, 500)    // 扩张矿 B
        oreField(w / 2 - 6, h / 2 - 6, 2.0, 900)          // 靠中央的高纯度矿（对称后两片）
        m.startCells = [start, Cell(w - 1 - start.x, h - 1 - start.y)]
        // 保险：陆路必须连通，不通就沿对角线开一条浅滩路
        if !m.landConnected(start, m.startCells[1]) {
            for i in 0..<w {
                for off in [(0, 0), (1, 0), (0, 1)] {
                    let x = i + off.0, y = i + off.1
                    guard m.inBounds(x, y) else { continue }
                    let t = m.terrain[m.idx(x, y)]
                    if t == .water { setSym(x, y, .shallow) } else if t == .rock { setSym(x, y, .sand) }
                }
            }
        }
        return m
    }

    /// 陆地单位能不能从 a 走到 b（只看地形）
    func landConnected(_ a: Cell, _ b: Cell) -> Bool {
        var seen = [Bool](repeating: false, count: width * height)
        var q = [idx(a.x, a.y)]
        seen[q[0]] = true
        var head = 0
        let target = idx(b.x, b.y)
        while head < q.count {
            let i = q[head]; head += 1
            if i == target { return true }
            let x = i % width, y = i / width
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard inBounds(nx, ny) else { continue }
                let j = idx(nx, ny)
                if seen[j] { continue }
                let t = terrain[j]
                if t == .sand || t == .shallow { seen[j] = true; q.append(j) }
            }
        }
        return false
    }
}
