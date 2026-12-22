# 辉砂战线 Glimsand Front

原创即时战略 iOS 游戏：采辉砂、造基地、拉电力、攀科技、带着流行原型的指挥官打仗。

- 五个原创阵营：棱堡同盟、潮汐公社、回声集团、林冠议会、霓虹演艺团
- 横屏竖屏都能玩，Liquid Glass 界面
- 三档 AI 托管，全托管对老练 AI 胜率 ≥ 60%（CI 批量模拟验证）
- 引擎：SpriteKit（iOS 自带）；模拟层纯 Swift，可在 Linux 上无界面跑

设计方案：[docs/设计方案-辉砂战线.md](docs/设计方案-辉砂战线.md)

## 构建

GitHub Actions 生成未签名 IPA（`build-ipa.yml`），用 AltStore / Sideloadly / TrollStore 等工具侧载。
`autopilot-sim.yml` 跑托管胜率模拟。

## 目录

- `War/Core` 模拟层：地图、寻路、经济、战斗、AI（不依赖 UIKit）
- `War/Game` SpriteKit 战场和输入
- `War/UI` SwiftUI + Liquid Glass 界面
- `scripts/sim` 无界面批量对战程序
