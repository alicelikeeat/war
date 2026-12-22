import Foundation

// MARK: 城市地形 → 对战地图

/// 世界地图里每座城市的地形，决定城市战用什么地图。
public enum CityTerrain: Int, Codable, CaseIterable {
    case riverDelta = 0, desertBasin, canyon, lakeland, coastal, highland

    public var zh: String { ["河口平原", "沙漠盆地", "峡谷", "湖区", "海岸", "高原"][rawValue] }
    public var en: String { ["River delta", "Desert basin", "Canyon", "Lakeland", "Coast", "Highland"][rawValue] }
    public var symbol: String { ["water.waves", "sun.dust.fill", "mountain.2.fill", "drop.fill", "sailboat.fill", "cloud.fill"][rawValue] }

    public func style(size: Int) -> MapStyle {
        var s = MapStyle()
        s.size = size
        switch self {
        case .riverDelta: s.river = 5.0; s.fords = 4; s.rocks = 6; s.oreMul = 1.1
        case .desertBasin: s.river = 0; s.rocks = 10; s.oreMul = 1.3
        case .canyon: s.river = 3.0; s.fords = 2; s.rocks = 26
        case .lakeland: s.river = 0; s.lakes = 5; s.rocks = 8
        case .coastal: s.river = 3.2; s.fords = 3; s.coast = true; s.rocks = 10
        case .highland: s.river = 2.6; s.fords = 3; s.rocks = 20; s.oreMul = 0.9
        }
        return s
    }
}

// MARK: 世界地图（全部虚构）

public struct WPoint: Codable, Equatable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public func dist(_ o: WPoint) -> Double { ((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)).squareRoot() }
}

public struct WCountry: Codable, Identifiable {
    public let id: Int
    public let zh: String
    public let en: String
    public let faction: Faction
    public let mottoZh: String
    public let mottoEn: String
    public var capital: Int
}

public struct WCity: Codable, Identifiable {
    public let id: Int
    public let zh: String
    public let en: String
    public let pos: WPoint          // 公里，原点在西北角，y 向南
    public let terrain: CityTerrain
    public let population: Int      // 万人
    public var country: Int
    public var capital: Bool
    public var neighbors: [Int]
    public var tier: Int            // 1–3，守军强度
}

/// 一张虚构大陆：国家、城市、道路。只由种子决定，存档里只存种子和占领情况。
public final class WorldAtlas {
    public static let widthKm = 4200.0
    public static let heightKm = 2800.0
    public let seed: UInt64
    public private(set) var countries: [WCountry] = []
    public private(set) var cities: [WCity] = []

    public init(seed: UInt64) {
        self.seed = seed
        generate()
    }

    /// 陆地高度（>0.5 是陆地）：一块中心大陆，边缘碎成半岛和小岛。
    public func height(_ x: Double, _ y: Double) -> Double {
        let nx = x / WorldAtlas.widthKm - 0.5, ny = y / WorldAtlas.heightKm - 0.5
        let r = (nx * nx * 1.1 + ny * ny * 2.0).squareRoot()
        let n = GameMap.valueNoise(x / 520, y / 520, seed) * 0.55 + GameMap.valueNoise(x / 190, y / 190, seed ^ 0x77) * 0.3 + GameMap.valueNoise(x / 70, y / 70, seed ^ 0x99) * 0.15
        return n + 0.58 - r * 1.25
    }
    public func isLand(_ x: Double, _ y: Double) -> Bool { height(x, y) > 0.5 }

    /// 某点归哪个国家（最近城市所属，-1 = 海）
    public func countryAt(_ x: Double, _ y: Double, owners: [Int]? = nil) -> Int {
        guard isLand(x, y) else { return -1 }
        var best = -1, bd = Double.infinity
        let p = WPoint(x, y)
        for c in cities {
            let d = c.pos.dist(p)
            if d < bd { bd = d; best = owners?[c.id] ?? c.country }
        }
        return best
    }

    private static let countryNames: [(String, String, String, String)] = [
        ("赤岩联邦", "Redcrag Federation", "钢筋就是信仰", "Rebar is faith"),
        ("澜湾共同体", "Lanbay Commonwealth", "潮水从不回头", "The tide never turns back"),
        ("镜塔公国", "Mirrorspire Duchy", "看见的未必是真的", "Seeing is not believing"),
        ("森穹议境", "Sylvan Dome Concord", "慢慢长，长得久", "Grow slow, grow long"),
        ("星幕自由邦", "Starveil Free State", "聚光灯下没有输家", "No losers under the spotlight"),
        ("灰原王国", "Ashmere Kingdom", "风沙磨出王冠", "The wind carves the crown"),
        ("金潮群岛", "Goldtide Isles", "金子会游泳", "Gold can swim"),
    ]
    private static let nameA: [(String, String)] = [("白", "White"), ("金", "Gold"), ("雾", "Mist"), ("赤", "Red"), ("青", "Azure"), ("霜", "Frost"),
                                                    ("鸣", "Echo"), ("澜", "Wave"), ("石", "Stone"), ("星", "Star"), ("苇", "Reed"), ("岚", "Haze"),
                                                    ("沙", "Sand"), ("铁", "Iron"), ("月", "Moon"), ("松", "Pine"), ("潮", "Tide"), ("烬", "Ember"),
                                                    ("琥", "Amber"), ("鹭", "Heron"), ("银", "Silver"), ("枫", "Maple"), ("雷", "Thunder"), ("砂", "Glim")]
    private static let nameB: [(String, String)] = [("港", "port"), ("堡", "hold"), ("城", "burg"), ("渡", "ford"), ("原", "field"), ("峡", "gorge"),
                                                    ("湾", "bay"), ("岭", "ridge"), ("泉", "spring"), ("关", "gate"), ("州", "shire"), ("镇", "stead")]

    private func generate() {
        var rng = RNG(seed: seed ^ 0xC17)
        // 1. 在陆地上撒城市（彼此至少相隔 260 公里）
        var pts: [WPoint] = []
        var tries = 0
        while pts.count < 38 && tries < 20000 {
            tries += 1
            let p = WPoint(rng.range(150, WorldAtlas.widthKm - 150), rng.range(150, WorldAtlas.heightKm - 150))
            guard isLand(p.x, p.y), height(p.x, p.y) > 0.53 else { continue }
            if pts.contains(where: { $0.dist(p) < 270 }) { continue }
            pts.append(p)
        }
        // 2. 首都：最远点采样，7 个国家
        let nC = min(WorldAtlas.countryNames.count, max(3, pts.count / 5))
        var caps: [Int] = [rng.int(pts.count)]
        while caps.count < nC {
            var best = 0, bd = -1.0
            for (i, p) in pts.enumerated() {
                let d = caps.map { pts[$0].dist(p) }.min()!
                if d > bd { bd = d; best = i }
            }
            caps.append(best)
        }
        let factions = Faction.allCases
        for k in 0..<nC {
            let n = WorldAtlas.countryNames[k]
            countries.append(WCountry(id: k, zh: n.0, en: n.1, faction: factions[k % factions.count], mottoZh: n.2, mottoEn: n.3, capital: caps[k]))
        }
        // 3. 城市：归最近的首都；地形看海岸和高度；起名不重复
        var used = Set<String>()
        for (i, p) in pts.enumerated() {
            let owner = (0..<nC).min { pts[caps[$0]].dist(p) < pts[caps[$1]].dist(p) }!
            var coast = false
            for a in stride(from: 0.0, to: 6.28, by: 0.785) where !isLand(p.x + cos(a) * 140, p.y + sin(a) * 140) { coast = true; break }
            let h = height(p.x, p.y)
            let terrain: CityTerrain
            if coast { terrain = .coastal }
            else if h > 0.82 { terrain = rng.chance(0.5) ? .canyon : .highland }
            else if h < 0.6 { terrain = rng.chance(0.5) ? .riverDelta : .lakeland }
            else { terrain = [.desertBasin, .riverDelta, .lakeland, .highland][rng.int(4)] }
            var zh = "", en = ""
            for _ in 0..<50 {
                let a = WorldAtlas.nameA[rng.int(WorldAtlas.nameA.count)], b = WorldAtlas.nameB[rng.int(WorldAtlas.nameB.count)]
                zh = a.0 + b.0; en = a.1 + b.1
                if !used.contains(zh) { break }
            }
            used.insert(zh)
            let isCap = caps.contains(i)
            cities.append(WCity(id: i, zh: zh, en: en, pos: p, terrain: terrain, population: isCap ? 180 + rng.int(320) : 12 + rng.int(150),
                                country: owner, capital: isCap, neighbors: [], tier: isCap ? 3 : 1))
        }
        // 4. 道路：附近的城市连起来（至少连 2 个最近的）
        for i in cities.indices {
            let order = cities.indices.filter { $0 != i }.sorted { cities[$0].pos.dist(cities[i].pos) < cities[$1].pos.dist(cities[i].pos) }
            var ns = Array(order.prefix(2))
            for j in order.dropFirst(2) where cities[j].pos.dist(cities[i].pos) < 560 { ns.append(j) }
            for j in ns {
                if !cities[i].neighbors.contains(j) { cities[i].neighbors.append(j) }
                if !cities[j].neighbors.contains(i) { cities[j].neighbors.append(i) }
            }
        }
        // 5. 守军强度：首都 3；离首都近的 2；其余 1
        for i in cities.indices where !cities[i].capital {
            let cap = cities[countries[cities[i].country].capital]
            cities[i].tier = cap.pos.dist(cities[i].pos) < 600 ? 2 : 1
        }
    }
}

// MARK: 战役进度

public struct CampaignState: Codable, Equatable {
    public var seed: UInt64
    public var player: Int                 // 玩家国家 id
    public var owner: [Int]                // 每座城市现在归谁
    public var turn = 1
    public var difficulty: Difficulty
    public var threats: [Int: Int] = [:]   // 城市 id → 被敌国反攻的剩余回合数
    public var log: [String] = []
    public var won = false
    public var lost = false

    public init(seed: UInt64, player: Int, atlas: WorldAtlas, difficulty: Difficulty) {
        self.seed = seed; self.player = player; self.difficulty = difficulty
        owner = atlas.cities.map { $0.country }
    }

    public func canAttack(_ city: Int, _ atlas: WorldAtlas) -> Bool {
        guard owner[city] != player else { return false }
        return atlas.cities[city].neighbors.contains { owner[$0] == player }
    }

    public func alive(_ country: Int) -> Bool { owner.contains(country) }

    /// 城市战的对战设置：攻打（或守卫）某座城市
    public func battle(for city: Int, atlas: WorldAtlas) -> (MatchSetup, Difficulty, Faction) {
        let c = atlas.cities[city]
        let enemyCountry: Int
        if owner[city] == player {
            // 守城：对手是旁边最强的敌国
            enemyCountry = c.neighbors.map { owner[$0] }.first { $0 != player } ?? (player + 1) % atlas.countries.count
        } else { enemyCountry = owner[city] }
        let f = atlas.countries[enemyCountry].faction
        var setup = MatchSetup(seed: seed ^ UInt64(city * 7919 + turn * 104729), factions: [atlas.countries[player].faction, f])
        setup.mode = .city
        setup.style = c.terrain.style(size: [64, 72, 80][min(2, c.tier - 1)])
        setup.maxTime = 45 * 60
        var d = difficulty
        if c.tier == 3, let up = Difficulty(rawValue: d.rawValue + 1) { d = up }
        if c.tier == 1, d.rawValue > 0, let down = Difficulty(rawValue: d.rawValue - 1) { d = down }
        return (setup, d, f)
    }

    /// 一场城市战打完：更新占领，然后敌国行动。
    public mutating func resolve(city: Int, won: Bool, atlas: WorldAtlas, isZh: Bool) {
        let c = atlas.cities[city]
        let name = isZh ? c.zh : c.en
        if owner[city] == player {
            if won { threats[city] = nil; log.append(isZh ? "第 \(turn) 回合：守住了\(name)" : "Turn \(turn): held \(name)") }
            else { owner[city] = enemyNeighbor(of: city, atlas) ?? owner[city]; threats[city] = nil; log.append(isZh ? "第 \(turn) 回合：\(name)失守" : "Turn \(turn): lost \(name)") }
        } else {
            if won { owner[city] = player; threats[city] = nil; log.append(isZh ? "第 \(turn) 回合：攻下\(name)" : "Turn \(turn): captured \(name)") }
            else { log.append(isZh ? "第 \(turn) 回合：进攻\(name)失利" : "Turn \(turn): attack on \(name) failed") }
        }
        enemyTurn(atlas: atlas, justTaken: won ? city : -1, isZh: isZh)
        turn += 1
        checkEnd(atlas)
    }

    private func enemyNeighbor(of city: Int, _ atlas: WorldAtlas) -> Int? {
        atlas.cities[city].neighbors.map { owner[$0] }.first { $0 != player }
    }

    /// 敌国回合：被威胁满 2 回合没人管的城市失守；再随机挑边境城市发起新的反攻。
    private mutating func enemyTurn(atlas: WorldAtlas, justTaken: Int, isZh: Bool) {
        var rng = RNG(seed: seed ^ UInt64(turn * 31337))
        for (city, left) in threats {
            // 首都不会因为没人去守就直接丢：要打输守城战才算
            if left <= 1 && atlas.cities[city].capital { threats[city] = 1; continue }
            if left <= 1 {
                if let e = enemyNeighbor(of: city, atlas) {
                    owner[city] = e
                    let c = atlas.cities[city]
                    log.append(isZh ? "第 \(turn) 回合：\(c.zh)无人驰援，被\(atlas.countries[e].zh)占领" : "Turn \(turn): \(c.en) fell to \(atlas.countries[e].en)")
                }
                threats[city] = nil
            } else { threats[city] = left - 1 }
        }
        let border = atlas.cities.indices.filter { owner[$0] == player && $0 != justTaken && threats[$0] == nil && enemyNeighbor(of: $0, atlas) != nil }
        if !border.isEmpty && rng.chance(0.45) {
            let city = border[rng.int(border.count)]
            threats[city] = 2
            let c = atlas.cities[city]
            let e = enemyNeighbor(of: city, atlas)!
            log.append(isZh ? "第 \(turn) 回合：\(atlas.countries[e].zh)反攻\(c.zh)，两回合内去守城，不然会失守" : "Turn \(turn): \(atlas.countries[e].en) is attacking \(c.en). Defend within 2 turns")
        }
    }

    private mutating func checkEnd(_ atlas: WorldAtlas) {
        if owner[atlas.countries[player].capital] != player { lost = true }
        if atlas.countries.allSatisfy({ $0.id == player || owner[$0.capital] == player }) { won = true }
    }
}
