import Foundation

// 纯 Swift 的模拟层：不依赖 UIKit / SpriteKit，可以在 Linux 上编译成无界面对战程序。

public struct Vec2: Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Vec2(0, 0)
    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public var length: Double { (x * x + y * y).squareRoot() }
    public var lengthSq: Double { x * x + y * y }
    public var normalized: Vec2 { let l = length; return l > 1e-9 ? Vec2(x / l, y / l) : .zero }
    public func dist(_ o: Vec2) -> Double { (self - o).length }
    public func distSq(_ o: Vec2) -> Double { (self - o).lengthSq }
    public var angle: Double { atan2(y, x) }
}

public struct Cell: Hashable {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
    public var center: Vec2 { Vec2(Double(x) + 0.5, Double(y) + 0.5) }
}

/// 确定性随机数（SplitMix64），同一个种子在任何平台上序列一致。
public struct RNG {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    public mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    public mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    public mutating func int(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
    public mutating func chance(_ p: Double) -> Bool { unit() < p }
}

public enum Armor: Int, CaseIterable { case infantry = 0, light, heavy, building }

public enum MoveClass: Int { case land = 0, amphibious = 1, air = 2 }

public enum Difficulty: Int, CaseIterable, Codable {
    case rookie = 0, normal, veteran, brutal
    public var zh: String { ["新兵", "普通", "老练", "残酷"][rawValue] }
    public var en: String { ["Rookie", "Normal", "Veteran", "Brutal"][rawValue] }
}

/// 玩家托管档位。full 用最强的决策档（不作弊）。
public enum AutopilotLevel: Int, CaseIterable, Codable {
    case off = 0, economy, defense, full
    public var zh: String { ["手动", "托管经济", "托管防守", "全托管"][rawValue] }
    public var en: String { ["Manual", "Economy", "Defense", "Full auto"][rawValue] }
}

@inline(__always) func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }
