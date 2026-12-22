import SwiftUI
import Foundation

enum Quality: Int, CaseIterable {
    case saver = 0, balanced, smooth
    var fps: Int { self == .saver ? 30 : 60 }
    var zh: String { ["省电", "均衡", "流畅"][rawValue] }
    var en: String { ["Battery saver", "Balanced", "Smooth"][rawValue] }
    var maxEffects: Int { [40, 90, 160][rawValue] }
}

final class GameSettings: ObservableObject {
    static let shared = GameSettings()
    private let d = UserDefaults.standard

    @Published var quality: Quality { didSet { d.set(quality.rawValue, forKey: "quality") } }
    @Published var danmaku: Bool { didSet { d.set(danmaku, forKey: "danmaku") } }
    @Published var lastFaction: Int { didSet { d.set(lastFaction, forKey: "faction") } }
    @Published var lastEnemy: Int { didSet { d.set(lastEnemy, forKey: "enemy") } }
    @Published var lastDifficulty: Int { didSet { d.set(lastDifficulty, forKey: "difficulty") } }
    @Published var cameraSpeed: Double { didSet { d.set(cameraSpeed, forKey: "camSpeed") } }

    private init() {
        quality = Quality(rawValue: d.object(forKey: "quality") as? Int ?? 1) ?? .balanced
        danmaku = d.object(forKey: "danmaku") as? Bool ?? true
        lastFaction = d.object(forKey: "faction") as? Int ?? 0
        lastEnemy = d.object(forKey: "enemy") as? Int ?? -1
        lastDifficulty = d.object(forKey: "difficulty") as? Int ?? 1
        cameraSpeed = d.object(forKey: "camSpeed") as? Double ?? 1.0
    }
}

/// 简单的双语：跟随系统语言，中文以外都用英文。
enum L10n {
    static let isZh: Bool = {
        let lang = Locale.preferredLanguages.first ?? "en"
        return lang.hasPrefix("zh")
    }()
}

@inline(__always) func L(_ zh: String, _ en: String) -> String { L10n.isZh ? zh : en }

extension Faction {
    var name: String { L(zh, en) }
    var motto: String { L(mottoZh, mottoEn) }
    var trait: String { L(traitZh, traitEn) }
    var uiColor: Color { Color(red: color.0, green: color.1, blue: color.2) }
    /// 代码生成的阵营徽记和纹样（scripts/art/procgen.py）
    var emblem: Image { Image("emblem-\(self)") }
    var pattern: Image { Image("pattern-\(self)").resizable(resizingMode: .tile) }
}

extension Difficulty { var name: String { L(zh, en) } }
extension AutopilotLevel { var name: String { L(zh, en) } }
extension UnitDef { var name: String { L(zh, en) } }
extension BuildingDef { var name: String { L(zh, en) } }
extension CommanderDef {
    var name: String { L(zh, en) }
    var skillName: String { L(skillZh, skillEn) }
    var ultName: String { L(ultZh, ultEn) }
}
