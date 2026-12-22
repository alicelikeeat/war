import Foundation

/// 一局对战：世界 + 各方 AI。App 和无界面模拟共用。
public final class Match {
    public let world: World
    public private(set) var controllers: [Int: AIController] = [:]
    public let humanId: Int?
    public private(set) var autopilot: AutopilotLevel = .off
    private var autopilotController: AIController?

    /// - Parameters:
    ///   - humanId: 玩家控制的一方（nil = 全部 AI，用于模拟和观战）
    ///   - difficulties: 每个 AI 玩家的难度
    public init(setup: MatchSetup, humanId: Int?, difficulties: [Int: Difficulty]) {
        world = World(setup: setup)
        self.humanId = humanId
        for (pid, d) in difficulties where pid != humanId {
            controllers[pid] = AIController(playerId: pid, profile: .of(d), seed: setup.seed)
            world.player(pid).readsDecoys = d == .brutal
        }
    }

    /// 给某一方装上"最强决策档"的托管（玩家托管 / 模拟里的托管方）
    public func setAutopilot(_ level: AutopilotLevel, for pid: Int) {
        if pid == humanId {
            autopilot = level
            world.player(pid).autopilot = level
            if level == .off {
                autopilotController = nil
                for u in world.units where u.owner == pid { u.speedCap = .infinity; u.groupLand = false }
                return
            }
            if autopilotController == nil { autopilotController = AIController(playerId: pid, profile: .best, seed: world.setup.seed ^ 0x51) }
            world.player(pid).readsDecoys = level == .full || level == .defense
            autopilotController?.configure(for: level)
        } else {
            let c = AIController(playerId: pid, profile: .best, seed: world.setup.seed ^ 0x77)
            c.configure(for: level)
            controllers[pid] = c
            world.player(pid).autopilot = level
            world.player(pid).readsDecoys = true
        }
    }

    public var autopilotDebug: String { autopilotController?.debugLine ?? controllers.values.first(where: { $0.profile.counter })?.debugLine ?? "" }
    public func controllerDebug(_ pid: Int) -> String { controllers[pid]?.debugLine ?? "" }

    public func step() {
        world.step()
        autopilotController?.update(world)
        for pid in controllers.keys.sorted() { controllers[pid]!.update(world) }
    }

    /// 跑到结束（模拟用）
    @discardableResult
    public func runToEnd() -> Int? {
        while !world.over { step() }
        return world.winnerTeam
    }
}
