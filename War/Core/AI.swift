import Foundation

/// AI 的"性格"参数。档位越高，反应越快、经济越满、微操越多。不作弊：只用自己视野里的信息。
public struct AIProfile {
    public var strategicInterval: Double
    public var tacticalInterval: Double
    public var harvestersPerRefinery: Int
    public var maxRefineries: Int
    public var attackValue: Double          // 至少攒到这么多战力才进攻
    public var attackRatio: Double          // 战力 / 已知敌方战力
    public var buildDelay: Double           // 每座建筑之后发呆几秒
    public var maxTurrets: Int
    public var skipProduction: Double       // 每次决策跳过生产的概率
    public var retreat: Bool
    public var counter: Bool                // 根据侦察到的敌方兵种调整生产
    public var expand: Bool
    public var protectCommander: Bool
    public var skillQuality: Double         // 用技能的时机好坏（0–1）
    public var focusFire: Bool
    public var extraProducers: Bool
    public var econDiscipline: Double = 0.5  // 多大概率先攒钱造建筑和采砂车，而不是一股脑出兵

    public static func of(_ d: Difficulty) -> AIProfile {
        switch d {
        case .rookie:
            return AIProfile(strategicInterval: 4, tacticalInterval: 2.5, harvestersPerRefinery: 1, maxRefineries: 1, attackValue: 2500, attackRatio: 1.6,
                             buildDelay: 8, maxTurrets: 1, skipProduction: 0.45, retreat: false, counter: false, expand: false,
                             protectCommander: false, skillQuality: 0.3, focusFire: false, extraProducers: false, econDiscipline: 0.2)
        case .normal:
            return AIProfile(strategicInterval: 3, tacticalInterval: 2, harvestersPerRefinery: 2, maxRefineries: 2, attackValue: 3500, attackRatio: 1.3,
                             buildDelay: 3, maxTurrets: 2, skipProduction: 0.2, retreat: false, counter: false, expand: false,
                             protectCommander: false, skillQuality: 0.55, focusFire: false, extraProducers: false, econDiscipline: 0.45)
        case .veteran:
            return AIProfile(strategicInterval: 2.5, tacticalInterval: 1.6, harvestersPerRefinery: 2, maxRefineries: 2, attackValue: 4500, attackRatio: 1.1,
                             buildDelay: 1.5, maxTurrets: 2, skipProduction: 0.1, retreat: true, counter: false, expand: false,
                             protectCommander: false, skillQuality: 0.75, focusFire: false, extraProducers: false, econDiscipline: 0.55)
        case .brutal:
            return .best
        }
    }

    /// 最强决策档：残酷 AI 和玩家的全托管都用它。
    public static var best = AIProfile(strategicInterval: 1, tacticalInterval: 0.6, harvestersPerRefinery: 3, maxRefineries: 3, attackValue: 4500, attackRatio: 1.15,
                                       buildDelay: 0, maxTurrets: 3, skipProduction: 0, retreat: true, counter: true, expand: true,
                                       protectCommander: true, skillQuality: 1.0, focusFire: true, extraProducers: true, econDiscipline: 1.0)
}

public final class AIController {
    public let playerId: Int
    public var profile: AIProfile
    public var doEconomy = true
    public var doDefense = true
    public var doOffense = true
    private var nextStrategic = 0.0
    private var nextTactical = 0.0
    private var busyUntil = 0.0
    private var rng: RNG
    private enum Phase { case gather, attack, regroup }
    private var phase: Phase = .gather
    private var attackTarget: Vec2? = nil
    private var enemyArmySeen = 0.0
    private var enemyMix: [UnitRole: Double] = [:]
    private var lastThreat: Vec2? = nil
    private var threatSeenAt = -100.0
    private var searchIndex = 0
    private var safe = true
    /// 调试用：一行描述当前状态
    public var debugLine: String {
        let ph: String
        switch phase { case .gather: ph = "gather"; case .attack: ph = "attack"; case .regroup: ph = "regroup" }
        let t = attackTarget.map { "(\(Int($0.x)),\(Int($0.y)))" } ?? "-"
        let th = lastThreat.map { "(\(Int($0.x)),\(Int($0.y)))@\(Int(threatSeenAt))" } ?? "-"
        return "phase=\(ph) target=\(t) threat=\(th) seen=\(Int(enemyArmySeen)) safe=\(safe)"
    }
    private var justDefended = false
    private var defendedValue = 0.0
    private var attackStartedAt = 0.0

    public init(playerId: Int, profile: AIProfile, seed: UInt64) {
        self.playerId = playerId; self.profile = profile
        rng = RNG(seed: seed &+ UInt64(playerId) &* 7919)
    }

    /// 根据玩家托管档位设置职责
    public func configure(for level: AutopilotLevel) {
        doEconomy = level != .off
        doDefense = level == .defense || level == .full
        doOffense = level == .full
    }

    public func update(_ w: World) {
        let p = w.player(playerId)
        guard !p.defeated else { return }
        if w.time >= nextStrategic {
            nextStrategic = w.time + profile.strategicInterval
            scout(w)
            if doEconomy { strategic(w) }
        }
        if w.time >= nextTactical {
            nextTactical = w.time + profile.tacticalInterval
            if doDefense || doOffense { tactical(w) }
            if doDefense || doOffense { useSkills(w) }
        }
    }

    // MARK: 侦察（只看自己视野）

    private func scout(_ w: World) {
        var value = 0.0
        var mix: [UnitRole: Double] = [:]
        for u in w.units where u.alive && w.enemies(of: u.owner, playerId) && u.isCombat && w.targetable(u, by: playerId) {
            value += Double(u.value)
            mix[u.def.role, default: 0] += Double(u.value)
        }
        // 慢慢遗忘，避免被一次看到的大军吓住太久
        enemyArmySeen = max(value, enemyArmySeen * 0.97)
        if value > 0 { enemyMix = mix }
    }

    // MARK: 经济与建造

    private var base: Vec2 = .zero

    private func strategic(_ w: World) {
        let p = w.player(playerId)
        guard let hq = w.buildings.first(where: { $0.owner == playerId && $0.def.kind == .hq && $0.alive }) ?? w.buildingsOf(playerId).first else { return }
        base = hq.center

        // 1. 放下造好的建筑
        if let j = p.buildJob, j.ready {
            if let spot = findSpot(w, j.kind) {
                w.placeBuilding(playerId, at: spot)
                busyUntil = w.time + profile.buildDelay
            } else {
                w.cancelBuilding(playerId)
            }
        }
        // 2. 选下一座建筑；钱不够时按纪律性决定要不要先攒钱
        // 兵力不够守家时不攒钱、不攀科技，先出兵
        let armyValue = w.units.reduce(0.0) { $0 + (($1.owner == playerId && $1.alive && $1.isCombat) ? Double($1.value) : 0) }
        let minDefense = min(4500, 800 + 20 * w.time)
        safe = armyValue >= max(minDefense, enemyArmySeen * 0.9)
        var reserve = 0.0
        if p.buildJob == nil && w.time >= busyUntil, let next = nextBuilding(w) {
            let cost = Double(GameData.building(p.faction, next).cost)
            if p.money >= cost { w.queueBuilding(playerId, next) }
            else if safe && (lastThreat == nil || w.time - threatSeenAt > 20), rng.chance(profile.econDiscipline) { reserve = cost }
        }
        // 3. 生产单位
        if rng.chance(profile.skipProduction) { return }
        produce(w, reserve: reserve)
    }

    private func nextBuilding(_ w: World) -> BuildingKind? {
        let p = w.player(playerId)
        let f = p.faction
        func n(_ k: BuildingKind) -> Int { w.count(playerId, k) }
        func drain(_ k: BuildingKind) -> Int { -min(0, GameData.building(f, k).power) }
        let margin = p.powerSupply - p.powerDrain
        func want(_ k: BuildingKind) -> BuildingKind? {
            guard w.canBuild(playerId, k) else { return nil }
            if margin - drain(k) < 0 && k != .power { return .power }
            return k
        }
        if margin < 0 { return .power }
        if n(.power) == 0 { return .power }
        if n(.refinery) == 0 { return want(.refinery) }
        if n(.barracks) == 0 { return want(.barracks) }
        if n(.factory) == 0 { return want(.factory) }
        if n(.refinery) < 2 && profile.maxRefineries >= 2 { return want(.refinery) }
        let threatened = enemyArmySeen > 800 || w.time > 300 || profile.counter
        if n(.turret) < min(1, profile.maxTurrets) && threatened { return want(.turret) }
        if !safe && p.money < 2500 { return n(.turret) < profile.maxTurrets && threatened ? want(.turret) : nil }
        if n(.radar) == 0 { return want(.radar) }
        if n(.tech) == 0 { return want(.tech) }
        if n(.turret) < profile.maxTurrets && threatened { return want(.turret) }
        if profile.expand && n(.refinery) < profile.maxRefineries && oreFarFromRefineries(w) { return want(.refinery) }
        if profile.extraProducers {
            if n(.factory) < 2 && p.money > 2500 { return want(.factory) }
            if n(.barracks) < 2 && p.money > 1500 { return want(.barracks) }
        }
        if margin < 60 { return want(.power) }
        return nil
    }

    private func oreFarFromRefineries(_ w: World) -> Bool {
        let refs = w.buildings.filter { $0.owner == playerId && $0.def.kind == .refinery && $0.alive }
        guard !refs.isEmpty else { return true }
        // 门口的矿还剩多少
        var near = 0.0
        for i in 0..<(w.map.width * w.map.height) where w.map.ore[i] > 0 {
            let c = Cell(i % w.map.width, i / w.map.width).center
            if refs.contains(where: { $0.center.dist(c) < 9 }) { near += w.map.ore[i] }
        }
        return near < 3000 * Double(refs.count)
    }

    private func findSpot(_ w: World, _ k: BuildingKind) -> Cell? {
        let f = w.player(playerId).faction
        let size = GameData.building(f, k).size
        let enemyDir = (enemyBaseGuess(w) - base).normalized
        // 目标点：精炼厂靠矿，防御塔朝敌人，其余在基地后方
        var anchor = base
        if k == .refinery {
            if let ore = bestOreSpot(w) { anchor = ore }
        } else if k == .turret {
            anchor = (lastThreat.map { base + ($0 - base).normalized * 6 }) ?? base + enemyDir * 6
        } else if k == .power || k == .radar || k == .tech {
            anchor = base - enemyDir * 3
        } else {
            anchor = base + enemyDir * 2
        }
        var best: Cell? = nil
        var bestD = Double.infinity
        let r = 12
        let bx = Int(base.x), by = Int(base.y)
        for dx in -r...r { for dy in -r...r {
            let o = Cell(bx + dx, by + dy)
            guard w.map.inBounds(o.x, o.y) else { continue }
            let c = Vec2(Double(o.x) + Double(size) / 2, Double(o.y) + Double(size) / 2)
            let d = c.dist(anchor) + rng.unit() * 0.5
            guard d < bestD else { continue }
            // 建筑之间留一格路
            guard w.validPlacement(playerId, k, o), spacingOK(w, o, size) else { continue }
            bestD = d; best = o
        } }
        return best
    }

    private func spacingOK(_ w: World, _ o: Cell, _ size: Int) -> Bool {
        for dx in -1...size { for dy in -1...size {
            let x = o.x + dx, y = o.y + dy
            if w.map.inBounds(x, y) && w.map.occupant[w.map.idx(x, y)] >= 0 { return false }
        } }
        return true
    }

    private func bestOreSpot(_ w: World) -> Vec2? {
        // 在建造范围内、离剩余矿最多的地方
        var best: Vec2? = nil
        var bestScore = -1.0
        let own = w.buildingsOf(playerId)
        let refs = own.filter { $0.def.kind == .refinery }
        for i in 0..<(w.map.width * w.map.height) where w.map.ore[i] > 150 {
            let c = Cell(i % w.map.width, i / w.map.width).center
            guard own.contains(where: { $0.center.dist(c) < GameData.buildRadius + 3 }) else { continue }
            if refs.contains(where: { $0.center.dist(c) < 5 }) { continue }
            var s = 0.0
            for j in 0..<(w.map.width * w.map.height) where w.map.ore[j] > 0 {
                let cj = Cell(j % w.map.width, j / w.map.width).center
                if cj.dist(c) < 4 { s += w.map.ore[j] }
            }
            s -= c.dist(base) * 20
            if s > bestScore { bestScore = s; best = c }
        }
        return best
    }

    private func produce(_ w: World, reserve buildingReserve: Double) {
        let p = w.player(playerId)
        let f = p.faction
        let refs = w.count(playerId, .refinery)
        let harvesters = w.units.filter { $0.owner == playerId && $0.alive && $0.def.role == .harvester }.count
        let queuedHarv = (p.unitQueues[.factory] ?? []).filter { GameData.units[$0.defId].role == .harvester }.count
        var reserve = buildingReserve
        if w.count(playerId, .factory) == 0 || w.count(playerId, .refinery) == 0 { reserve = max(reserve, 1200) }
        let harvTarget = min(refs * profile.harvestersPerRefinery, 9)
        if w.has(playerId, .factory) && harvesters + queuedHarv < harvTarget {
            if p.money >= 1000 { w.queueUnit(playerId, GameData.unit(f, .harvester)) }
            else if harvesters + queuedHarv == 0 && refs > 0 { reserve = max(reserve, 1000) }   // 一辆采砂车都没有时，无论如何先攒钱
            else if safe && rng.chance(profile.econDiscipline) && (lastThreat == nil || w.time - threatSeenAt > 20) { reserve = max(reserve, 1000) }
        }
        guard doDefense || doOffense || doEconomy else { return }
        for k in [BuildingKind.barracks, .factory] {
            let producers = w.count(playerId, k)
            guard producers > 0 else { continue }
            var q = p.unitQueues[k]?.count ?? 0
            while q < 2 && p.money > reserve + 100 {
                guard let def = pickUnit(w, from: k), p.money - Double(def.cost) >= reserve else { break }
                if !w.queueUnit(playerId, def) { break }
                q += 1
            }
        }
    }

    private func pickUnit(_ w: World, from k: BuildingKind) -> UnitDef? {
        let f = w.player(playerId).faction
        var weights: [(UnitRole, Double)]
        if k == .barracks {
            weights = [(.infantry, 0.55), (.antiArmor, 0.45)]
            if profile.counter, let heavy = enemyMix[.tank], heavy + (enemyMix[.special] ?? 0) > (enemyMix[.infantry] ?? 0) * 1.5 {
                weights = [(.infantry, 0.25), (.antiArmor, 0.75)]
            }
        } else {
            weights = [(.tank, 0.55), (.artillery, 0.2), (.special, 0.25)]
            if profile.counter {
                let inf = (enemyMix[.infantry] ?? 0) + (enemyMix[.antiArmor] ?? 0)
                let veh = (enemyMix[.tank] ?? 0) + (enemyMix[.special] ?? 0) + (enemyMix[.artillery] ?? 0)
                if inf > veh * 1.5 { weights = [(.tank, 0.4), (.artillery, 0.35), (.special, 0.25)] }
            }
        }
        let available = weights.filter { w.canTrain(playerId, GameData.unit(f, $0.0)) }
        guard !available.isEmpty else { return nil }
        let total = available.reduce(0) { $0 + $1.1 }
        var r = rng.unit() * total
        for (role, wt) in available {
            r -= wt
            if r <= 0 { return GameData.unit(f, role) }
        }
        return GameData.unit(f, available.last!.0)
    }

    // MARK: 战术

    private func enemyBaseGuess(_ w: World) -> Vec2 {
        let p = w.player(playerId)
        if let hq = p.knownBuildings.values.first(where: { $0.0 == .hq }) { return hq.1 }
        if let any = p.knownBuildings.values.min(by: { $0.1.dist(base) < $1.1.dist(base) }) { return any.1 }
        let starts = w.map.startCells.map { $0.center }
        return starts.max { $0.dist(base) < $1.dist(base) } ?? Vec2(Double(w.map.width) / 2, Double(w.map.height) / 2)
    }

    private func tactical(_ w: World) {
        let army = w.units.filter { $0.owner == playerId && $0.alive && $0.isCombat }
        guard !army.isEmpty else { return }
        // 混编部队里的两栖单位跟着陆军走，不单独过河送死
        // 陆军占多数时两栖单位跟着走；以两栖为主时整支部队抄水路
        let landValue = army.reduce(0.0) { $0 + ($1.def.moveClass == .land ? Double($1.value) : 0) }
        let totalValue = army.reduce(0.0) { $0 + Double($1.value) }
        let hasLand = landValue > totalValue * 0.25
        for u in army where u.def.moveClass == .amphibious { u.groupLand = hasLand }
        let own = w.buildingsOf(playerId)
        let armyValue = army.reduce(0.0) { $0 + Double($1.value) }

        // 指挥官残血先撤
        if profile.protectCommander, let c = w.commander(of: playerId), c.hp < c.maxHp * 0.35, c.pos.dist(base) > 6 {
            w.commandMove([c.id], to: base, attackMove: false)
        }

        // 1. 守家
        var threat: Vec2? = nil
        var threatValue = 0.0
        for u in w.units where u.alive && w.enemies(of: u.owner, playerId) && w.targetable(u, by: playerId) && u.def.role != .harvester {
            if own.contains(where: { $0.center.dist(u.pos) < 11 }) {
                threatValue += Double(u.value)
                threat = threat.map { ($0 + u.pos) * 0.5 } ?? u.pos
            }
        }
        if threat == nil && defendedValue > 1500 && w.time - threatSeenAt < 8 {
            justDefended = true; defendedValue = 0
        }
        if let t = threat, doDefense {
            lastThreat = t
            threatSeenAt = w.time
            defendedValue = max(defendedValue, threatValue)
            let defenders = army.filter { $0.pos.dist(t) < 26 && !($0.def.role == .commander && profile.protectCommander && $0.hp < $0.maxHp * 0.35) }
            // 小股骚扰只派一部分
            var sent = 0.0
            for u in defenders.sorted(by: { $0.pos.distSq(t) < $1.pos.distSq(t) }) {
                if sent > threatValue * 2.2 + 600 && phase == .attack { break }
                if u.def.deployable {
                    if u.pos.dist(t) < 7 && !u.deployed { w.commandDeploy([u.id], deploy: true) }
                    else if !u.deployed { w.commandMove([u.id], to: t, attackMove: true) }
                } else if u.order != .attackMove || u.goal.dist(t) > 4 {
                    w.commandMove([u.id], to: t, attackMove: true)
                }
                sent += Double(u.value)
            }
            if !doOffense || threatValue > armyValue * 0.5 { return }
        }

        guard doOffense else { return }
        let enemyBase = enemyBaseGuess(w)
        let rally = base + (enemyBase - base).normalized * (w.time < 360 ? 6 : 9)
        let pop = w.population(playerId)

        switch phase {
        case .gather, .regroup:
            for u in army where u.speedCap < .infinity { u.speedCap = .infinity }
            for u in army where u.order == .idle || u.order == .hold {
                if u.deployed { if threat == nil { w.commandDeploy([u.id], deploy: false) } else { continue } }
                if u.pos.dist(rally) > 4 { w.commandMove([u.id], to: rally, attackMove: true) }
            }
            var needed = max(profile.attackValue * (w.time < 420 ? 0.8 : 1.0), enemyArmySeen * profile.attackRatio)
            // 最强档开局先稳住，不急着送
            if profile.counter && w.time < 300 { needed = max(needed, enemyArmySeen * 1.5, profile.attackValue) }
            // 刚打退一波进攻：趁对面空虚反推
            if profile.counter && justDefended && armyValue > profile.attackValue * 0.55 { needed = 0 }
            let maxed = pop >= GameData.unitCap - 4
            if armyValue >= needed || maxed || (w.time > 900 && armyValue > enemyArmySeen * 0.9 && armyValue > 3000) || (w.time > 1200 && armyValue > 2000) || (w.player(playerId).money < 200 && armyValue > profile.attackValue * 0.6 && w.time > 600) {
                justDefended = false
                phase = .attack
                attackStartedAt = w.time
                attackTarget = pickTarget(w)
            }
        case .attack:
            if attackTarget == nil || targetGone(w, attackTarget!) { attackTarget = pickTarget(w) }
            guard let tgt = attackTarget else { phase = .gather; return }
            // 前线战力对比
            let front = army.map { $0.pos }.reduce(Vec2.zero, +) * (1 / Double(army.count))
            var enemyNear = 0.0
            for u in w.units where u.alive && w.enemies(of: u.owner, playerId) && u.isCombat && w.targetable(u, by: playerId) && u.pos.dist(front) < 9 {
                enemyNear += Double(u.value)
            }
            for b in w.buildings where b.alive && w.enemies(of: b.owner, playerId) && b.def.weapon != nil && b.center.dist(front) < 9 && w.buildingVisible(b, to: playerId) {
                enemyNear += 700
            }
            let mineNear = army.filter { $0.pos.dist(front) < 10 }.reduce(0.0) { $0 + Double($1.value) }
            if profile.retreat && enemyNear > mineNear * 1.6 && enemyNear > 1200 {
                phase = .regroup
                for u in army where !u.deployed { w.commandMove([u.id], to: rally, attackMove: false) }
                return
            }
            if armyValue < profile.attackValue * 0.3 && w.time - attackStartedAt > 30 {
                phase = .gather
                for u in army where !u.deployed { w.commandMove([u.id], to: rally, attackMove: false) }
                return
            }
            // 行军时按最慢的单位走，别让快的先到先送（最强档才会）
            if profile.focusFire {
                let marching = army.filter { !$0.deployed && $0.def.role != .commander }
                let slowest = marching.map { $0.def.speed }.min() ?? 1
                for u in army { u.speedCap = enemyNear > 0 ? .infinity : max(slowest * 1.1, 1.0) }
            }
            // 集火：射程内残血优先
            if profile.focusFire { focus(w, army) }
            for u in army {
                if u.deployed { w.commandDeploy([u.id], deploy: false) }
                if case .attack = u.order { continue }
                if u.def.role == .commander && profile.protectCommander && u.hp < u.maxHp * 0.35 { continue }
                if u.order == .idle || u.order == .hold || u.goal.dist(tgt) > 3 || u.order == .move {
                    w.commandMove([u.id], to: tgt, attackMove: true)
                }
            }
            // 慢的部队别掉队太远
            let lead = army.min { $0.pos.distSq(tgt) < $1.pos.distSq(tgt) }!
            if lead.pos.dist(front) > 9 && enemyNear == 0 {
                w.commandMove([lead.id], to: front, attackMove: true)
            }
        }
    }

    private func focus(_ w: World, _ army: [Unit]) {
        // 找一个大家都够得着的残血目标
        var cand: [Int: Double] = [:]
        for u in army {
            guard let wp = w.weapon(of: u) else { continue }
            for t in w.nearbyUnits(u.pos, wp.range + 0.5) where t.alive && w.enemies(of: t.owner, playerId) && w.targetable(t, by: playerId) {
                if t.pos.dist(u.pos) <= wp.range + t.def.radius && t.pos.dist(u.pos) >= wp.minRange {
                    cand[t.id, default: 0] += wp.damage * wp.vs[t.def.armor.rawValue]
                }
            }
        }
        guard let bestPick = cand.max(by: { a, b in
            let ua = w.unitById[a.key]!, ub = w.unitById[b.key]!
            // 能打死的优先：预计伤害 / 剩余血量
            return a.value / max(1, ua.hp) < b.value / max(1, ub.hp)
        }) else { return }
        let tid = bestPick.key
        guard let t = w.unitById[tid] else { return }
        let ids = army.filter { u in
            guard let wp = w.weapon(of: u) else { return false }
            let d = t.pos.dist(u.pos)
            return d <= wp.range + t.def.radius && d >= wp.minRange && wp.vs[t.def.armor.rawValue] >= 0.5
        }.map { $0.id }
        if ids.count >= 2 { w.commandAttack(ids, target: tid) }
    }

    private func pickTarget(_ w: World) -> Vec2? {
        let p = w.player(playerId)
        let known = p.knownBuildings.values.filter { !w.player($0.2).defeated }
        let front = w.unitsOf(playerId).filter { $0.isCombat }.map { $0.pos }
        let center = front.isEmpty ? base : front.reduce(Vec2.zero, +) * (1 / Double(front.count))
        if !known.isEmpty {
            // 最强档优先打精炼厂和生产建筑，其余就近
            let scored = known.map { info -> (Vec2, Double) in
                var s = info.1.dist(center)
                if profile.counter {
                    if info.0 == .refinery { s -= 8 }
                    if info.0 == .factory || info.0 == .barracks { s -= 4 }
                    if info.0 == .turret { s += 6 }
                }
                return (info.1, s)
            }
            return scored.min { $0.1 < $1.1 }?.0
        }
        // 什么都不知道：在地图上按离敌方出生点由近到远搜一遍
        let start = enemyBaseGuess(w)
        if w.isVisible(start, to: playerId) {
            var pts: [Vec2] = []
            let step = 8
            for y in stride(from: 4, to: w.map.height, by: step) { for x in stride(from: 4, to: w.map.width, by: step) {
                let v = Vec2(Double(x), Double(y))
                if !w.isVisible(v, to: playerId) && w.map.terrain[w.map.idx(x, y)] != .rock { pts.append(v) }
            } }
            pts.sort { $0.dist(start) < $1.dist(start) }
            if !pts.isEmpty { searchIndex += 1; return pts[min(pts.count - 1, searchIndex % max(1, min(4, pts.count)))] }
        }
        return start
    }

    private func targetGone(_ w: World, _ t: Vec2) -> Bool {
        let p = w.player(playerId)
        if p.knownBuildings.values.contains(where: { $0.1.dist(t) < 1 }) { return false }
        // 走到了也没东西
        return w.isVisible(t, to: playerId)
    }

    // MARK: 技能

    private func useSkills(_ w: World) {
        guard let c = w.commander(of: playerId) else { return }
        let p = w.player(playerId)
        let cd = p.commanderDef
        let quality = profile.skillQuality
        func enemiesNear(_ r: Double) -> (Int, Double) {
            var n = 0, v = 0.0
            for u in w.nearbyUnits(c.pos, r) where u.alive && w.enemies(of: u.owner, playerId) && w.targetable(u, by: playerId) && u.pos.dist(c.pos) <= r {
                n += 1; v += Double(u.value)
            }
            return (n, v)
        }
        func alliesHurt(_ r: Double) -> Int {
            w.nearbyUnits(c.pos, r).filter { $0.owner == playerId && $0.alive && $0.hp < $0.maxHp * 0.6 }.count
        }
        // 低档 AI 偶尔会乱放或者忘了放
        if !rng.chance(0.4 + 0.6 * quality) { return }
        if w.skillReady(playerId) {
            var go = false
            switch cd.skill {
            case .strike(let r, _, _): go = enemiesNear(r).0 >= (quality > 0.7 ? 3 : 1)
            case .rally(let r, _, _, _): go = enemiesNear(r + 2).0 >= 3
            case .heal(let r, _, _): go = alliesHurt(r) >= 3
            case .distract(let r, _, _): go = enemiesNear(r).0 >= 3
            case .reveal: go = phase == .attack || enemiesNear(8).0 > 0
            default: go = enemiesNear(5).0 >= 3
            }
            if go { w.useSkill(playerId, ult: false) }
        }
        if w.ultReady(playerId) {
            var isConstruction = false
            if case .construction = cd.ult { isConstruction = true }
            var go = p.heat >= GameData.heatMax - 1 && (enemiesNear(7).0 > 0 || isConstruction)
            switch cd.ult {
            case .construction:
                let busy = p.buildJob.map { !$0.ready } ?? false
                go = go || busy || ((p.unitQueues[.factory]?.count ?? 0) + (p.unitQueues[.barracks]?.count ?? 0)) >= 3
            case .restore(let r, _, _): go = go || alliesHurt(r) >= 4
            case .strike(let r, _, _): go = go || enemiesNear(r).1 >= 1200
            default: go = go || enemiesNear(7).1 >= (quality > 0.7 ? 1500 : 600)
            }
            if go { w.useSkill(playerId, ult: true) }
        }
    }
}
