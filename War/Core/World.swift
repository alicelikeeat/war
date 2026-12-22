import Foundation

public struct MatchSetup {
    public var seed: UInt64
    public var factions: [Faction]          // 每个玩家的阵营，下标 = 玩家 id
    public var startMoney: Double = 4000
    public var maxTime: Double = 30 * 60
    public var mode: MapMode = .classic
    public var style: MapStyle = .classic
    public init(seed: UInt64, factions: [Faction]) { self.seed = seed; self.factions = factions }
}

public final class World {
    public static let tickRate = 15.0
    public static let dt = 1.0 / tickRate

    public let map: GameMap
    public let setup: MatchSetup
    public private(set) var players: [Player] = []
    public private(set) var units: [Unit] = []
    public private(set) var buildings: [Building] = []
    public private(set) var unitById: [Int: Unit] = [:]
    public private(set) var buildingById: [Int: Building] = [:]
    public var time: Double = 0
    public var tick: Int = 0
    public var rng: RNG
    public var events: [SimEvent] = []
    public var keepEvents = false
    public var winnerTeam: Int? = nil
    public var over = false
    let pathing: Pathing
    private var nextId = 1
    public private(set) var oreCells: [Int] = []
    // 空间哈希：4×4 格一个桶
    private let bucketSize = 4
    private var bucketsW = 0
    private var bucketsH = 0
    private var bucketOx = 0, bucketOy = 0
    private var visLists: [[Int]] = []
    private var buckets: [[Unit]] = []
    private var usedBuckets: [Int] = []
    private var visCircles: [Int: [(Int, Int)]] = [:]
    private var firstBlood = false
    private var bcount: [[Int]] = []

    public init(setup: MatchSetup) {
        self.setup = setup
        map = setup.mode == .infinite ? GameMap.generateInfinite(seed: setup.seed) : GameMap.generate(seed: setup.seed, style: setup.style)
        rng = RNG(seed: setup.seed ^ 0xA5A5_5A5A)
        pathing = Pathing(map: map)
        resizeBuckets()
        for i in 0..<map.cellCount where map.oreMax[i] > 0 { oreCells.append(i) }
        bcount = Array(repeating: Array(repeating: 0, count: BuildingKind.allCases.count), count: setup.factions.count)
        for (i, f) in setup.factions.enumerated() {
            let p = Player(id: i, team: i, faction: f, money: setup.startMoney, cells: map.cellCount)
            players.append(p)
            let start = map.startCells[i % map.startCells.count]
            let hq = placeBuildingUnchecked(player: i, kind: .hq, origin: Cell(start.x - 1, start.y - 1))
            spawnCommander(player: i, near: hq)
            // 开局送一辆采砂车之外不送别的；先给一点视野
        }
        visLists = Array(repeating: [], count: players.count)
        updatePower()
        updateVisibility()
    }

    /// 空间哈希的桶跟着已生成区域走（4×4 格一个桶）
    private func resizeBuckets() {
        bucketOx = map.ox; bucketOy = map.oy
        bucketsW = (map.width + bucketSize - 1) / bucketSize
        bucketsH = (map.height + bucketSize - 1) / bucketSize
        buckets = Array(repeating: [], count: bucketsW * bucketsH)
        usedBuckets.removeAll()
    }
    @inline(__always) private func bx(_ x: Double) -> Int { clamp((Int(x) - bucketOx) / bucketSize, 0, bucketsW - 1) }
    @inline(__always) private func by(_ y: Double) -> Int { clamp((Int(y) - bucketOy) / bucketSize, 0, bucketsH - 1) }

    // MARK: 查询

    public func player(_ id: Int) -> Player { players[id] }
    public func enemies(of p: Int, _ q: Int) -> Bool { players[p].team != players[q].team }
    public func unitsOf(_ p: Int) -> [Unit] { units.filter { $0.owner == p && $0.alive } }
    public func buildingsOf(_ p: Int) -> [Building] { buildings.filter { $0.owner == p && $0.alive } }
    public func has(_ p: Int, _ k: BuildingKind) -> Bool { bcount[p][k.rawValue] > 0 }
    public func count(_ p: Int, _ k: BuildingKind) -> Int { bcount[p][k.rawValue] }
    public func commander(of p: Int) -> Unit? { unitById[players[p].commanderId].flatMap { $0.alive ? $0 : nil } }

    public func isVisible(_ pos: Vec2, to p: Int) -> Bool {
        let c = map.cellOf(pos)
        return players[p].visibility[map.idx(c.x, c.y)] == 2
    }

    /// 单位能不能被玩家 p 看到并攻击
    public func targetable(_ u: Unit, by p: Int) -> Bool {
        guard u.alive else { return false }
        if u.owner == p { return true }
        if time < players[p].revealUntil { return true }
        if !isVisible(u.pos, to: p) { return false }
        if u.def.burrows && burrowed(u) { return false }
        if u.def.stealth && time > u.revealedUntil && time - u.lastFireTime > 2.5 { return false }
        return true
    }

    public func burrowed(_ u: Unit) -> Bool { u.vel.lengthSq > 0.01 && time - u.lastFireTime > 1.5 }

    public func buildingVisible(_ b: Building, to p: Int) -> Bool {
        if b.owner == p { return true }
        if time < players[p].revealUntil { return true }
        for dx in 0..<b.def.size { for dy in 0..<b.def.size {
            if players[p].visibility[map.idx(b.origin.x + dx, b.origin.y + dy)] == 2 { return true }
        } }
        return false
    }

    public func canBuild(_ p: Int, _ k: BuildingKind) -> Bool {
        let d = GameData.building(players[p].faction, k)
        if k == .hq { return false }
        return d.prereq.allSatisfy { has(p, $0) } && has(p, .hq)
    }

    /// 当前人口（含排队中的）
    public func population(_ p: Int) -> Int {
        let alive = units.reduce(0) { $0 + (($1.owner == p && $1.alive && $1.def.role != .commander && $1.def.role != .decoy) ? 1 : 0) }
        let queued = players[p].unitQueues.values.reduce(0) { $0 + $1.count }
        return alive + queued
    }

    public func canTrain(_ p: Int, _ def: UnitDef) -> Bool {
        guard def.role != .commander && def.role != .decoy else { return false }
        if !has(p, def.producedAt) { return false }
        if def.needsTech && !has(p, .tech) { return false }
        return true
    }

    public func validPlacement(_ p: Int, _ k: BuildingKind, _ origin: Cell) -> Bool {
        let d = GameData.building(players[p].faction, k)
        for dx in 0..<d.size { for dy in 0..<d.size {
            if !map.buildable(origin.x + dx, origin.y + dy) { return false }
        } }
        // 不能压在单位身上
        let c = Vec2(Double(origin.x) + Double(d.size) / 2, Double(origin.y) + Double(d.size) / 2)
        let half = Double(d.size) / 2 + 0.2
        for u in nearbyUnits(c, Double(d.size)) where abs(u.pos.x - c.x) < half && abs(u.pos.y - c.y) < half { return false }
        // 建造范围
        return buildings.contains { $0.owner == p && $0.alive && $0.center.dist(c) <= GameData.buildRadius + Double($0.def.size) / 2 }
    }

    // MARK: 指令

    public func commandMove(_ ids: [Int], to target: Vec2, attackMove: Bool, waypoints: [Vec2] = []) {
        let us = ids.compactMap { unitById[$0] }.filter { $0.alive }
        let n = Double(us.count)
        for u in us where u.alive {
            if u.deployed { continue }
            u.waypoints = waypoints
            u.goal = waypoints.first ?? target
            if !waypoints.isEmpty { u.waypoints = Array(waypoints.dropFirst()) + [target] }
            u.order = attackMove ? .attackMove : .move
            u.targetId = -1
            u.arriveRadius = 0.6 + (n - 1).squareRoot() * 0.45
            u.guardPoint = target
            if u.def.role == .harvester { u.harvestState = .seek }
        }
    }

    public func commandAttack(_ ids: [Int], target: Int) {
        for id in ids { if let u = unitById[id], u.alive, u.isCombat { u.order = .attack(target); u.targetId = target } }
    }

    public func commandStop(_ ids: [Int]) {
        for id in ids { if let u = unitById[id], u.alive {
            u.order = .idle; u.targetId = -1; u.goal = u.pos; u.guardPoint = u.pos; u.waypoints = []
        } }
    }

    public func commandHold(_ ids: [Int]) {
        for id in ids { if let u = unitById[id], u.alive { u.order = .hold; u.goal = u.pos; u.guardPoint = u.pos; u.waypoints = [] } }
    }

    public func commandHarvest(_ ids: [Int]) {
        for id in ids { if let u = unitById[id], u.alive, u.def.role == .harvester { u.order = .harvest; u.harvestState = .seek } }
    }

    public func commandDeploy(_ ids: [Int], deploy: Bool? = nil) {
        for id in ids { if let u = unitById[id], u.alive, u.def.deployable {
            u.deployed = deploy ?? !u.deployed
            u.order = u.deployed ? .hold : .idle
            u.goal = u.pos; u.guardPoint = u.pos; u.vel = .zero
        } }
    }

    @discardableResult
    public func queueBuilding(_ p: Int, _ k: BuildingKind) -> Bool {
        let pl = players[p]
        guard pl.buildJob == nil, canBuild(p, k) else { return false }
        let d = GameData.building(pl.faction, k)
        guard pl.money >= Double(d.cost) else { return false }
        pl.money -= Double(d.cost); pl.spent += Double(d.cost)
        pl.buildJob = BuildJob(kind: k, progress: 0, ready: false)
        return true
    }

    public func cancelBuilding(_ p: Int) {
        let pl = players[p]
        guard let j = pl.buildJob else { return }
        pl.money += Double(GameData.building(pl.faction, j.kind).cost)
        pl.spent -= Double(GameData.building(pl.faction, j.kind).cost)
        pl.buildJob = nil
    }

    @discardableResult
    public func placeBuilding(_ p: Int, at origin: Cell) -> Bool {
        let pl = players[p]
        guard let j = pl.buildJob, j.ready, validPlacement(p, j.kind, origin) else { return false }
        pl.buildJob = nil
        placeBuildingUnchecked(player: p, kind: j.kind, origin: origin)
        return true
    }

    @discardableResult
    public func queueUnit(_ p: Int, _ def: UnitDef) -> Bool {
        let pl = players[p]
        guard canTrain(p, def), pl.money >= Double(def.cost), population(p) < GameData.unitCap else { return false }
        let k = def.producedAt
        guard (pl.unitQueues[k]?.count ?? 0) < 8 else { return false }
        pl.money -= Double(def.cost); pl.spent += Double(def.cost)
        pl.unitQueues[k, default: []].append(UnitJob(defId: def.id, progress: 0))
        return true
    }

    public func cancelUnit(_ p: Int, defId: Int) {
        let pl = players[p]
        let k = GameData.units[defId].producedAt
        guard var q = pl.unitQueues[k], let i = q.lastIndex(where: { $0.defId == defId }) else { return }
        q.remove(at: i)
        pl.unitQueues[k] = q
        pl.money += Double(GameData.units[defId].cost); pl.spent -= Double(GameData.units[defId].cost)
    }

    public func skillReady(_ p: Int) -> Bool { commander(of: p) != nil && time >= players[p].skillReadyAt }
    public func ultReady(_ p: Int) -> Bool { commander(of: p) != nil && players[p].heat >= players[p].commanderDef.ultHeat }

    @discardableResult
    public func useSkill(_ p: Int, ult: Bool) -> Bool {
        guard let c = commander(of: p), time >= c.stunUntil else { return false }
        let pl = players[p]
        let cd = pl.commanderDef
        if ult {
            guard pl.heat >= cd.ultHeat else { return false }
            pl.heat -= cd.ultHeat
            apply(cd.ult, owner: p, at: c.pos)
            emit(.skill(player: p, pos: c.pos, radius: radiusOf(cd.ult), name: cd.ultZh, ult: true))
        } else {
            guard time >= pl.skillReadyAt else { return false }
            pl.skillReadyAt = time + cd.skillCooldown
            apply(cd.skill, owner: p, at: c.pos)
            emit(.skill(player: p, pos: c.pos, radius: radiusOf(cd.skill), name: cd.skillZh, ult: false))
        }
        return true
    }

    func radiusOf(_ e: SkillEffect) -> Double {
        switch e {
        case .strike(let r, _, _), .rally(let r, _, _, _), .heal(let r, _, _), .distract(let r, _, _), .restore(let r, _, _): return r
        default: return 0
        }
    }

    private func apply(_ e: SkillEffect, owner p: Int, at pos: Vec2) {
        let pl = players[p]
        switch e {
        case let .strike(r, dmg, stun):
            for u in nearbyUnits(pos, r) where enemies(of: u.owner, p) && u.alive && u.pos.dist(pos) <= r {
                damage(unit: u, amount: dmg, attackerOwner: p, attacker: nil)
                u.stunUntil = max(u.stunUntil, time + stun)
            }
            for b in buildings where b.alive && enemies(of: b.owner, p) && b.center.dist(pos) <= r + b.radius {
                damage(building: b, amount: dmg * 0.5, attackerOwner: p, attacker: nil)
            }
        case let .rally(r, aspd, hm, dur):
            for u in nearbyUnits(pos, r) where u.owner == p && u.pos.dist(pos) <= r {
                u.attackSpeedMult = aspd; u.attackSpeedUntil = time + dur
            }
            pl.heatMult = hm; pl.heatUntil = time + dur
        case let .heal(r, per, dur):
            for u in nearbyUnits(pos, r) where u.owner == p && u.pos.dist(pos) <= r {
                u.healPerSec = per; u.healUntil = time + dur
            }
        case let .distract(r, mult, dur):
            for u in nearbyUnits(pos, r) where enemies(of: u.owner, p) && u.pos.dist(pos) <= r {
                u.damageMult = mult; u.damageMultUntil = time + dur
            }
        case let .reveal(dur):
            pl.revealUntil = time + dur
        case let .globalRally(aspd, hm, dur):
            for u in units where u.owner == p && u.alive { u.attackSpeedMult = aspd; u.attackSpeedUntil = time + dur }
            pl.heatMult = hm; pl.heatUntil = time + dur
        case let .construction(mult, heal, dur):
            pl.productionMult = mult; pl.productionUntil = time + dur
            for b in buildings where b.owner == p && b.alive { b.hp = min(b.maxHp, b.hp + b.maxHp * heal) }
        case let .restore(r, uf, bf):
            for u in nearbyUnits(pos, r) where u.owner == p && u.pos.dist(pos) <= r { u.hp = min(u.maxHp, u.hp + u.maxHp * uf) }
            for b in buildings where b.owner == p && b.alive && b.center.dist(pos) <= r + b.radius { b.hp = min(b.maxHp, b.hp + b.maxHp * bf) }
        }
    }

    // MARK: 生成

    @discardableResult
    func placeBuildingUnchecked(player p: Int, kind: BuildingKind, origin: Cell) -> Building {
        let d = GameData.building(players[p].faction, kind)
        let b = Building(id: nextId, def: d, owner: p, origin: origin, time: time)
        nextId += 1
        buildings.append(b)
        buildingById[b.id] = b
        bcount[p][kind.rawValue] += 1
        for dx in 0..<d.size { for dy in 0..<d.size {
            if map.inBounds(origin.x + dx, origin.y + dy) { map.occupant[map.idx(origin.x + dx, origin.y + dy)] = b.id }
        } }
        map.version += 1
        updatePower()
        if kind == .refinery {
            let h = spawnUnit(GameData.unit(players[p].faction, .harvester), owner: p, near: b)
            h.order = .harvest
            h.refineryId = b.id
        }
        emit(.buildingDone(player: p, kind: kind))
        return b
    }

    @discardableResult
    func spawnUnit(_ def: UnitDef, owner p: Int, near b: Building) -> Unit {
        let pos = exitPoint(of: b, mc: def.moveClass)
        return spawnUnit(def, owner: p, at: pos)
    }

    @discardableResult
    func spawnUnit(_ def: UnitDef, owner p: Int, at pos: Vec2) -> Unit {
        let u = Unit(id: nextId, def: def, owner: p, pos: pos)
        nextId += 1
        units.append(u)
        unitById[u.id] = u
        return u
    }

    private func spawnCommander(player p: Int, near b: Building) {
        let c = spawnUnit(GameData.unit(players[p].faction, .commander), owner: p, near: b)
        players[p].commanderId = c.id
        players[p].commanderRespawnAt = -1
    }

    func exitPoint(of b: Building, mc: MoveClass) -> Vec2 {
        let s = b.def.size
        // 绕建筑一圈找可走的格子，优先下方（朝地图中心）
        let toCenter = (map.center - b.center).normalized
        var best: Cell? = nil
        var bestScore = Double.infinity
        for r in 0..<4 {
            for dx in (-1 - r)...(s + r) { for dy in (-1 - r)...(s + r) {
                let onRing = dx == -1 - r || dy == -1 - r || dx == s + r || dy == s + r
                guard onRing else { continue }
                let x = b.origin.x + dx, y = b.origin.y + dy
                guard map.passable(x, y, mc) else { continue }
                let c = Cell(x, y)
                let score = -((c.center - b.center).normalized.x * toCenter.x + (c.center - b.center).normalized.y * toCenter.y) + rng.unit() * 0.3
                if score < bestScore { bestScore = score; best = c }
            } }
            if best != nil { break }
        }
        return (best ?? Cell(b.origin.x, b.origin.y - 1)).center
    }

    // MARK: 主循环

    public func step() {
        if over { return }
        if !keepEvents { events.removeAll(keepingCapacity: true) }
        tick += 1
        time += World.dt
        pathing.tick()
        if map.infinite && tick % 15 == 1 { ensureExtent() }
        rebuildBuckets()
        updateStealthDetection()
        updatePlayers()
        for u in units where u.alive { updateUnit(u) }
        moveUnits()
        for b in buildings where b.alive { updateBuilding(b) }
        cleanup()
        if tick % 3 == 0 { updateVisibility() }
        if tick % 15 == 0 { regrowOre() }
        checkVictory()
    }

    private func emit(_ k: SimEventKind) { events.append(SimEvent(time: time, kind: k)) }

    private func updatePower() {
        for p in players { p.powerSupply = 0; p.powerDrain = 0 }
        for b in buildings where b.alive {
            if b.def.power > 0 { players[b.owner].powerSupply += b.def.power } else { players[b.owner].powerDrain -= b.def.power }
        }
    }

    private func updatePlayers() {
        let dt = World.dt
        for p in players where !p.defeated {
            let powerF = p.lowPower ? 0.5 : 1.0
            let buff = time < p.productionUntil ? p.productionMult : 1.0
            if var j = p.buildJob, !j.ready {
                let hqs = Double(count(p.id, .hq))
                if hqs > 0 {
                    j.progress += dt * powerF * buff
                    if j.progress >= GameData.building(p.faction, j.kind).buildTime { j.ready = true }
                    p.buildJob = j
                }
            }
            for k in [BuildingKind.barracks, .factory] {
                guard var q = p.unitQueues[k], !q.isEmpty else { continue }
                let n = count(p.id, k)
                guard n > 0 else { continue }
                let mult = min(2.5, 1 + 0.5 * Double(n - 1)) * powerF * buff
                q[0].progress += dt * mult
                let def = GameData.units[q[0].defId]
                if q[0].progress >= def.buildTime {
                    let producers = buildings.filter { $0.owner == p.id && $0.def.kind == k && $0.alive }
                    let b = producers[(p.unitsBuilt) % producers.count]
                    let u = spawnUnit(def, owner: p.id, near: b)
                    p.unitsBuilt += 1
                    if def.role == .harvester { u.order = .harvest }
                    else if let r = p.rally { commandMove([u.id], to: r, attackMove: true) }
                    emit(.unitDone(player: p.id, defId: def.id))
                    q.removeFirst()
                }
                p.unitQueues[k] = q
            }
            // 指挥官复活
            if p.commanderRespawnAt >= 0 && time >= p.commanderRespawnAt {
                if let hq = buildings.first(where: { $0.owner == p.id && $0.def.kind == .hq && $0.alive }) {
                    spawnCommander(player: p.id, near: hq)
                    emit(.commanderBack(player: p.id))
                }
            }
            // 被动热度：直播间总有人看
            if tick % Int(World.tickRate * 10) == 0 { addHeat(p.id, 1) }
        }
    }

    func addHeat(_ p: Int, _ amount: Double) {
        let pl = players[p]
        var a = amount
        if pl.faction == .neon { a *= 1.5 }
        if time < pl.heatUntil { a *= pl.heatMult }
        pl.heat = min(GameData.heatMax, pl.heat + a)
    }

    // MARK: 单位

    private func updateUnit(_ u: Unit) {
        let dt = World.dt
        u.prevPos = u.pos
        if u.expiresAt < time { u.hp = 0; return }
        // 回血
        if u.def.regen > 0 && time - u.lastDamageTime > 5 && u.hp < u.maxHp { u.hp = min(u.maxHp, u.hp + u.def.regen * dt) }
        if time < u.healUntil { u.hp = min(u.maxHp, u.hp + u.healPerSec * dt) }
        u.cooldown = max(0, u.cooldown - dt)
        if time < u.stunUntil { u.vel = .zero; return }

        if u.def.role == .harvester { updateHarvester(u); return }
        if u.def.role == .decoy { steer(u, to: u.goal, mc: u.def.moveClass); return }

        guard let w = weapon(of: u) else { u.vel = .zero; return }

        // 指定目标
        if case .attack(let tid) = u.order {
            if let t = targetPos(tid, for: u.owner) {
                engage(u, w, targetId: tid, targetPos: t.0, targetRadius: t.1, chase: true)
                return
            } else {
                u.order = .idle; u.targetId = -1; u.guardPoint = u.pos; u.goal = u.pos
            }
        }

        let isMove = u.order == .move
        let isHold = u.order == .hold
        // 自动索敌
        if !isMove && time >= u.retargetAt {
            u.retargetAt = time + 0.4 + Double(u.id % 5) * 0.03
            let r = isHold ? w.range : max(w.range + 1, u.def.sight)
            u.targetId = acquire(u, radius: r, w: w)
        }
        if !isMove, u.targetId >= 0, let t = targetPos(u.targetId, for: u.owner) {
            let leash = u.order == .attackMove ? 8.0 : 6.0
            if isHold || u.deployed {
                let d = u.pos.dist(t.0) - t.1
                if d <= w.range && d >= w.minRange { fire(u, w, targetId: u.targetId, at: t.0) } else { u.targetId = -1 }
                u.vel = .zero
                return
            }
            if u.pos.dist(u.guardPoint) < leash || u.order == .attackMove {
                engage(u, w, targetId: u.targetId, targetPos: t.0, targetRadius: t.1, chase: true)
                return
            }
            u.targetId = -1
        } else if !isMove {
            u.targetId = -1
        }

        // 移动
        switch u.order {
        case .move, .attackMove:
            if u.pos.dist(u.goal) <= u.arriveRadius {
                if !u.waypoints.isEmpty { u.goal = u.waypoints.removeFirst() }
                else { u.order = .idle; u.guardPoint = u.pos; u.vel = .zero }
            } else {
                steer(u, to: u.goal, mc: u.def.moveClass)
            }
        case .idle:
            if u.pos.dist(u.guardPoint) > 1.0 { steer(u, to: u.guardPoint, mc: u.def.moveClass) } else { u.vel = .zero }
        default:
            u.vel = .zero
        }
    }

    func weapon(of u: Unit) -> Weapon? {
        guard var w = u.def.weapon else { return nil }
        if u.deployed { w.range += 2; w.damage *= 1.6 }
        if u.veterancy > 0 { w.damage *= 1 + 0.1 * Double(u.veterancy) }
        return w
    }

    /// 目标位置和半径（建筑有体积）
    func targetPos(_ id: Int, for p: Int) -> (Vec2, Double)? {
        if let t = unitById[id] {
            return targetable(t, by: p) && enemies(of: t.owner, p) ? (t.pos, t.def.radius) : nil
        }
        if let b = buildingById[id], b.alive { return (b.center, b.radius) }
        return nil
    }

    private func engage(_ u: Unit, _ w: Weapon, targetId: Int, targetPos: Vec2, targetRadius: Double, chase: Bool) {
        let d = u.pos.dist(targetPos) - targetRadius
        if d <= w.range && d >= w.minRange {
            u.vel = .zero
            u.facing = (targetPos - u.pos).angle
            fire(u, w, targetId: targetId, at: targetPos)
        } else if d < w.minRange {
            // 火炮后撤
            let away = (u.pos - targetPos).normalized
            steer(u, to: u.pos + away * 2, mc: u.def.moveClass)
        } else if chase && u.canMove {
            steer(u, to: targetPos, mc: u.def.moveClass)
        } else {
            u.vel = .zero
        }
    }

    private func fire(_ u: Unit, _ w: Weapon, targetId: Int, at pos: Vec2) {
        guard u.cooldown <= 0 else { return }
        let aspd = time < u.attackSpeedUntil ? u.attackSpeedMult : 1.0
        u.cooldown = w.cooldown / aspd
        u.lastFireTime = time
        var mult = time < u.damageMultUntil ? u.damageMult : 1.0
        mult *= auraBonus(for: u)
        emit(.shot(from: u.pos, to: pos, faction: u.def.faction, splash: w.splash, role: u.def.role))
        hit(w, mult: mult, attacker: u, attackerOwner: u.owner, targetId: targetId, at: pos)
        // 镜像兵：开火时生成全息分身
        if u.def.decoys && u.decoyCount < 2 && rng.chance(0.2) {
            let off = Vec2(rng.range(-0.8, 0.8), rng.range(-0.8, 0.8))
            let dDef = GameData.unit(u.def.faction, .decoy)
            let p = u.pos + off
            let c = map.cellOf(p)
            if map.passable(c.x, c.y, .land) {
                let d = spawnUnit(dDef, owner: u.owner, at: p)
                d.expiresAt = time + 6
                d.goal = pos
                d.parentId = u.id
                u.decoyCount += 1
            }
        }
    }

    private func auraBonus(for u: Unit) -> Double {
        guard auraCount[u.owner] > 0 else { return 1 }
        var best = 0.0
        forNearby(u.pos, 4) { o in
            if o.owner == u.owner && o.def.aura > 0 && o.alive && o.id != u.id && o.pos.dist(u.pos) <= 4 { best = max(best, o.def.aura) }
        }
        return 1 + best
    }
    private var auraCount: [Int] = [0, 0, 0, 0, 0, 0, 0, 0]

    private func hit(_ w: Weapon, mult: Double, attacker: Unit?, attackerOwner p: Int, targetId: Int, at pos: Vec2) {
        if w.splash > 0 {
            for t in nearbyUnits(pos, w.splash + 0.5) where t.alive && enemies(of: t.owner, p) {
                let d = t.pos.dist(pos)
                guard d <= w.splash + t.def.radius else { continue }
                if t.def.burrows && burrowed(t) { continue }
                let fall = 1 - 0.5 * min(1, d / max(0.01, w.splash))
                damage(unit: t, amount: w.damage * w.vs[t.def.armor.rawValue] * mult * fall, attackerOwner: p, attacker: attacker)
            }
            if let b = buildingById[targetId], b.alive {
                damage(building: b, amount: w.damage * w.vs[Armor.building.rawValue] * mult, attackerOwner: p, attacker: attacker)
            }
        } else if let t = unitById[targetId], t.alive {
            damage(unit: t, amount: w.damage * w.vs[t.def.armor.rawValue] * mult, attackerOwner: p, attacker: attacker)
        } else if let b = buildingById[targetId], b.alive {
            damage(building: b, amount: w.damage * w.vs[Armor.building.rawValue] * mult, attackerOwner: p, attacker: attacker)
        }
    }

    func damage(unit t: Unit, amount: Double, attackerOwner p: Int, attacker: Unit?) {
        guard t.alive else { return }
        var a = amount
        if t.deployed { a *= 0.6 }
        t.hp -= a
        if t.lastDamageTime < time - 8 { emit(.underAttack(player: t.owner, pos: t.pos)) }
        t.lastDamageTime = time
        if t.hp <= 0 {
            t.hp = 0
            if t.def.role == .decoy { return }
            let killer = players[p]
            killer.kills += 1
            players[t.owner].losses += 1
            if let a = attacker { a.kills += 1; a.veterancy = min(3, a.kills / 3) }
            var heat = 2 + Double(t.value) / 300
            if !firstBlood { firstBlood = true; heat += 5; emit(.highlight(player: p, kind: .firstBlood, pos: t.pos)) }
            if t.def.role == .commander {
                heat += 12
                emit(.highlight(player: p, kind: .commanderKill, pos: t.pos))
                players[t.owner].commanderRespawnAt = time + GameData.commanderRespawn
                emit(.commanderDown(player: t.owner))
            }
            if t.def.role == .harvester { heat += 3; emit(.highlight(player: p, kind: .harvesterKill, pos: t.pos)) }
            // 以少胜多：附近己方战力明显少于对方
            if let a = attacker {
                let mine = nearbyUnits(a.pos, 6).filter { $0.owner == p && $0.isCombat }.reduce(0) { $0 + $1.value }
                let theirs = nearbyUnits(a.pos, 6).filter { $0.owner == t.owner && $0.isCombat && $0.alive }.reduce(0) { $0 + $1.value } + t.value
                if theirs > mine * 2 && theirs > 1500 { heat += 4; emit(.highlight(player: p, kind: .outnumberedWin, pos: a.pos)) }
            }
            addHeat(p, heat)
            emit(.death(pos: t.pos, building: false, size: t.def.radius, faction: t.def.faction))
        }
    }

    func damage(building b: Building, amount: Double, attackerOwner p: Int, attacker: Unit?) {
        guard b.alive else { return }
        b.hp -= amount
        if b.lastDamageTime < time - 8 { emit(.underAttack(player: b.owner, pos: b.center)) }
        b.lastDamageTime = time
        if b.hp <= 0 {
            b.hp = 0
            players[p].kills += 1
            addHeat(p, b.def.kind == .refinery || b.def.kind == .hq ? 10 : 6)
            emit(.highlight(player: p, kind: .buildingKill, pos: b.center))
            emit(.death(pos: b.center, building: true, size: Double(b.def.size), faction: b.def.faction))
        }
    }

    private func acquire(_ u: Unit, radius: Double, w: Weapon) -> Int {
        var best = -1
        var bestScore = Double.infinity
        forNearby(u.pos, radius) { t in
            guard t.alive && enemies(of: t.owner, u.owner) else { return }
            let d = t.pos.dist(u.pos)
            guard d <= radius, targetable(t, by: u.owner) else { return }
            // 够不着又打不到的（比如待在水里的两栖单位）不追
            if d > w.range + t.def.radius {
                let c = map.cellOf(t.pos)
                if !map.passable(c.x, c.y, u.def.moveClass) && map.terrain[map.idx(c.x, c.y)] != .sand { return }
            }
            // 克制目标优先，残血优先
            let eff = w.vs[t.def.armor.rawValue]
            // 最强档 AI 看得出全息分身（分身走路时不开火），优先打真身
            let score = d - eff * 2 + (t.hp / t.maxHp) * 1.0 + (t.def.role == .decoy && players[u.owner].readsDecoys ? 4 : 0)
            if score < bestScore { bestScore = score; best = t.id }
        }
        if best >= 0 { return best }
        if w.vs[Armor.building.rawValue] > 0 {
            for b in buildings where b.alive && enemies(of: b.owner, u.owner) {
                let d = b.center.dist(u.pos) - b.radius
                guard d <= radius, buildingVisible(b, to: u.owner) else { continue }
                let score = d + (b.def.weapon != nil ? -3 : 0)
                if score < bestScore { bestScore = score; best = b.id }
            }
        }
        return best
    }

    private func steer(_ u: Unit, to target: Vec2, mc mcIn: MoveClass) {
        guard u.canMove else { u.vel = .zero; return }
        var mc = mcIn
        if u.groupLand && mc == .amphibious {
            let here = map.cellOf(u.pos)
            if map.passable(here.x, here.y, .land) { mc = .land }
        }
        let d = u.pos.dist(target)
        var dir: Vec2
        if d < 1.6 {
            dir = (target - u.pos).normalized
        } else if let f = pathing.field(to: map.cellOf(target), mc) ?? pathing.cached(to: map.cellOf(u.goal), mc), let fd = f.direction(at: u.pos, map: map) {
            dir = fd
            // 进入目标格附近后直接朝目标
            if f.costAt(map.cellOf(u.pos).x, map.cellOf(u.pos).y) < 1.5 { dir = (target - u.pos).normalized }
        } else {
            dir = (target - u.pos).normalized
        }
        let speed = min(u.def.speed, u.speedCap) * (map.terrain[map.idx(map.cellOf(u.pos).x, map.cellOf(u.pos).y)] == .shallow && mc == .land ? 0.7 : 1.0)
        u.vel = dir * speed
        if u.vel.lengthSq > 0.0001 { u.facing = u.vel.angle }
    }

    private func moveUnits() {
        let dt = World.dt
        for u in units where u.alive && u.canMove {
            var v = u.vel
            // 分离：避免挤成一团
            var push = Vec2.zero
            forNearby(u.pos, 1.2) { o in
                guard o.id != u.id && o.alive else { return }
                let minD = u.def.radius + o.def.radius
                let diff = u.pos - o.pos
                let dsq = diff.lengthSq
                if dsq < minD * minD {
                    let dd = max(0.05, dsq.squareRoot())
                    let n = dsq > 1e-6 ? diff * (1 / dd) : Vec2(Double(u.id % 3) - 1, Double(u.id % 2) * 2 - 1).normalized
                    let strength = (minD - dd) / minD
                    push += n * (strength * (o.vel.lengthSq < 0.01 && u.vel.lengthSq > 0.01 ? 2.5 : 1.5))
                }
            }
            v += push
            if v.lengthSq < 1e-6 { continue }
            let maxSpeed = max(u.def.speed, 0.8) * 1.3
            if v.length > maxSpeed { v = v.normalized * maxSpeed }
            let before = u.pos
            defer {
                if u.vel.lengthSq > 0.01 && u.pos.distSq(before) < 1e-6 {
                    u.stuckTicks += 1
                    // 卡住 2 秒：放弃当前目标，往旁边挪一下
                    if u.stuckTicks > 30 {
                        u.stuckTicks = 0
                        u.targetId = -1
                        u.retargetAt = time + 2
                        let here = map.cellOf(u.pos)
                        let side = nearestPassable(Cell(here.x + (u.id % 3) - 1, here.y + (u.id / 3 % 3) - 1), u.def.moveClass)
                        if map.passable(side.x, side.y, u.def.moveClass) && side.center.dist(u.pos) < 2.5 { u.pos = u.pos + (side.center - u.pos) * 0.3 }
                    }
                } else { u.stuckTicks = 0 }
            }
            let np = u.pos + v * dt
            let mc = u.def.moveClass
            let c = map.cellOf(np)
            if map.passable(c.x, c.y, mc) && map.inBounds(Int(np.x), Int(np.y)) && np.x > map.minX && np.y > map.minY {
                u.pos = np
            } else {
                let px = Vec2(np.x, u.pos.y), py = Vec2(u.pos.x, np.y)
                let cx = map.cellOf(px), cy = map.cellOf(py)
                if map.passable(cx.x, cx.y, mc) && px.x > map.minX && px.x < map.maxX { u.pos = px }
                else if map.passable(cy.x, cy.y, mc) && py.y > map.minY && py.y < map.maxY { u.pos = py }
                else {
                    // 被推进了不可走的格子：拉回最近的可走格
                    let here = map.cellOf(u.pos)
                    if !map.passable(here.x, here.y, mc) { u.pos = nearestPassable(here, mc).center }
                }
            }
        }
    }

    func nearestPassable(_ c: Cell, _ mc: MoveClass) -> Cell {
        for r in 1..<10 {
            for dx in -r...r { for dy in -r...r where abs(dx) == r || abs(dy) == r {
                if map.passable(c.x + dx, c.y + dy, mc) { return Cell(c.x + dx, c.y + dy) }
            } }
        }
        return c
    }

    // MARK: 采砂

    private func updateHarvester(_ u: Unit) {
        let dt = World.dt
        let cap = 500.0
        if u.order != .harvest {
            // 玩家手动移动时听话；到了以后继续采
            if u.pos.dist(u.goal) <= u.arriveRadius { u.order = .harvest; u.harvestState = .seek } else { steer(u, to: u.goal, mc: u.def.moveClass) }
            return
        }
        switch u.harvestState {
        case .seek:
            if u.cargo >= cap { u.harvestState = .toRefinery; return }
            if let c = findOre(u) { u.oreCell = c; u.harvestState = .toOre }
            else if u.cargo > 0 { u.harvestState = .toRefinery }
            else { u.vel = .zero }
        case .toOre:
            guard u.oreCell >= 0, map.ore[u.oreCell] > 1 else { u.harvestState = .seek; return }
            let target = map.cellAt(u.oreCell).center
            if u.pos.dist(target) < 0.6 { u.harvestState = .mining; u.vel = .zero } else { steer(u, to: target, mc: u.def.moveClass) }
        case .mining:
            u.vel = .zero
            let take = min(60 * dt, map.ore[u.oreCell], cap - u.cargo)
            map.ore[u.oreCell] -= take
            u.cargo += take
            if u.cargo >= cap - 0.01 { u.harvestState = .toRefinery }
            else if map.ore[u.oreCell] <= 1 { u.harvestState = .seek }
        case .toRefinery:
            guard let r = refinery(for: u) else { u.vel = .zero; return }
            if u.pos.dist(r.center) <= r.radius + 0.9 { u.harvestState = .unloading; u.vel = .zero }
            else { steer(u, to: r.center, mc: u.def.moveClass) }
        case .unloading:
            u.vel = .zero
            let give = min(200 * dt, u.cargo)
            u.cargo -= give
            players[u.owner].money += give
            players[u.owner].earned += give
            if u.cargo <= 0.01 { u.cargo = 0; u.harvestState = .seek }
        }
    }

    private func refinery(for u: Unit) -> Building? {
        if let r = buildingById[u.refineryId], r.alive { return r }
        let r = buildings.filter { $0.owner == u.owner && $0.def.kind == .refinery && $0.alive }.min { $0.center.distSq(u.pos) < $1.center.distSq(u.pos) }
        u.refineryId = r?.id ?? -1
        return r
    }

    private func findOre(_ u: Unit) -> Int? {
        let home = refinery(for: u)?.center ?? u.pos
        var taken: [Int: Int] = [:]
        for o in units where o.alive && o.owner == u.owner && o.def.role == .harvester && o.id != u.id && o.oreCell >= 0 { taken[o.oreCell, default: 0] += 1 }
        var best: Int? = nil
        var bestScore = Double.infinity
        for i in oreCells where map.ore[i] > 40 {
            let c = map.cellAt(i).center
            var s = c.dist(u.pos) * 0.5 + c.dist(home) + Double(taken[i] ?? 0) * 6
            if map.ore[i] < 150 { s += 3 }
            // 别去敌人眼皮底下（看到敌方建筑附近的矿就绕开）
            if s < bestScore { bestScore = s; best = i }
        }
        return best
    }

    private func regrowOre() {
        for i in oreCells where map.ore[i] < map.oreMax[i] { map.ore[i] = min(map.oreMax[i], map.ore[i] + 0.8) }
    }

    // MARK: 建筑

    private func updateBuilding(_ b: Building) {
        let dt = World.dt
        let p = players[b.owner]
        if p.faction == .canopy && time - b.lastDamageTime > 5 && b.hp < b.maxHp { b.hp = min(b.maxHp, b.hp + b.maxHp * 0.006 * dt) }
        guard let w = b.def.weapon, !p.lowPower else { return }
        b.cooldown = max(0, b.cooldown - dt)
        if time >= b.retargetAt || unitById[b.targetId].map({ !$0.alive }) ?? true {
            b.retargetAt = time + 0.5
            var best = -1, bestD = Double.infinity
            for t in nearbyUnits(b.center, w.range + 1) where t.alive && enemies(of: t.owner, b.owner) && targetable(t, by: b.owner) {
                let d = t.pos.dist(b.center)
                if d <= w.range + 0.5 && d < bestD { bestD = d; best = t.id }
            }
            b.targetId = best
        }
        guard b.cooldown <= 0, let t = unitById[b.targetId], t.alive, t.pos.dist(b.center) <= w.range + 0.5 else { return }
        b.cooldown = w.cooldown
        emit(.shot(from: b.center, to: t.pos, faction: b.def.faction, splash: 0, role: .infantry))
        damage(unit: t, amount: w.damage * w.vs[t.def.armor.rawValue], attackerOwner: b.owner, attacker: nil)
        if p.faction == .neon { t.damageMult = 0.7; t.damageMultUntil = time + 3 }
    }

    // MARK: 清理、视野、胜负

    private func cleanup() {
        var changed = false
        if units.contains(where: { !$0.alive }) {
            for u in units where !u.alive {
                unitById.removeValue(forKey: u.id)
                if u.def.role == .decoy, let parent = unitById[u.parentId] { parent.decoyCount = max(0, parent.decoyCount - 1) }
            }
            units.removeAll { !$0.alive }
        }
        if buildings.contains(where: { !$0.alive }) {
            for b in buildings where !b.alive {
                buildingById.removeValue(forKey: b.id)
                bcount[b.owner][b.def.kind.rawValue] -= 1
                for dx in 0..<b.def.size { for dy in 0..<b.def.size {
                    let x = b.origin.x + dx, y = b.origin.y + dy
                    if map.inBounds(x, y) && map.occupant[map.idx(x, y)] == b.id { map.occupant[map.idx(x, y)] = -1 }
                } }
                changed = true
            }
            buildings.removeAll { !$0.alive }
        }
        if changed { map.version += 1; updatePower() }
    }

    private func circle(_ r: Int) -> [(Int, Int)] {
        if let c = visCircles[r] { return c }
        var out: [(Int, Int)] = []
        for dx in -r...r { for dy in -r...r where dx * dx + dy * dy <= r * r + r { out.append((dx, dy)) } }
        visCircles[r] = out
        return out
    }

    public func updateVisibility() {
        // 只把上一轮看见的格子降回"探索过"，不扫整张图（无尽地图可以很大）
        for p in players {
            for i in visLists[p.id] { p.visibility[i] = 1 }
            visLists[p.id].removeAll(keepingCapacity: true)
        }
        func mark(_ p: Player, _ pos: Vec2, _ sight: Double) {
            let c = map.cellOf(pos)
            for (dx, dy) in circle(Int(sight.rounded())) {
                let x = c.x + dx, y = c.y + dy
                if map.inBounds(x, y) {
                    let i = map.idx(x, y)
                    if p.visibility[i] != 2 { p.visibility[i] = 2; visLists[p.id].append(i) }
                }
            }
        }
        for u in units where u.alive { mark(players[u.owner], u.pos, u.def.sight) }
        for b in buildings where b.alive { mark(players[b.owner], b.center, b.def.sight + Double(b.def.size) / 2) }
        // 记住看到的敌方建筑
        for p in players {
            for b in buildings where b.alive && enemies(of: b.owner, p.id) && buildingVisible(b, to: p.id) {
                p.knownBuildings[b.id] = (b.def.kind, b.center, b.owner)
            }
            for (id, info) in p.knownBuildings where buildingById[id] == nil {
                let c = map.cellOf(info.1)
                if p.visibility[map.idx(c.x, c.y)] == 2 { p.knownBuildings.removeValue(forKey: id) }
            }
        }
    }

    private func updateStealthDetection() {
        for u in units where u.alive && u.def.stealth {
            for o in nearbyUnits(u.pos, 2.5) where o.alive && enemies(of: o.owner, u.owner) && o.pos.dist(u.pos) <= 2.5 {
                u.revealedUntil = time + 0.5; break
            }
            if time > u.revealedUntil {
                for b in buildings where b.alive && enemies(of: b.owner, u.owner) {
                    // 防御塔在射程内、雷达在 10 格内能看穿隐形
                    let r: Double = b.def.kind == .turret ? (b.def.weapon?.range ?? 5) : (b.def.kind == .radar ? 10 : 2.5 + b.radius)
                    if b.center.dist(u.pos) <= r { u.revealedUntil = time + 0.5; break }
                }
            }
        }
    }

    public func score(_ p: Int) -> Double {
        let u = units.filter { $0.owner == p && $0.alive }.reduce(0.0) { $0 + Double($1.value) }
        let b = buildings.filter { $0.owner == p && $0.alive }.reduce(0.0) { $0 + Double($1.value) }
        return u + b + players[p].money * 0.3 + players[p].earned * 0.2
    }

    private func checkVictory() {
        guard tick % 15 == 0 else { return }
        for p in players where !p.defeated {
            // 失去所有能生产的建筑（建造厂、精炼厂、兵营、车厂）就算输，剩下的电厂和炮塔一起瓦解
            let canProduce = buildings.contains { $0.owner == p.id && $0.alive && [.hq, .refinery, .barracks, .factory].contains($0.def.kind) }
            if !canProduce {
                p.defeated = true
                for u in units where u.owner == p.id { u.hp = 0 }
                for b in buildings where b.owner == p.id { b.hp = 0 }
                emit(.defeated(player: p.id))
            }
        }
        let teams = Set(players.filter { !$0.defeated }.map { $0.team })
        if teams.count <= 1 {
            winnerTeam = teams.first
            over = true
        } else if time >= setup.maxTime {
            let best = players.filter { !$0.defeated }.max { score($0.id) < score($1.id) }
            winnerTeam = best?.team
            over = true
        }
    }

    // MARK: 空间哈希

    /// 无尽模式：有单位走到已生成区域边缘附近时，把地图往外扩。
    private func ensureExtent() {
        let margin = 28.0
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        for u in units where u.alive {
            x0 = min(x0, u.pos.x); y0 = min(y0, u.pos.y); x1 = max(x1, u.pos.x); y1 = max(y1, u.pos.y)
        }
        guard x0.isFinite else { return }
        let need = x0 - margin < map.minX || y0 - margin < map.minY || x1 + margin > map.maxX || y1 + margin > map.maxY
        guard need else { return }
        let oldCount = map.cellCount
        guard let remap = map.grow(x0: Int(x0 - margin - 8), y0: Int(y0 - margin - 8), x1: Int(x1 + margin + 8), y1: Int(y1 + margin + 8)) else { return }
        for p in players {
            var v = [UInt8](repeating: 0, count: map.cellCount)
            for i in 0..<oldCount where p.visibility[i] != 0 { v[remap(i)] = p.visibility[i] }
            p.visibility = v
            visLists[p.id] = visLists[p.id].map(remap)
        }
        for u in units where u.oreCell >= 0 { u.oreCell = remap(u.oreCell) }
        oreCells = oreCells.map(remap) + map.lastNewOre
        resizeBuckets()
        emit(.mapGrew)
    }

    private func rebuildBuckets() {
        for i in usedBuckets { buckets[i].removeAll(keepingCapacity: true) }
        usedBuckets.removeAll(keepingCapacity: true)
        for i in 0..<auraCount.count { auraCount[i] = 0 }
        for u in units where u.alive {
            if u.def.aura > 0 && u.owner < auraCount.count { auraCount[u.owner] += 1 }
            let bi = by(u.pos.y) * bucketsW + bx(u.pos.x)
            if buckets[bi].isEmpty { usedBuckets.append(bi) }
            buckets[bi].append(u)
        }
    }

    /// 半径 r 内（粗筛）的单位，不分配数组
    @inline(__always) public func forNearby(_ p: Vec2, _ r: Double, _ body: (Unit) -> Void) {
        let x0 = bx(p.x - r), x1 = bx(p.x + r)
        let y0 = by(p.y - r), y1 = by(p.y + r)
        for by in y0...y1 { for bx in x0...x1 { for u in buckets[by * bucketsW + bx] where u.hp > 0 { body(u) } } }
    }

    /// 半径 r 内（粗筛）的单位
    public func nearbyUnits(_ p: Vec2, _ r: Double) -> [Unit] {
        let x0 = bx(p.x - r), x1 = bx(p.x + r)
        let y0 = by(p.y - r), y1 = by(p.y + r)
        var out: [Unit] = []
        // 只返回活着的：桶在每次模拟开始时重建，清理后死掉的单位不能被技能"治活"
        for by in y0...y1 { for bx in x0...x1 { for u in buckets[by * bucketsW + bx] where u.hp > 0 { out.append(u) } } }
        return out
    }
}
