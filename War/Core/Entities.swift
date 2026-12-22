import Foundation

public enum Order: Equatable {
    case idle
    case move            // 纯移动，不还手
    case attackMove      // 一路打过去
    case attack(Int)     // 指定目标（单位或建筑 id）
    case harvest
    case hold            // 驻守：原地不动，只打射程内
}

public enum HarvestState { case seek, toOre, mining, toRefinery, unloading }

public final class Unit {
    public let id: Int
    public let def: UnitDef
    public let owner: Int
    public var pos: Vec2
    public var prevPos: Vec2
    public var facing: Double = 0
    public var hp: Double
    public var order: Order = .idle
    public var goal: Vec2
    public var waypoints: [Vec2] = []
    public var guardPoint: Vec2
    public var targetId: Int = -1
    public var cooldown: Double = 0
    public var retargetAt: Double = 0
    public var arriveRadius: Double = 0.6
    public var vel: Vec2 = .zero
    public var lastDamageTime: Double = -100
    public var lastFireTime: Double = -100
    public var deployed = false
    public var stunUntil: Double = 0
    public var attackSpeedMult = 1.0, attackSpeedUntil = 0.0
    public var damageMult = 1.0, damageMultUntil = 0.0      // 被"分心"时 < 1
    public var healPerSec = 0.0, healUntil = 0.0
    public var revealedUntil = 0.0                          // 隐形单位被侦测到
    public var expiresAt = Double.infinity                  // 分身
    public var decoyCount = 0
    public var parentId = -1
    // 采砂
    public var cargo: Double = 0
    public var harvestState: HarvestState = .seek
    public var oreCell: Int = -1
    public var refineryId: Int = -1
    public var stuckTicks = 0
    /// 和陆军一起行动的两栖单位：走陆路，不单独抄近道过河
    public var groupLand = false
    /// 编队行军时的速度上限
    public var speedCap = Double.infinity
    public var veterancy = 0
    public var kills = 0

    init(id: Int, def: UnitDef, owner: Int, pos: Vec2) {
        self.id = id; self.def = def; self.owner = owner
        self.pos = pos; self.prevPos = pos; self.goal = pos; self.guardPoint = pos
        self.hp = def.hp
    }

    public var maxHp: Double { def.hp }
    public var alive: Bool { hp > 0 }
    public var isCombat: Bool { def.weapon != nil && def.role != .harvester }
    public var canMove: Bool { !deployed }
    public var value: Int { def.role == .commander ? 1200 : def.cost }
}

public final class Building {
    public let id: Int
    public let def: BuildingDef
    public let owner: Int
    public let origin: Cell
    public var hp: Double
    public var cooldown: Double = 0
    public var targetId: Int = -1
    public var retargetAt: Double = 0
    public var lastDamageTime: Double = -100
    public var builtAt: Double

    init(id: Int, def: BuildingDef, owner: Int, origin: Cell, time: Double) {
        self.id = id; self.def = def; self.owner = owner; self.origin = origin; self.hp = def.hp; self.builtAt = time
    }

    public var maxHp: Double { def.hp }
    public var alive: Bool { hp > 0 }
    public var center: Vec2 { Vec2(Double(origin.x) + Double(def.size) / 2, Double(origin.y) + Double(def.size) / 2) }
    public var radius: Double { Double(def.size) * 0.55 }
    public var value: Int { def.kind == .hq ? 3000 : def.cost }
}

public struct BuildJob {
    public var kind: BuildingKind
    public var progress: Double
    public var ready: Bool
}

public struct UnitJob {
    public var defId: Int
    public var progress: Double
}

public final class Player {
    public let id: Int
    public let team: Int
    public let faction: Faction
    public var money: Double
    public var heat: Double = 0
    public var powerSupply = 0
    public var powerDrain = 0
    public var defeated = false
    public var buildJob: BuildJob?
    public var unitQueues: [BuildingKind: [UnitJob]] = [.barracks: [], .factory: []]
    public var rally: Vec2?
    public var visibility: [UInt8]
    /// 记住的敌方建筑：id → (kind, 中心, 拥有者)
    public var knownBuildings: [Int: (BuildingKind, Vec2, Int)] = [:]
    public var productionMult = 1.0, productionUntil = 0.0
    public var heatMult = 1.0, heatUntil = 0.0
    public var revealUntil = 0.0
    public var skillReadyAt = 0.0
    public var commanderId = -1
    public var commanderRespawnAt = -1.0
    public var autopilot: AutopilotLevel = .off
    public var readsDecoys = false
    // 统计
    public var kills = 0
    public var losses = 0
    public var earned = 0.0
    public var spent = 0.0
    public var unitsBuilt = 0

    init(id: Int, team: Int, faction: Faction, money: Double, cells: Int) {
        self.id = id; self.team = team; self.faction = faction; self.money = money
        visibility = Array(repeating: 0, count: cells)
    }

    public var lowPower: Bool { powerDrain > powerSupply }
    public var commanderDef: CommanderDef { GameData.commander(faction) }
}

public enum SimEventKind {
    case shot(from: Vec2, to: Vec2, faction: Faction, splash: Double, role: UnitRole)
    case death(pos: Vec2, building: Bool, size: Double, faction: Faction)
    case skill(player: Int, pos: Vec2, radius: Double, name: String, ult: Bool)
    case buildingDone(player: Int, kind: BuildingKind)
    case unitDone(player: Int, defId: Int)
    case underAttack(player: Int, pos: Vec2)
    case highlight(player: Int, kind: HighlightKind, pos: Vec2)
    case commanderDown(player: Int)
    case commanderBack(player: Int)
    case defeated(player: Int)
    case mapGrew
}

public enum HighlightKind { case outnumberedWin, multiKill, firstBlood, buildingKill, commanderKill, harvesterKill }

public struct SimEvent {
    public let time: Double
    public let kind: SimEventKind
}
