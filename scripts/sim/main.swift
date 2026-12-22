import Foundation
import Dispatch

// 无界面批量对战：验证"全托管"对各档 AI 的胜率，顺便看阵营平衡。
// 用法：autopilot-sim [每组局数=6] [quick]
// 门槛（见设计方案 6.2）：全托管对老练 ≥ 60%，对普通 ≥ 80%；每个托管阵营对老练也要 ≥ 60%。

let args = CommandLine.arguments
let perCell = args.count > 1 ? Int(args[1]) ?? 6 : 6
let quick = args.contains("quick")

struct Job { let mine: Faction; let theirs: Faction; let diff: Difficulty; let autopilot: Bool; let seed: UInt64 }
struct Result { let job: Job; let win: Bool; let draw: Bool; let time: Double; let timeout: Bool; let wall: Double }

// 世界地图自检：autopilot-sim atlas —— 生成 20 张大陆，打印国家/城市数量、耗时，再模拟一段战役
if args.count > 1 && args[1] == "atlas" {
    for sd in UInt64(1)...20 {
        let t0 = Date()
        let a = WorldAtlas(seed: sd * 7919)
        let dt = Date().timeIntervalSince(t0)
        let isolated = a.cities.filter { $0.neighbors.isEmpty }.count
        let perCountry = a.countries.map { c in a.cities.filter { $0.country == c.id }.count }
        print("== 大陆 \(sd): 国家 \(a.countries.count) 城市 \(a.cities.count) 各国城市 \(perCountry) 孤立城市 \(isolated) 生成 \(String(format: "%.3f", dt)) 秒")
        var st = CampaignState(seed: sd, player: 0, atlas: a, difficulty: .normal)
        var rng = RNG(seed: sd)
        for _ in 0..<60 where !st.won && !st.lost {
            let targets = a.cities.indices.filter { st.canAttack($0, a) || st.threats[$0] != nil }
            guard let c = targets.isEmpty ? nil : targets[rng.int(targets.count)] else { break }
            _ = st.battle(for: c, atlas: a)
            st.resolve(city: c, won: rng.chance(0.7), atlas: a, isZh: true)
        }
        print("   战役：\(st.turn - 1) 回合，占 \(st.owner.filter { $0 == st.player }.count) 城，胜 \(st.won) 负 \(st.lost)")
    }
    exit(0)
}

// 单局追踪：autopilot-sim trace [托管阵营] [对手阵营] [种子]
if args.count > 1 && args[1] == "trace" {
    let a = Faction(rawValue: Int(args.count > 2 ? args[2] : "0") ?? 0) ?? .bastion
    let b = Faction(rawValue: Int(args.count > 3 ? args[3] : "1") ?? 1) ?? .tide
    let sd = UInt64(args.count > 4 ? args[4] : "7") ?? 7
    var setup = MatchSetup(seed: sd, factions: [a, b])
    setup.maxTime = 30 * 60
    if args.count > 5 { setup.mode = args[5] == "infinite" ? .infinite : .classic }
    let m = Match(setup: setup, humanId: nil, difficulties: [0: .veteran, 1: .veteran])
    m.setAutopilot(.full, for: 0)
    let w = m.world
    let t0 = Date()
    var nextPrint = 0.0
    while !w.over {
        m.step()
        if w.time >= nextPrint {
            nextPrint += 60
            for p in w.players {
                let us = w.unitsOf(p.id)
                let army = us.filter { $0.isCombat }.reduce(0) { $0 + $1.value }
                let harv = us.filter { $0.def.role == .harvester }.count
                let bs = w.buildingsOf(p.id).map { "\($0.def.kind)" }.joined(separator: ",")
                print("t=\(Int(w.time)) p\(p.id) \(p.faction.zh) $\(Int(p.money)) earned=\(Int(p.earned)) power=\(p.powerDrain)/\(p.powerSupply) army=\(army) units=\(us.count) harv=\(harv) heat=\(Int(p.heat)) kills=\(p.kills) losses=\(p.losses) | \(bs)")
            }
            for p in w.players {
                let army = w.unitsOf(p.id).filter { $0.isCombat }
                let c = army.isEmpty ? Vec2.zero : army.map { $0.pos }.reduce(Vec2.zero, +) * (1 / Double(army.count))
                var orders: [String: Int] = [:]
                for u in army {
                    let k: String
                    switch u.order { case .idle: k = "idle"; case .move: k = "move"; case .attackMove: k = "amove"; case .attack: k = "atk"; case .harvest: k = "harv"; case .hold: k = "hold" }
                    orders[k, default: 0] += 1
                }
                let stuck = army.filter { $0.vel.lengthSq > 0.01 && $0.pos.dist($0.prevPos) < 0.001 }.count
                print("   p\(p.id) ai[\(m.controllerDebug(p.id))] center=(\(Int(c.x)),\(Int(c.y))) orders=\(orders.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")) stuck=\(stuck)")
            }
            print("   ticks=\(w.tick) wall=\(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
        }
    }
    print("== 结果：胜方 \(w.winnerTeam.map { "p\($0)" } ?? "无") 用时 \(Int(w.time)) 秒，墙钟 \(String(format: "%.1f", Date().timeIntervalSince(t0))) 秒")
    exit(0)
}

// 试验用：AI_VARIANT=nofocus,noretreat,... 临时改最强档参数做对照
for v in (ProcessInfo.processInfo.environment["AI_VARIANT"] ?? "").split(separator: ",") {
    switch v {
    case "nofocus": AIProfile.best.focusFire = false
    case "noretreat": AIProfile.best.retreat = false
    case "ratio1": AIProfile.best.attackRatio = 1.0
    case "ratio13": AIProfile.best.attackRatio = 1.3
    case "turrets2": AIProfile.best.maxTurrets = 2
    case "harv2": AIProfile.best.harvestersPerRefinery = 2
    case "noextra": AIProfile.best.extraProducers = false
    case "attack3500": AIProfile.best.attackValue = 3500
    case "attack6000": AIProfile.best.attackValue = 6000
    case "tidewater": AIProfile.best.amphibShortcut = true
    default: break
    }
    print("== 试验参数 \(v)")
}

// 地图玩法：MAP_MODE=classic（默认）/ infinite / city（随机城市地形）
let mapMode = ProcessInfo.processInfo.environment["MAP_MODE"] ?? "classic"
print("== 地图玩法 \(mapMode)")
func applyMap(_ setup: inout MatchSetup, _ seed: UInt64) {
    switch mapMode {
    case "infinite": setup.mode = .infinite
    case "city":
        setup.mode = .city
        setup.style = CityTerrain.allCases[Int(seed % UInt64(CityTerrain.allCases.count))].style(size: [64, 72, 80][Int(seed / 7 % 3)])
    default: break
    }
}

var jobs: [Job] = []
let diffs: [Difficulty] = quick ? [.veteran] : [.normal, .veteran, .brutal]
var seed: UInt64 = 1000
for d in diffs {
    for a in Faction.allCases { for b in Faction.allCases { for _ in 0..<perCell {
        seed += 1
        jobs.append(Job(mine: a, theirs: b, diff: d, autopilot: true, seed: seed))
    } } }
}
// 对照组：同档 AI 互打（应接近 50%），看阵营平衡
for a in Faction.allCases { for b in Faction.allCases { for _ in 0..<max(2, perCell / 2) {
    seed += 1
    jobs.append(Job(mine: a, theirs: b, diff: .veteran, autopilot: false, seed: seed))
} } }

var results = [Result?](repeating: nil, count: jobs.count)
let lock = NSLock()
var done = 0
let started = Date()

DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
    let j = jobs[i]
    let t0 = Date()
    // 交替座位，消除先后手偏差
    let me = Int(j.seed % 2)
    let other = 1 - me
    var factions: [Faction] = [.bastion, .bastion]
    factions[me] = j.mine; factions[other] = j.theirs
    var setup = MatchSetup(seed: j.seed, factions: factions)
    setup.maxTime = 30 * 60
    applyMap(&setup, j.seed)
    let m = Match(setup: setup, humanId: nil, difficulties: [me: .veteran, other: j.diff])
    if j.autopilot { m.setAutopilot(.full, for: me) }
    let winner = m.runToEnd()
    let r = Result(job: j, win: winner == me, draw: winner == nil, time: m.world.time, timeout: m.world.time >= setup.maxTime - 1, wall: Date().timeIntervalSince(t0))
    lock.lock(); results[i] = r; done += 1
    print("[\(done)/\(jobs.count)] \(j.autopilot ? "托管" : "老练")-\(j.mine.zh) vs \(j.diff.zh)-\(j.theirs.zh): \(r.win ? "胜" : (r.draw ? "平" : "负")) \(Int(r.time))s 用时 \(String(format: "%.1f", r.wall))s")
    fflush(stdout)
    lock.unlock()
}

let all = results.compactMap { $0 }
func rate(_ rs: [Result]) -> Double { rs.isEmpty ? 0 : Double(rs.filter { $0.win }.count) / Double(rs.count) }
func pct(_ x: Double) -> String { String(format: "%.0f%%", x * 100) }

var csv = "mine,theirs,difficulty,autopilot,seed,win,timeout,game_seconds,wall_seconds\n"
for r in all {
    csv += "\(r.job.mine.en),\(r.job.theirs.en),\(r.job.diff.en),\(r.job.autopilot),\(r.job.seed),\(r.win ? 1 : 0),\(r.timeout ? 1 : 0),\(Int(r.time)),\(String(format: "%.2f", r.wall))\n"
}
try? csv.write(toFile: "autopilot-results.csv", atomically: true, encoding: .utf8)

var md = "## 全托管胜率（每组 \(perCell) 局）\n\n| 对手 | 胜率 | 局数 | 平均时长 | 超时 |\n|---|---|---|---|---|\n"
var failed: [String] = []
for d in diffs {
    let rs = all.filter { $0.job.autopilot && $0.job.diff == d }
    let avg = rs.isEmpty ? 0 : rs.reduce(0) { $0 + $1.time } / Double(rs.count)
    md += "| \(d.zh) | \(pct(rate(rs))) | \(rs.count) | \(Int(avg / 60)) 分 \(Int(avg) % 60) 秒 | \(rs.filter { $0.timeout }.count) |\n"
    print("== 全托管 vs \(d.zh): \(pct(rate(rs))) (\(rs.count) 局, 平均 \(Int(avg)) 秒, 超时 \(rs.filter { $0.timeout }.count))")
    if d == .veteran && rate(rs) < 0.60 { failed.append("对老练 \(pct(rate(rs))) < 60%") }
    if d == .normal && rate(rs) < 0.80 { failed.append("对普通 \(pct(rate(rs))) < 80%") }
}
if mapMode == "city" {
    for t in CityTerrain.allCases {
        let rs = all.filter { $0.job.autopilot && $0.job.diff == .veteran && CityTerrain.allCases[Int($0.job.seed % UInt64(CityTerrain.allCases.count))] == t }
        print("== 城市地形 \(t.zh) vs 老练: \(pct(rate(rs))) (\(rs.count) 局)")
    }
    for sz in [64, 72, 80] {
        let rs = all.filter { $0.job.autopilot && $0.job.diff == .veteran && [64, 72, 80][Int($0.job.seed / 7 % 3)] == sz }
        print("== 城市地图 \(sz) 格 vs 老练: \(pct(rate(rs))) (\(rs.count) 局)")
    }
}
md += "\n### 按托管阵营（对老练）\n\n| 阵营 | 胜率 |\n|---|---|\n"
for f in Faction.allCases {
    let rs = all.filter { $0.job.autopilot && $0.job.diff == .veteran && $0.job.mine == f }
    md += "| \(f.zh) | \(pct(rate(rs))) |\n"
    print("== 托管阵营 \(f.zh) vs 老练: \(pct(rate(rs)))")
    if rate(rs) < 0.60 { failed.append("\(f.zh) 对老练 \(pct(rate(rs))) < 60%") }
}
md += "\n### 阵营平衡（老练 AI 互打，应接近 50%）\n\n| 阵营 | 胜率 |\n|---|---|\n"
for f in Faction.allCases {
    let rs = all.filter { !$0.job.autopilot && $0.job.mine == f && $0.job.theirs != f }
    md += "| \(f.zh) | \(pct(rate(rs))) |\n"
    print("== 平衡 \(f.zh): \(pct(rate(rs))) (\(rs.count) 局)")
}
let wall = Date().timeIntervalSince(started)
let perGame = all.isEmpty ? 0 : all.reduce(0) { $0 + $1.wall } / Double(all.count)
md += "\n共 \(all.count) 局，用时 \(Int(wall)) 秒（单局平均 \(String(format: "%.1f", perGame)) 秒）。\n"
print("== 共 \(all.count) 局，用时 \(Int(wall)) 秒，单局平均 \(String(format: "%.1f", perGame)) 秒")
if failed.isEmpty { md += "\n**门槛：全部通过**\n"; print("== 门槛：全部通过") }
else { md += "\n**门槛未通过：** " + failed.joined(separator: "；") + "\n"; print("== 门槛未通过：" + failed.joined(separator: "；")) }
try? md.write(toFile: "autopilot-summary.md", atomically: true, encoding: .utf8)
exit(failed.isEmpty ? 0 : 1)
