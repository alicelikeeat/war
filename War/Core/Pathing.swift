import Foundation

/// 流场：一组单位去同一个目的地时只算一张，全组共享。
public final class FlowField {
    public let goal: Int
    public let moveClass: MoveClass
    public let version: Int
    /// 每格到目标的代价，Double.infinity = 不可达
    public var cost: [Float]
    public var lastUsed = 0

    init(goal: Int, moveClass: MoveClass, version: Int, count: Int) {
        self.goal = goal; self.moveClass = moveClass; self.version = version
        cost = Array(repeating: .infinity, count: count)
    }

    /// 在 p 所在格子里，朝代价最低的邻格走的方向。
    public func direction(at p: Vec2, map: GameMap) -> Vec2? {
        let c = map.cellOf(p)
        let here = cost[map.idx(c.x, c.y)]
        var best = here
        var bestDir: Vec2? = nil
        for (dx, dy) in Pathing.dirs8 {
            let nx = c.x + dx, ny = c.y + dy
            guard map.inBounds(nx, ny) else { continue }
            if dx != 0 && dy != 0 {
                // 不切角
                if !map.passable(c.x + dx, c.y, moveClass) || !map.passable(c.x, c.y + dy, moveClass) { continue }
            }
            let v = cost[map.idx(nx, ny)]
            if v < best { best = v; bestDir = Vec2(Double(nx) + 0.5, Double(ny) + 0.5) - p }
        }
        return bestDir?.normalized
    }
}

public final class Pathing {
    static let window = 72
    static let dirs8: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
    let map: GameMap
    private var cache: [Int: FlowField] = [:]   // key = goal * 4 + moveClass
    private var clock = 0
    public var computedThisTick = 0
    public var budgetPerTick = 12
    public var totalComputed = 0

    init(map: GameMap) { self.map = map }

    func tick() { clock += 1; computedThisTick = 0 }

    func cached(to goal: Cell, _ mc: MoveClass) -> FlowField? {
        let key = map.idx(goal.x, goal.y) * 4 + mc.rawValue
        if let f = cache[key], f.version == map.version { f.lastUsed = clock; return f }
        return nil
    }

    /// 取（或计算）通往 goal 的流场。预算用完时返回 nil，单位这一帧直线走。
    func field(to goal: Cell, _ mc: MoveClass) -> FlowField? {
        let g = map.idx(goal.x, goal.y)
        let key = g * 4 + mc.rawValue
        if let f = cache[key], f.version == map.version { f.lastUsed = clock; return f }
        guard computedThisTick < budgetPerTick else { return nil }
        computedThisTick += 1
        totalComputed += 1
        let f = compute(goal: goal, mc)
        f.lastUsed = clock
        if cache.count >= 96 {
            // 丢掉最久没用的
            if let old = cache.min(by: { $0.value.lastUsed < $1.value.lastUsed })?.key { cache.removeValue(forKey: old) }
        }
        cache[key] = f
        return f
    }

    private func compute(goal: Cell, _ mc: MoveClass) -> FlowField {
        let n = map.cellCount
        let f = FlowField(goal: map.idx(goal.x, goal.y), moveClass: mc, version: map.version, count: n)
        // 目标格不可走（建筑、岩石）时，以它周围一圈可走格为起点
        var seeds: [Int] = []
        if map.passable(goal.x, goal.y, mc) {
            seeds = [map.idx(goal.x, goal.y)]
        } else {
            var r = 1
            while seeds.isEmpty && r < 12 {
                for dx in -r...r { for dy in -r...r where abs(dx) == r || abs(dy) == r {
                    if map.passable(goal.x + dx, goal.y + dy, mc) { seeds.append(map.idx(goal.x + dx, goal.y + dy)) }
                } }
                r += 1
            }
        }
        var heap = MinHeap()
        for s in seeds { f.cost[s] = 0; heap.push(0, s) }
        // 大地图（无尽模式）只在目标周围一个窗口里算，窗口外的单位先直线靠近
        let big = n > 140 * 140
        let wx0 = goal.x - Pathing.window, wx1 = goal.x + Pathing.window
        let wy0 = goal.y - Pathing.window, wy1 = goal.y + Pathing.window
        while let top = heap.pop() {
            let (c, i) = top
            if c > f.cost[i] { continue }
            let here = map.cellAt(i)
            let x = here.x, y = here.y
            for (dx, dy) in Pathing.dirs8 {
                let nx = x + dx, ny = y + dy
                if big && (nx < wx0 || nx > wx1 || ny < wy0 || ny > wy1) { continue }
                guard map.passable(nx, ny, mc) else { continue }
                let diag = dx != 0 && dy != 0
                if diag && (!map.passable(x + dx, y, mc) || !map.passable(x, y + dy, mc)) { continue }
                var step: Float = diag ? 1.414 : 1
                if map.terrain[map.idx(nx, ny)] == .shallow { step *= 1.3 }
                let ni = map.idx(nx, ny)
                let nc = c + step
                if nc < f.cost[ni] { f.cost[ni] = nc; heap.push(nc, ni) }
            }
        }
        return f
    }

    /// 两格之间是否连通（用于 AI 判断能不能走到）
    func reachable(from: Cell, to: Cell, _ mc: MoveClass) -> Bool {
        guard let f = field(to: to, mc) else { return true }
        return f.cost[map.idx(from.x, from.y)] < .infinity
    }
}

struct MinHeap {
    private var keys: [Float] = []
    private var vals: [Int] = []
    var isEmpty: Bool { keys.isEmpty }
    mutating func push(_ k: Float, _ v: Int) {
        keys.append(k); vals.append(v)
        var i = keys.count - 1
        while i > 0 {
            let p = (i - 1) / 2
            if keys[p] <= keys[i] { break }
            keys.swapAt(p, i); vals.swapAt(p, i); i = p
        }
    }
    mutating func pop() -> (Float, Int)? {
        guard !keys.isEmpty else { return nil }
        let top = (keys[0], vals[0])
        let last = keys.count - 1
        keys.swapAt(0, last); vals.swapAt(0, last)
        keys.removeLast(); vals.removeLast()
        var i = 0
        let n = keys.count
        while true {
            let l = 2 * i + 1, r = l + 1
            var m = i
            if l < n && keys[l] < keys[m] { m = l }
            if r < n && keys[r] < keys[m] { m = r }
            if m == i { break }
            keys.swapAt(m, i); vals.swapAt(m, i); i = m
        }
        return top
    }
}
