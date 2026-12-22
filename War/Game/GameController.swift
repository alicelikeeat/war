import SwiftUI
import Foundation

struct BuildOption: Equatable, Identifiable {
    var id: Int { kind.rawValue }
    let kind: BuildingKind
    let name: String
    let cost: Int
    let enabled: Bool
}

struct UnitOption: Equatable, Identifiable {
    var id: Int { defId }
    let defId: Int
    let role: UnitRole
    let name: String
    let cost: Int
    let enabled: Bool
    let queued: Int
    let progress: Double       // 队首这个单位的进度（0–1），不在队首为 0
}

struct SelectionInfo: Equatable {
    var count = 0
    var title = ""
    var hpFraction = 1.0
    var canDeploy = false
    var deployed = false
    var isHarvester = false
    var building: BuildingKind? = nil
}

struct HUDSnapshot: Equatable {
    var money = 0
    var pop = 0
    var powerSupply = 0
    var powerDrain = 0
    var heat = 0.0
    var commanderAlive = true
    var respawnIn = 0
    var skillReady = false
    var skillCooldown = 0
    var ultReady = false
    var buildKind: BuildingKind? = nil
    var buildProgress = 0.0
    var buildReady = false
    var buildOptions: [BuildOption] = []
    var infantryOptions: [UnitOption] = []
    var vehicleOptions: [UnitOption] = []
    var selection = SelectionInfo()
    var time = 0
    var autopilot: AutopilotLevel = .off
    var underAttack = false
    var gameOver: Bool? = nil        // true = 胜利，false = 失败
}

struct MinimapSnapshot: Equatable {
    var mine: [CGPoint] = []
    var enemy: [CGPoint] = []
    var myBuildings: [CGRect] = []
    var enemyBuildings: [CGRect] = []
    var camera: CGRect = .zero
    var extent = 0
}

struct Bubble: Identifiable, Equatable {
    let id: Int
    let text: String
    let born: Date
}

/// 一局游戏的会话：持有对局、驱动模拟、给界面出快照、接收玩家指令。
final class GameSession: ObservableObject {
    let config: GameConfig
    private(set) var match: Match
    var world: World { match.world }
    let me = 0

    @Published var hud = HUDSnapshot()
    @Published var minimap = MinimapSnapshot()
    @Published var bubbles: [Bubble] = []
    @Published var paused = false
    @Published var placing = false
    @Published var boxMode = false
    @Published var attackMoveArmed = false
    @Published var groups: [[Int]] = Array(repeating: [], count: 5)
    @Published var mapViewSize: CGSize = .zero

    var selection: [Int] = [] { didSet { selectionChanged = true } }
    var selectedBuilding: Int? = nil { didSet { selectionChanged = true } }
    var selectionChanged = true
    /// 渲染层每帧读：当前处在两次模拟之间的比例，用来插值位置
    private(set) var alpha: Double = 0
    private var accumulator: Double = 0
    private var hudTimer: Double = 0
    private var miniTimer: Double = 0
    private var bubbleId = 0
    private var lastBubble = Date.distantPast
    private var lastAttackAlert = -100.0
    /// 渲染层取走的事件
    var pendingEffects: [SimEvent] = []
    var cameraRect: CGRect = .zero
    var jumpRequest: Vec2? = nil

    init(config: GameConfig) {
        self.config = config
        var setup = MatchSetup(seed: config.seed, factions: [config.myFaction, config.enemyFaction])
        setup.maxTime = 60 * 60
        setup.mode = config.mapMode
        setup.style = config.style
        match = Match(setup: setup, humanId: 0, difficulties: [1: config.difficulty])
        match.world.keepEvents = true
        if config.autopilot != .off { match.setAutopilot(config.autopilot, for: 0) }
        refreshHUD(force: true)
    }

    func restart() {
        var setup = MatchSetup(seed: UInt64.random(in: 1...UInt64(Int32.max)), factions: [config.myFaction, config.enemyFaction])
        setup.maxTime = 60 * 60
        setup.mode = config.mapMode
        setup.style = config.style
        match = Match(setup: setup, humanId: 0, difficulties: [1: config.difficulty])
        match.world.keepEvents = true
        if hud.autopilot != .off { match.setAutopilot(hud.autopilot, for: 0) }
        selection = []; selectedBuilding = nil; groups = Array(repeating: [], count: 5); bubbles = []
        hud = HUDSnapshot()
        refreshHUD(force: true)
        resetRequested = true
    }
    var resetRequested = false

    // MARK: 驱动

    /// 渲染层每帧调用
    func advance(_ dt: Double) {
        guard !paused, !world.over else {
            if world.over && hud.gameOver == nil { refreshHUD(force: true) }
            return
        }
        accumulator += min(dt, 0.25)
        var steps = 0
        while accumulator >= World.dt && steps < 4 {
            match.step()
            accumulator -= World.dt
            steps += 1
            drainEvents()
        }
        if steps == 4 { accumulator = 0 }
        alpha = accumulator / World.dt
        hudTimer += dt; miniTimer += dt
        // 界面最多每秒 4 次
        if hudTimer >= 0.25 { hudTimer = 0; refreshHUD(force: false) }
        if miniTimer >= 0.5 { miniTimer = 0; refreshMinimap() }
    }

    private func drainEvents() {
        guard !world.events.isEmpty else { return }
        for e in world.events {
            pendingEffects.append(e)
            switch e.kind {
            case .highlight(let p, let k, _):
                bubble(for: k, mine: p == me)
            case .skill(let p, _, _, let name, let ult):
                let cd = world.player(p).commanderDef
                if p == me { say(cd.name + "：" + (L10n.isZh ? cd.lineZh.randomElement()! : name)) }
                else if ult { say(L("对面放大招了：", "Enemy ultimate: ") + name) }
            case .commanderDown(let p):
                say(p == me ? L("我方指挥官倒下了！45 秒后回来", "Our commander is down! Back in 45s") : L("敌方指挥官被击倒！", "Enemy commander down!"))
            case .underAttack(let p, _):
                if p == me && world.time - lastAttackAlert > 20 { lastAttackAlert = world.time; hud.underAttack = true }
            default: break
            }
        }
        world.events.removeAll(keepingCapacity: true)
        if pendingEffects.count > 400 { pendingEffects.removeFirst(pendingEffects.count - 400) }
    }

    private func bubble(for k: HighlightKind, mine: Bool) {
        let linesMine: [HighlightKind: [String]] = [
            .firstBlood: ["一血！", "开门红", "这波先手漂亮"],
            .outnumberedWin: ["以少胜多！这操作绝了", "这包抄我愿称之为艺术", "残血反杀，热度拉满"],
            .buildingKill: ["拆家了拆家了", "这建筑没了", "推进推进！"],
            .commanderKill: ["指挥官被打下来了！", "斩首成功", "热搜预定"],
            .harvesterKill: ["偷矿车成功", "经济打击！", "对面要饿肚子了"],
            .multiKill: ["连杀！", "收割机", "停不下来"],
        ]
        let linesEnemy: [HighlightKind: [String]] = [
            .firstBlood: ["被拿一血了", "开局不顺"],
            .outnumberedWin: ["被反杀了…", "对面这操作有点东西"],
            .buildingKill: ["家被拆了！", "快回防"],
            .commanderKill: ["我方指挥官倒下", "保护好指挥官啊"],
            .harvesterKill: ["矿车被偷了", "经济被打了"],
            .multiKill: ["顶不住了"],
        ]
        let en: [HighlightKind: String] = [.firstBlood: "First blood!", .outnumberedWin: "Outnumbered and still won!", .buildingKill: "Building down!",
                                           .commanderKill: "Commander down!", .harvesterKill: "Harvester sniped!", .multiKill: "Multi kill!"]
        let text = L10n.isZh ? ((mine ? linesMine : linesEnemy)[k]?.randomElement() ?? "") : (mine ? "" : "Enemy: ") + (en[k] ?? "")
        say(text)
    }

    private func say(_ text: String) {
        guard GameSettings.shared.danmaku, !text.isEmpty else { return }
        let now = Date()
        guard now.timeIntervalSince(lastBubble) > 1.0 else { return }
        lastBubble = now
        bubbleId += 1
        bubbles.append(Bubble(id: bubbleId, text: text, born: now))
        if bubbles.count > 2 { bubbles.removeFirst(bubbles.count - 2) }
    }

    func pruneBubbles() {
        let now = Date()
        let kept = bubbles.filter { now.timeIntervalSince($0.born) < 3.5 }
        if kept.count != bubbles.count { bubbles = kept }
    }

    // MARK: 快照

    func refreshHUD(force: Bool) {
        let w = world
        let p = w.player(me)
        var s = HUDSnapshot()
        s.money = Int(p.money)
        s.pop = w.population(me)
        s.powerSupply = p.powerSupply
        s.powerDrain = p.powerDrain
        s.heat = p.heat
        s.commanderAlive = w.commander(of: me) != nil
        s.respawnIn = p.commanderRespawnAt > 0 ? max(0, Int(p.commanderRespawnAt - w.time)) : 0
        s.skillReady = w.skillReady(me)
        s.skillCooldown = max(0, Int(p.skillReadyAt - w.time))
        s.ultReady = w.ultReady(me)
        if let j = p.buildJob {
            s.buildKind = j.kind
            s.buildProgress = min(1, j.progress / GameData.building(p.faction, j.kind).buildTime)
            s.buildReady = j.ready
        }
        let kinds: [BuildingKind] = [.power, .refinery, .barracks, .factory, .turret, .radar, .tech]
        s.buildOptions = kinds.map { k -> BuildOption in
            let d = GameData.building(p.faction, k)
            return BuildOption(kind: k, name: d.name, cost: d.cost, enabled: w.canBuild(me, k))
        }
        func unitOpts(_ k: BuildingKind) -> [UnitOption] {
            let q = p.unitQueues[k] ?? []
            return GameData.unitsOf(p.faction).filter { $0.producedAt == k && $0.role != .commander }.map { d in
                let queued = q.filter { $0.defId == d.id }.count
                let prog = q.first?.defId == d.id ? min(1, (q.first?.progress ?? 0) / d.buildTime) : 0
                return UnitOption(defId: d.id, role: d.role, name: d.name, cost: d.cost, enabled: w.canTrain(me, d), queued: queued, progress: prog)
            }
        }
        s.infantryOptions = unitOpts(.barracks)
        s.vehicleOptions = unitOpts(.factory)
        // 选择
        selection = selection.filter { w.unitById[$0]?.alive == true }
        if let b = selectedBuilding, w.buildingById[b] == nil { selectedBuilding = nil }
        var sel = SelectionInfo()
        let us = selection.compactMap { w.unitById[$0] }
        if !us.isEmpty {
            sel.count = us.count
            let kinds = Set(us.map { $0.def.id })
            sel.title = kinds.count == 1 ? us[0].def.name : L("混合部队", "Mixed squad")
            sel.hpFraction = us.reduce(0) { $0 + $1.hp } / max(1, us.reduce(0) { $0 + $1.maxHp })
            sel.canDeploy = us.contains { $0.def.deployable }
            sel.deployed = us.contains { $0.deployed }
            sel.isHarvester = us.allSatisfy { $0.def.role == .harvester }
        } else if let bid = selectedBuilding, let b = w.buildingById[bid] {
            sel.count = 1
            sel.title = b.def.name
            sel.hpFraction = b.hp / b.maxHp
            sel.building = b.def.kind
        }
        s.selection = sel
        s.time = Int(w.time)
        s.autopilot = match.autopilot
        s.underAttack = hud.underAttack && w.time - lastAttackAlert < 4
        if w.over { s.gameOver = w.winnerTeam == p.team }
        if p.defeated { s.gameOver = false }
        if force || s != hud { hud = s }
        pruneBubbles()
    }

    func refreshMinimap() {
        let w = world
        var m = MinimapSnapshot()
        let W = Double(w.map.width), H = Double(w.map.height)
        let X0 = w.map.minX, Y0 = w.map.minY
        m.extent = w.map.extentVersion
        for u in w.units where u.alive && u.def.role != .decoy || (u.alive && u.owner != me) {
            let pt = CGPoint(x: (u.pos.x - X0) / W, y: 1 - (u.pos.y - Y0) / H)
            if u.owner == me { m.mine.append(pt) } else if w.targetable(u, by: me) { m.enemy.append(pt) }
        }
        for b in w.buildings where b.alive {
            let r = CGRect(x: (Double(b.origin.x) - X0) / W, y: 1 - (Double(b.origin.y + b.def.size) - Y0) / H, width: Double(b.def.size) / W, height: Double(b.def.size) / H)
            if b.owner == me { m.myBuildings.append(r) }
        }
        for (_, info) in w.player(me).knownBuildings {
            let s = 2.0
            m.enemyBuildings.append(CGRect(x: (info.1.x - s / 2 - X0) / W, y: 1 - (info.1.y + s / 2 - Y0) / H, width: s / W, height: s / H))
        }
        m.camera = cameraRect
        if m != minimap { minimap = m }
    }

    // MARK: 指令（来自触屏）

    func setAutopilot(_ level: AutopilotLevel) {
        match.setAutopilot(level, for: me)
        refreshHUD(force: true)
    }

    func tapBuild(_ k: BuildingKind) {
        let p = world.player(me)
        if let j = p.buildJob {
            if j.kind == k && j.ready { placing = true }
            return
        }
        world.queueBuilding(me, k)
        refreshHUD(force: true)
    }

    func cancelBuild() { world.cancelBuilding(me); placing = false; refreshHUD(force: true) }

    func tapUnit(_ defId: Int) { world.queueUnit(me, GameData.units[defId]); refreshHUD(force: true) }
    func cancelUnit(_ defId: Int) { world.cancelUnit(me, defId: defId); refreshHUD(force: true) }

    func place(at cell: Cell) -> Bool {
        let ok = world.placeBuilding(me, at: cell)
        if ok { placing = false; refreshHUD(force: true) }
        return ok
    }

    func skill(ult: Bool) {
        if world.useSkill(me, ult: ult) { refreshHUD(force: true) }
    }

    func stop() { world.commandStop(selection) }
    func hold() { world.commandHold(selection) }
    func deploy() { world.commandDeploy(selection) ; refreshHUD(force: true) }
    func harvest() { world.commandHarvest(selection) }

    func saveGroup(_ i: Int) { groups[i] = selection }
    func selectGroup(_ i: Int) -> Vec2? {
        let alive = groups[i].filter { world.unitById[$0]?.alive == true }
        groups[i] = alive
        guard !alive.isEmpty else { return nil }
        if selection == alive {
            // 连点两次：镜头跳过去
            let pts = alive.compactMap { world.unitById[$0]?.pos }
            return pts.reduce(Vec2.zero, +) * (1 / Double(pts.count))
        }
        selection = alive; selectedBuilding = nil
        refreshHUD(force: true)
        return nil
    }

    /// 点地图
    func tapWorld(_ p: Vec2, doubleTap: Bool, visibleRect: CGRect) {
        let w = world
        // 点到己方单位
        if let u = w.nearbyUnits(p, 1.2).filter({ $0.alive && $0.owner == me && $0.def.role != .decoy && $0.pos.dist(p) < max(0.7, $0.def.radius + 0.35) }).min(by: { $0.pos.distSq(p) < $1.pos.distSq(p) }) {
            if doubleTap {
                selection = w.units.filter { $0.owner == me && $0.alive && $0.def.id == u.def.id && visibleRect.contains(CGPoint(x: $0.pos.x, y: $0.pos.y)) }.map { $0.id }
            } else {
                selection = [u.id]
            }
            selectedBuilding = nil
            refreshHUD(force: true)
            return
        }
        // 点到敌方单位：攻击
        let enemyUnit = w.nearbyUnits(p, 1.2).filter { $0.alive && w.enemies(of: $0.owner, me) && w.targetable($0, by: me) && $0.pos.dist(p) < max(0.7, $0.def.radius + 0.35) }.min { $0.pos.distSq(p) < $1.pos.distSq(p) }
        let c = w.map.cellOf(p)
        let occ = w.map.occupant[w.map.idx(c.x, c.y)]
        let bld = occ >= 0 ? w.buildingById[occ] : nil
        if !selection.isEmpty {
            if let e = enemyUnit { w.commandAttack(selection, target: e.id); attackMoveArmed = false; effectMarker(p, attack: true); return }
            if let b = bld, w.enemies(of: b.owner, me), w.buildingVisible(b, to: me) || w.player(me).knownBuildings[b.id] != nil {
                w.commandAttack(selection, target: b.id); attackMoveArmed = false; effectMarker(b.center, attack: true); return
            }
            if let b = bld, b.owner == me, b.def.kind == .refinery, selection.allSatisfy({ w.unitById[$0]?.def.role == .harvester }) {
                w.commandHarvest(selection); return
            }
            if bld == nil || bld!.owner != me {
                let harvesters = selection.filter { w.unitById[$0]?.def.role == .harvester }
                if !harvesters.isEmpty && w.map.ore[w.map.idx(c.x, c.y)] > 0 {
                    w.commandHarvest(harvesters)
                }
                w.commandMove(selection, to: p, attackMove: attackMoveArmed)
                effectMarker(p, attack: attackMoveArmed)
                attackMoveArmed = false
                return
            }
        }
        if let b = bld, b.owner == me {
            selection = []
            selectedBuilding = b.id
            refreshHUD(force: true)
            return
        }
        if selectedBuilding != nil, let b = w.buildingById[selectedBuilding!], b.def.kind == .barracks || b.def.kind == .factory {
            w.player(me).rally = p
            effectMarker(p, attack: false)
            return
        }
        selection = []; selectedBuilding = nil
        refreshHUD(force: true)
    }

    func boxSelect(_ a: Vec2, _ b: Vec2) {
        let x0 = min(a.x, b.x), x1 = max(a.x, b.x), y0 = min(a.y, b.y), y1 = max(a.y, b.y)
        let us = world.units.filter { $0.owner == me && $0.alive && $0.def.role != .decoy && $0.pos.x >= x0 && $0.pos.x <= x1 && $0.pos.y >= y0 && $0.pos.y <= y1 }
        // 框里有战斗单位时不选采砂车
        let combat = us.filter { $0.def.role != .harvester }
        selection = (combat.isEmpty ? us : combat).map { $0.id }
        selectedBuilding = nil
        refreshHUD(force: true)
    }

    func drawPath(_ pts: [Vec2]) {
        guard let last = pts.last, !selection.isEmpty else { return }
        // 抽稀：每隔约 2 格取一个路点
        var wps: [Vec2] = []
        var prev = pts.first!
        for p in pts.dropFirst() where p.dist(prev) > 2.2 { wps.append(p); prev = p }
        if let l = wps.last, l.dist(last) < 1 { wps.removeLast() }
        world.commandMove(selection, to: last, attackMove: attackMoveArmed, waypoints: wps)
        effectMarker(last, attack: attackMoveArmed)
        attackMoveArmed = false
    }

    func isSelectedUnit(at p: Vec2) -> Bool {
        world.nearbyUnits(p, 1.5).contains { selection.contains($0.id) && $0.pos.dist(p) < max(0.9, $0.def.radius + 0.5) }
    }

    var markers: [(Vec2, Bool, Date)] = []
    private func effectMarker(_ p: Vec2, attack: Bool) { markers.append((p, attack, Date())) }
}
