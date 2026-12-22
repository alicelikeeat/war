import Foundation

// 阵营、单位、建筑、指挥官的数据表。全部原创。

public enum Faction: Int, CaseIterable, Codable {
    case bastion = 0, tide, echo, canopy, neon

    public var zh: String { ["棱堡同盟", "潮汐公社", "回声集团", "林冠议会", "霓虹演艺团"][rawValue] }
    public var en: String { ["Bastion Compact", "Tide Commune", "Echo Syndicate", "Canopy Council", "Neon Troupe"][rawValue] }
    public var mottoZh: String {
        ["守住每一寸，再一步步推过去", "水到哪里，我们就到哪里", "你看到的未必是真的", "砍倒一棵，长出一片", "全世界都在看我们"][rawValue]
    }
    public var mottoEn: String {
        ["Hold every inch, then push", "Where water goes, we go", "What you see may not be real", "Cut one, a forest grows", "The whole world is watching"][rawValue]
    }
    public var traitZh: String {
        ["移动棱堡可展开成炮台，伤害更高、更耐打",
         "蛙跃车两栖，沙鳗移动时潜入沙下无法被攻击",
         "折光坦克隐形，镜像兵开火时生成全息分身",
         "所有单位和建筑脱战 5 秒后持续回血",
         "热度获取 ×1.5，聚光塔让敌人分心，全息舞台给周围友军加伤害"][rawValue]
    }
    public var traitEn: String {
        ["Mobile Bastion deploys into a stronger turret",
         "Leapfrog is amphibious; Sand Eel can't be hit while burrowed",
         "Refractor tanks cloak; Mirror troopers spawn decoys",
         "All units and buildings regenerate out of combat",
         "Heat ×1.5; Spotlight towers distract; Holo Stage buffs allies"][rawValue]
    }
    /// 阵营主色（0–1 RGB），渲染层用。
    public var color: (Double, Double, Double) {
        [(1.00, 0.60, 0.30), (0.37, 0.84, 1.00), (0.78, 0.61, 1.00), (0.45, 0.85, 0.42), (1.00, 0.42, 0.78)][rawValue]
    }
}

public enum UnitRole: Int, Codable { case harvester, infantry, antiArmor, tank, artillery, special, commander, decoy }

public enum BuildingKind: Int, CaseIterable, Codable {
    case hq = 0, power, refinery, barracks, factory, turret, radar, tech
}

public struct Weapon {
    public var range: Double
    public var minRange: Double = 0
    public var damage: Double
    public var cooldown: Double
    public var vs: [Double]          // 按 Armor 顺序的伤害倍率
    public var splash: Double = 0
}

public struct UnitDef {
    public let id: Int
    public let faction: Faction
    public let role: UnitRole
    public let zh: String
    public let en: String
    public var cost: Int
    public var buildTime: Double
    public var hp: Double
    public var armor: Armor
    public var speed: Double
    public var sight: Double
    public var weapon: Weapon?
    public var moveClass: MoveClass = .land
    public var producedAt: BuildingKind
    public var needsTech: Bool = false
    // 特色机制
    public var deployable = false
    public var burrows = false
    public var stealth = false
    public var decoys = false
    public var aura = 0.0              // 周围友军伤害加成
    public var radius: Double = 0.35   // 碰撞半径（格）
    public var regen: Double = 0
}

public struct BuildingDef {
    public let kind: BuildingKind
    public let faction: Faction
    public let zh: String
    public let en: String
    public var cost: Int
    public var buildTime: Double
    public var hp: Double
    public var size: Int
    public var power: Int
    public var sight: Double
    public var weapon: Weapon?
    public var prereq: [BuildingKind]
}

public enum SkillEffect {
    case strike(radius: Double, damage: Double, stun: Double)
    case rally(radius: Double, attackSpeed: Double, heatMult: Double, duration: Double)
    case heal(radius: Double, perSec: Double, duration: Double)
    case distract(radius: Double, damageMult: Double, duration: Double)
    case reveal(duration: Double)
    case globalRally(attackSpeed: Double, heatMult: Double, duration: Double)
    case construction(productionMult: Double, buildingHeal: Double, duration: Double)
    case restore(radius: Double, unitHealFraction: Double, buildingHealFraction: Double)
}

public struct CommanderDef {
    public let faction: Faction
    public let zh: String
    public let en: String
    public let archetypeZh: String
    public let skillZh: String
    public let skillEn: String
    public let skill: SkillEffect
    public let skillCooldown: Double
    public let ultZh: String
    public let ultEn: String
    public let ult: SkillEffect
    public let ultHeat: Double
    public let lineZh: [String]
}

public enum GameData {
    public static let heatMax = 100.0
    public static let commanderRespawn = 45.0

    public static let commanders: [CommanderDef] = [
        CommanderDef(faction: .bastion, zh: "朵朵·铁桉", en: "Duoduo Tie'an", archetypeZh: "反差萌 · 小个子扛巨锤",
                     skillZh: "打桩", skillEn: "Pile Driver", skill: .strike(radius: 2.2, damage: 130, stun: 1.5), skillCooldown: 18,
                     ultZh: "开工啦", ultEn: "Shift Starts!", ult: .construction(productionMult: 2.5, buildingHeal: 0.35, duration: 20), ultHeat: 60,
                     lineZh: ["开工啦！", "这锤子比我高，但我更硬！", "安全帽戴好了吗？"]),
        CommanderDef(faction: .tide, zh: "汐音", en: "Shion", archetypeZh: "元气偶像",
                     skillZh: "演唱会", skillEn: "Live Show", skill: .rally(radius: 5, attackSpeed: 1.35, heatMult: 2, duration: 10), skillCooldown: 20,
                     ultZh: "高潮段", ultEn: "Chorus Drop", ult: .globalRally(attackSpeed: 1.4, heatMult: 1.5, duration: 15), ultHeat: 60,
                     lineZh: ["大家跟上节奏！", "浪来了～", "这一首送给前线！"]),
        CommanderDef(faction: .echo, zh: "零", en: "Rei", archetypeZh: "腹黑少年军师",
                     skillZh: "预判", skillEn: "Foresight", skill: .reveal(duration: 8), skillCooldown: 25,
                     ultZh: "将军", ultEn: "Checkmate", ult: .strike(radius: 4, damage: 110, stun: 3), ultHeat: 60,
                     lineZh: ["你下一步我已经看到了。", "将军。", "这盘棋很无聊。"]),
        CommanderDef(faction: .canopy, zh: "苏蔓", en: "Suman", archetypeZh: "温柔治愈系大姐姐",
                     skillZh: "春雨", skillEn: "Spring Rain", skill: .heal(radius: 4.5, perSec: 28, duration: 6), skillCooldown: 18,
                     ultZh: "万物复苏", ultEn: "Rebirth", ult: .restore(radius: 7, unitHealFraction: 1.0, buildingHealFraction: 0.3), ultHeat: 60,
                     lineZh: ["别怕，有我在。", "慢慢长，总会好的。", "雨要来了。"]),
        CommanderDef(faction: .neon, zh: "星澈", en: "Seiche", archetypeZh: "顶流偶像 C 位",
                     skillZh: "聚光灯", skillEn: "Spotlight", skill: .distract(radius: 4.5, damageMult: 0.65, duration: 8), skillCooldown: 18,
                     ultZh: "全场应援", ultEn: "Encore", ult: .globalRally(attackSpeed: 1.4, heatMult: 2, duration: 15), ultHeat: 60,
                     lineZh: ["镜头对准我。", "这一幕要上热搜。", "全场，跟我一起！"]),
    ]

    public static func commander(_ f: Faction) -> CommanderDef { commanders[f.rawValue] }

    // MARK: 单位

    public static let units: [UnitDef] = makeUnits()
    public static func unitsOf(_ f: Faction) -> [UnitDef] { units.filter { $0.faction == f && $0.role != .decoy } }
    public static func unit(_ f: Faction, _ role: UnitRole) -> UnitDef { units.first { $0.faction == f && $0.role == role }! }

    private static func makeUnits() -> [UnitDef] {
        var out: [UnitDef] = []
        var nextId = 0
        func add(_ f: Faction, _ role: UnitRole, _ zh: String, _ en: String, _ edit: (inout UnitDef) -> Void) {
            var d = template(nextId, f, role, zh, en)
            edit(&d)
            out.append(d)
            nextId += 1
        }
        let names: [Faction: [(UnitRole, String, String)]] = [
            .bastion: [(.harvester, "鹰架采砂车", "Scaffold Harvester"), (.infantry, "筑垒兵", "Rampart Trooper"), (.antiArmor, "钉锤手", "Spike Gunner"),
                       (.tank, "犀甲车", "Rhino Tank"), (.artillery, "回音炮", "Echo Howitzer"), (.special, "移动棱堡", "Mobile Bastion"),
                       (.commander, "朵朵·铁桉", "Duoduo"), (.decoy, "分身", "Decoy")],
            .tide: [(.harvester, "渠工采砂船", "Canal Harvester"), (.infantry, "浪客", "Surfer"), (.antiArmor, "涌泉兵", "Geyser Trooper"),
                    (.tank, "蛙跃车", "Leapfrog"), (.artillery, "潮涌炮", "Surge Mortar"), (.special, "沙鳗", "Sand Eel"),
                    (.commander, "汐音", "Shion"), (.decoy, "分身", "Decoy")],
            .echo: [(.harvester, "织网采集器", "Weaver Harvester"), (.infantry, "镜像兵", "Mirror Trooper"), (.antiArmor, "电弧手", "Arc Gunner"),
                    (.tank, "悬浮坦克", "Hover Tank"), (.artillery, "蜂巢车", "Hive Launcher"), (.special, "折光坦克", "Refractor"),
                    (.commander, "零", "Rei"), (.decoy, "全息分身", "Hologram")],
            .canopy: [(.harvester, "采砂甲虫", "Sand Beetle"), (.infantry, "藤卫", "Vine Guard"), (.antiArmor, "刺籽投手", "Seed Thrower"),
                      (.tank, "甲壳兽", "Shellback"), (.artillery, "孢炮", "Spore Cannon"), (.special, "荆棘爬行者", "Thorn Crawler"),
                      (.commander, "苏蔓", "Suman"), (.decoy, "分身", "Decoy")],
            .neon: [(.harvester, "巡演卡车", "Tour Truck"), (.infantry, "伴舞队", "Backup Dancers"), (.antiArmor, "音浪手", "Sonic Gunner"),
                    (.tank, "舞台车", "Stage Rig"), (.artillery, "烟火炮", "Firework Battery"), (.special, "全息舞台", "Holo Stage"),
                    (.commander, "星澈", "Seiche"), (.decoy, "分身", "Decoy")],
        ]
        for f in Faction.allCases {
            for (role, zh, en) in names[f]! {
                add(f, role, zh, en) { d in applyFaction(&d) }
            }
        }
        return out
    }

    private static func template(_ id: Int, _ f: Faction, _ role: UnitRole, _ zh: String, _ en: String) -> UnitDef {
        switch role {
        case .harvester:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 1000, buildTime: 14, hp: 650, armor: .heavy, speed: 1.6, sight: 4,
                           weapon: nil, producedAt: .factory, radius: 0.55)
        case .infantry:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 100, buildTime: 4, hp: 110, armor: .infantry, speed: 1.3, sight: 5,
                           weapon: Weapon(range: 3.2, damage: 12, cooldown: 1.0, vs: [1.0, 0.6, 0.25, 0.3]), producedAt: .barracks, radius: 0.25)
        case .antiArmor:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 250, buildTime: 6, hp: 95, armor: .infantry, speed: 1.1, sight: 5,
                           weapon: Weapon(range: 4.5, damage: 40, cooldown: 2.0, vs: [0.3, 1.0, 1.2, 0.6]), producedAt: .barracks, radius: 0.25)
        case .tank:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 700, buildTime: 10, hp: 460, armor: .heavy, speed: 1.7, sight: 5,
                           weapon: Weapon(range: 4.2, damage: 45, cooldown: 1.6, vs: [0.55, 1.0, 1.0, 0.8]), producedAt: .factory, radius: 0.45)
        case .artillery:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 900, buildTime: 12, hp: 200, armor: .light, speed: 1.3, sight: 5,
                           weapon: Weapon(range: 8, minRange: 2.5, damage: 70, cooldown: 3.5, vs: [1.0, 0.8, 0.5, 1.2], splash: 1.2),
                           producedAt: .factory, needsTech: true, radius: 0.45)
        case .special:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 1000, buildTime: 13, hp: 500, armor: .heavy, speed: 1.6, sight: 5,
                           weapon: Weapon(range: 4.5, damage: 50, cooldown: 1.6, vs: [0.6, 1.0, 1.0, 0.8]), producedAt: .factory, needsTech: true, radius: 0.5)
        case .commander:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 0, buildTime: 0, hp: 950, armor: .heavy, speed: 1.8, sight: 6,
                           weapon: Weapon(range: 4.5, damage: 42, cooldown: 1.2, vs: [1.0, 1.0, 0.9, 0.8]), producedAt: .hq, radius: 0.4, regen: 4)
        case .decoy:
            return UnitDef(id: id, faction: f, role: role, zh: zh, en: en, cost: 0, buildTime: 0, hp: 30, armor: .infantry, speed: 1.3, sight: 2,
                           weapon: nil, producedAt: .barracks, radius: 0.25)
        }
    }

    private static func applyFaction(_ d: inout UnitDef) {
        switch d.faction {
        case .bastion:
            if d.role == .tank { d.hp *= 1.25; d.speed *= 0.95; d.cost = 650 }
            if d.role == .infantry { d.hp *= 1.15; d.weapon?.damage = 14 }
            if d.role == .antiArmor { d.weapon?.damage = 44 }
            if d.role == .special {
                d.cost = 1300; d.buildTime = 15; d.hp = 1200; d.speed = 1.0; d.radius = 0.6; d.deployable = true
                d.weapon = Weapon(range: 5, damage: 60, cooldown: 2.0, vs: [0.7, 1.0, 1.0, 1.0])
            }
        case .tide:
            if d.role == .infantry { d.speed *= 1.3; d.cost = 90; d.hp = 100; d.weapon?.damage = 13 }
            if d.role == .harvester { d.moveClass = .amphibious }
            if d.role == .tank { d.moveClass = .amphibious; d.hp = 450; d.speed = 2.2; d.cost = 650; d.weapon?.damage = 48 }
            if d.role == .special {
                d.cost = 900; d.hp = 420; d.armor = .light; d.speed = 2.4; d.burrows = true
                d.weapon = Weapon(range: 2.0, damage: 85, cooldown: 1.4, vs: [0.8, 1.2, 1.0, 1.0])
            }
            if d.role == .commander { d.moveClass = .amphibious }
        case .echo:
            if d.role == .infantry { d.decoys = true; d.cost = 120 }
            if d.role == .tank { d.hp = 440; d.speed = 2.0 }
            if d.role == .artillery { d.weapon?.damage = 60; d.weapon?.cooldown = 3.0 }
            if d.role == .special {
                d.cost = 1000; d.hp = 400; d.stealth = true
                d.weapon = Weapon(range: 4.5, damage: 58, cooldown: 1.6, vs: [0.6, 1.0, 1.05, 0.8])
            }
        case .canopy:
            if d.role != .decoy { d.regen = max(d.regen, d.hp * 0.013); d.hp *= 1.1; d.speed *= 0.97 }
            if d.role == .special {
                d.cost = 600; d.buildTime = 9; d.hp = 380; d.armor = .light; d.speed = 2.6; d.radius = 0.4
                d.weapon = Weapon(range: 1.5, damage: 30, cooldown: 0.6, vs: [1.2, 1.0, 0.7, 0.8])
            }
        case .neon:
            if d.role == .infantry { d.speed = 1.7; d.cost = 90; d.hp = 95 }
            if d.role == .tank { d.weapon?.splash = 0.8; d.weapon?.damage = 41 }
            if d.role == .special {
                d.cost = 1100; d.hp = 520; d.armor = .light; d.speed = 1.4; d.aura = 0.2
                d.weapon = Weapon(range: 4, damage: 22, cooldown: 1.0, vs: [1.0, 0.9, 0.7, 0.6], splash: 1.0)
            }
        }
    }

    // MARK: 建筑

    public static func building(_ f: Faction, _ k: BuildingKind) -> BuildingDef { buildingTable[f.rawValue * BuildingKind.allCases.count + k.rawValue] }

    private static let buildingTable: [BuildingDef] = {
        var out: [BuildingDef] = []
        let names: [Faction: [String]] = [
            .bastion: ["建造厂", "电厂", "精炼厂", "兵营", "车厂", "钉炮塔", "雷达", "科技中心"],
            .tide: ["码头工坊", "潮汐电站", "精炼厂", "浪营", "船坞车厂", "水炮塔", "声呐站", "潮汐学院"],
            .echo: ["中枢", "聚变核", "精炼厂", "克隆舱", "装配线", "骇入塔", "信号塔", "研发中心"],
            .canopy: ["母巢", "光合树", "消化池", "孵化林", "甲虫巢", "荆棘塔", "感知藤", "古树"],
            .neon: ["演艺大厅", "灯光电站", "精炼厂", "排练室", "道具车间", "聚光塔", "转播车站", "制作中心"],
        ]
        let namesEn = ["Command Yard", "Power Plant", "Refinery", "Barracks", "Factory", "Turret", "Radar", "Tech Center"]
        for f in Faction.allCases {
            for k in BuildingKind.allCases {
                let zh = names[f]![k.rawValue]
                var d: BuildingDef
                switch k {
                case .hq: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 3000, buildTime: 30, hp: 2600, size: 3, power: 20, sight: 7, weapon: nil, prereq: [])
                case .power: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 300, buildTime: 7, hp: 700, size: 2, power: 100, sight: 4, weapon: nil, prereq: [])
                case .refinery: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 1500, buildTime: 14, hp: 1300, size: 3, power: -30, sight: 5, weapon: nil, prereq: [.power])
                case .barracks: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 400, buildTime: 8, hp: 850, size: 2, power: -20, sight: 5, weapon: nil, prereq: [.power])
                case .factory: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 1200, buildTime: 14, hp: 1500, size: 3, power: -40, sight: 5, weapon: nil, prereq: [.refinery])
                case .turret: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 600, buildTime: 9, hp: 750, size: 1, power: -20, sight: 6.5,
                                             weapon: Weapon(range: 5.5, damage: 30, cooldown: 1.0, vs: [1.0, 1.0, 0.9, 0.0]), prereq: [.barracks])
                case .radar: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 1000, buildTime: 12, hp: 900, size: 2, power: -40, sight: 9, weapon: nil, prereq: [.factory])
                case .tech: d = BuildingDef(kind: k, faction: f, zh: zh, en: namesEn[k.rawValue], cost: 1500, buildTime: 18, hp: 1100, size: 2, power: -80, sight: 5, weapon: nil, prereq: [.radar])
                }
                if f == .bastion && k != .turret { d.hp *= 1.1 }
                if f == .bastion && k == .turret { d.hp *= 1.3 }
                out.append(d)
            }
        }
        return out
    }()

    /// 建造范围：新建筑中心到任一己方建筑中心的最大距离。
    public static let buildRadius = 8.0
    /// 人口上限（不含指挥官和分身）：控制发热，也逼着攒满的一方出击
    public static let unitCap = 70
}
