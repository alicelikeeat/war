import Foundation

public enum Terrain: UInt8 { case sand = 0, rock, water, shallow }

/// 对战地图的玩法：经典（固定大小）、无尽（越探索越大）、城市战（世界地图模式里的一座城）。
public enum MapMode: Int, Codable { case classic = 0, infinite, city }

/// 地图生成参数。世界地图里每座城市有自己的一套（沿河、湖区、峡谷、海岸……）。
public struct MapStyle: Codable, Equatable {
    public var size: Int = 64
    public var river: Double = 4.2        // 河的半宽，0 = 没有河
    public var fords: Int = 3
    public var rocks: Int = 14
    public var lakes: Int = 0             // 额外的湖（中心对称成对出现）
    public var oreMul: Double = 1
    public var coast: Bool = false        // 地图两角是海
    public init() {}
    public static let classic = MapStyle()
}

/// 网格地图。陆地单位走 sand/shallow；两栖单位还能走 water；rock 谁都不能走。
/// 坐标是绝对格子坐标；数组只存当前已生成的矩形 [ox, ox+width) × [oy, oy+height)。
/// 无尽模式下矩形会随着探索向外扩张。开局区放在坐标 (2^20, 2^20) 附近，往任何方向都能走上百万格，实际上没有边界；
/// 内存只跟已探索的面积有关。
public final class GameMap {
    public private(set) var ox = 0
    public private(set) var oy = 0
    public private(set) var width: Int
    public private(set) var height: Int
    public let worldW: Int
    public let worldH: Int
    public let infinite: Bool
    public let seed: UInt64
    public var terrain: [Terrain]
    /// 每格辉砂储量（0 表示没有）
    public var ore: [Double]
    public var oreMax: [Double]
    /// 被建筑占用的格子（建筑 id，-1 = 空）
    public var occupant: [Int]
    public var startCells: [Cell] = []
    public var version = 0            // 地形或建筑变化时递增，寻路缓存据此失效
    public private(set) var extentVersion = 0   // 地图变大时递增，渲染据此补画新地块
    /// 最近一次扩张新长出来的、带矿的格子（新下标）
    public private(set) var lastNewOre: [Int] = []
    /// 开局区域的中心（无尽模式里不是整张图的中心）
    public var center = Vec2(32, 32)

    public init(width: Int, height: Int, worldW: Int? = nil, worldH: Int? = nil, ox: Int = 0, oy: Int = 0, infinite: Bool = false, seed: UInt64 = 0) {
        self.width = width; self.height = height; self.ox = ox; self.oy = oy
        self.worldW = worldW ?? width; self.worldH = worldH ?? height
        self.infinite = infinite; self.seed = seed
        terrain = Array(repeating: .sand, count: width * height)
        ore = Array(repeating: 0, count: width * height)
        oreMax = Array(repeating: 0, count: width * height)
        occupant = Array(repeating: -1, count: width * height)
        center = Vec2(Double(ox) + Double(width) / 2, Double(oy) + Double(height) / 2)
    }

    @inline(__always) public func idx(_ x: Int, _ y: Int) -> Int { (y - oy) * width + (x - ox) }
    @inline(__always) public func inBounds(_ x: Int, _ y: Int) -> Bool { x >= ox && y >= oy && x < ox + width && y < oy + height }
    @inline(__always) public func cellAt(_ i: Int) -> Cell { Cell(ox + i % width, oy + i / width) }
    @inline(__always) public func cellOf(_ p: Vec2) -> Cell { Cell(clamp(Int(p.x), ox, ox + width - 1), clamp(Int(p.y), oy, oy + height - 1)) }
    public var cellCount: Int { width * height }
    public var minX: Double { Double(ox) }
    public var minY: Double { Double(oy) }
    public var maxX: Double { Double(ox + width) }
    public var maxY: Double { Double(oy + height) }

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

    // MARK: 无尽模式：向外扩张

    /// 把已生成区域扩到至少覆盖 [x0, x1) × [y0, y1)（按 16 格对齐，不超过世界边界）。
    /// 返回旧下标到新下标的换算，调用方用它搬运自己按下标存的数据；没变化时返回 nil。
    public func grow(x0: Int, y0: Int, x1: Int, y1: Int) -> ((Int) -> Int)? {
        if x0 >= ox && y0 >= oy && x1 <= ox + width && y1 <= oy + height { return nil }
        // 一次多长一些（至少 16 格，地图越大一次长得越多），减少搬数组的次数
        let pad = max(16, min(width, height) / 5)
        let ex0 = x0 < ox ? x0 - pad : ox, ey0 = y0 < oy ? y0 - pad : oy
        let ex1 = x1 > ox + width ? x1 + pad : ox + width, ey1 = y1 > oy + height ? y1 + pad : oy + height
        let nx0 = max(0, min(ox, (ex0 / 16) * 16)), ny0 = max(0, min(oy, (ey0 / 16) * 16))
        let nx1 = min(worldW, max(ox + width, ((ex1 + 15) / 16) * 16)), ny1 = min(worldH, max(oy + height, ((ey1 + 15) / 16) * 16))
        if nx0 == ox && ny0 == oy && nx1 == ox + width && ny1 == oy + height { return nil }
        var newOre: [Int] = []
        let oOx = ox, oOy = oy, oW = width, oH = height
        let nW = nx1 - nx0, nH = ny1 - ny0
        var t = [Terrain](repeating: .sand, count: nW * nH)
        var o = [Double](repeating: 0, count: nW * nH)
        var om = [Double](repeating: 0, count: nW * nH)
        var oc = [Int](repeating: -1, count: nW * nH)
        for y in ny0..<ny1 {
            for x in nx0..<nx1 {
                let j = (y - ny0) * nW + (x - nx0)
                if x >= oOx && x < oOx + oW && y >= oOy && y < oOy + oH {
                    let i = (y - oOy) * oW + (x - oOx)
                    t[j] = terrain[i]; o[j] = ore[i]; om[j] = oreMax[i]; oc[j] = occupant[i]
                } else {
                    let g = GameMap.wild(x, y, seed: seed, center: center)
                    t[j] = g.0; o[j] = g.1; om[j] = g.1
                    if g.1 > 0 { newOre.append(j) }
                }
            }
        }
        terrain = t; ore = o; oreMax = om; occupant = oc
        lastNewOre = newOre
        ox = nx0; oy = ny0; width = nW; height = nH
        version += 1; extentVersion += 1
        return { i in (oOy + i / oW - ny0) * nW + (oOx + i % oW - nx0) }
    }

    /// 无尽模式里开局区域之外的地形：只由坐标和种子决定，和探索顺序无关。
    static func wild(_ x: Int, _ y: Int, seed: UInt64, center: Vec2) -> (Terrain, Double) {
        let fx = Double(x), fy = Double(y)
        let h = valueNoise(fx / 11, fy / 11, seed) * 0.65 + valueNoise(fx / 4.5, fy / 4.5, seed ^ 0x9E37) * 0.35
        let t: Terrain
        if h > 0.74 { t = .rock }
        else if h < 0.2 { t = .water }
        else if h < 0.25 { t = .shallow }
        else { t = .sand }
        guard t == .sand else { return (t, 0) }
        let n = valueNoise(fx / 5, fy / 5, seed ^ 0x51ED)
        if n > 0.8 {
            // 离开局区越远，矿越富
            let d = Vec2(fx, fy).dist(center)
            return (.sand, min(1400, 450 + d * 3.5))
        }
        return (.sand, 0)
    }

    static func hash(_ x: Int, _ y: Int, _ seed: UInt64) -> Double {
        var h = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15 ^ UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F ^ seed
        h ^= h >> 33; h = h &* 0xFF51AFD7ED558CCD; h ^= h >> 33; h = h &* 0xC4CEB9FE1A85EC53; h ^= h >> 33
        return Double(h >> 11) / Double(1 << 53)
    }

    static func valueNoise(_ x: Double, _ y: Double, _ seed: UInt64) -> Double {
        let x0 = Int(floor(x)), y0 = Int(floor(y))
        let tx = x - floor(x), ty = y - floor(y)
        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
        let a = hash(x0, y0, seed), b = hash(x0 + 1, y0, seed), c = hash(x0, y0 + 1, seed), d = hash(x0 + 1, y0 + 1, seed)
        let top: Double = a + (b - a) * sx
        let bot: Double = c + (d - c) * sx
        return top + (bot - top) * sy
    }

    /// 无尽模式开局：96×96 的对称起始区放在大世界中间，外面随探索生成。
    public static func generateInfinite(seed: UInt64) -> GameMap {
        var st = MapStyle()
        st.size = 80
        let base = generate(seed: seed, style: st)
        let world = 1 << 21
        let o = world / 2 - st.size / 2
        let m = GameMap(width: st.size, height: st.size, worldW: world, worldH: world, ox: o, oy: o, infinite: true, seed: seed)
        m.terrain = base.terrain; m.ore = base.ore; m.oreMax = base.oreMax
        m.startCells = base.startCells.map { Cell($0.x + o, $0.y + o) }
        m.center = Vec2(Double(o) + Double(st.size) / 2, Double(o) + Double(st.size) / 2)
        // 起始区外面先生成一圈，开局就能看到"外面还有"
        _ = m.grow(x0: o - 16, y0: o - 16, x1: o + st.size + 16, y1: o + st.size + 16)
        return m
    }

    // MARK: 生成

    /// 两人中心对称地图：中间一条河，三处浅滩，每家门口一片矿，左右各一片扩张矿，中央一片高纯度矿。
    public static func generate(seed: UInt64, style: MapStyle = .classic) -> GameMap {
        let width = style.size, height = style.size
        let m = GameMap(width: width, height: height, seed: seed)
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
                if style.river > 0 && abs(d + wobble) < style.river { setSym(x, y, .water) }
            }
        }
        // 三处浅滩（陆地单位能过的地方）：沿垂直于河的方向整条切过去，不管河怎么弯都能连通
        let fords: [Double] = style.fords <= 1 ? [0.5] : (0..<style.fords).map { 0.25 + 0.5 * Double($0) / Double(style.fords - 1) }
        for f in fords where style.river > 0 {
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
        // 海岸：两个角落是海，边缘有浅水
        if style.coast {
            for x in 0..<w { for y in 0..<h {
                let d = Double(w - 1 - x + y)   // 到左上角（地图坐标 x 小 y 大）的距离
                if d < Double(w) * 0.32 { setSym(x, y, d < Double(w) * 0.26 ? .water : .shallow) }
            } }
        }
        // 湖
        for _ in 0..<style.lakes {
            let cx = rng.int(w), cy = rng.int(h)
            let r = rng.range(2.5, 4.5)
            for dx in -5...5 { for dy in -5...5 {
                let dd = Double(dx * dx + dy * dy)
                if dd <= r * r { setSym(cx + dx, cy + dy, dd <= (r - 1.2) * (r - 1.2) ? .water : .shallow) }
            } }
        }
        for _ in 0..<style.rocks {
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
        let k = style.oreMul
        oreField(start.x + 9, start.y + 2, 2.6, 500)     // 门口矿（各模式都一样，保证开局公平）
        oreField(start.x + 2, start.y + 22, 2.8, 500 * k)    // 扩张矿 A
        oreField(start.x + 22, start.y + 1, 2.8, 500 * k)    // 扩张矿 B
        oreField(w / 2 - 6, h / 2 - 6, 2.0, 900 * k)          // 靠中央的高纯度矿（对称后两片）
        if w >= 80 { oreField(start.x + 30, start.y + 30, 2.6, 700 * k) }
        m.startCells = [start, Cell(w - 1 - start.x, h - 1 - start.y)]
        m.center = Vec2(Double(w) / 2, Double(h) / 2)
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
            let c = cellAt(i)
            let x = c.x, y = c.y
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
