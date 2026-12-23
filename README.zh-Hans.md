# Bochoy Grinder（菠菜研磨）

[English](README.md)

Bochoy Grinder（菠菜研磨）是一款 iOS App，通过低功耗蓝牙（BLE）连接 CRYSTAL 磨豆机：发送研磨参数、执行多段研磨计划，并在本机保存研磨记录。

## 功能

- **饮品、豆子与研磨配置** — 管理咖啡资料库，按饮品设置研磨度、电机值、下豆值与可选参考豆重。
- **多段研磨** — 每份配置支持 1–5 段，每段独立准备、手动启动。
- **按需 BLE 连接** — 仅在配对、发送、启动、停止时连接；空闲页面不保持连接。写命令中断后只读恢复，绝不自动重放。
- **研磨记录** — 可选的会话历史，记录正计时与多段结果。
- **中英双语** — 设置内即时切换。
- **本地优先** — 全部数据保存在本机（SwiftData），无账号、无服务器。

## TestFlight 公开测试

通过以下链接加入公开测试（名额受群组上限限制）：

https://testflight.apple.com/join/tWjEBQF6

完整功能需要真实 CRYSTAL 磨豆机；无硬件时可使用演示模式。

## 相关项目

- [Bochoy Grinder Android 版](https://github.com/xiaoyu830411/bochoy-grinder-android) — 在 Android 上控制磨豆机并保存配置。

## 环境要求

- iOS 17+（必须真机；iOS 模拟器没有 BLE）
- Xcode 26+，自动签名
- 使用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成工程

## 构建与测试

```bash
xcodegen generate
open BochoyGrinder.xcodeproj   # 选择设备，Cmd+R

# GrinderBLE 包（协议编解码、写队列、状态机）
swift test --package-path Packages/GrinderBLE

# App 单元测试
xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:BochoyGrinderTests
```

UI 测试（`BochoyGrinderUITests`）在模拟器上以演示模式运行，必须独占目标模拟器。

## 文档

- `CONTEXT.md` — 领域词汇表
- `docs/DECISIONS.md` — 产品与工程权威共识
- `docs/adr/` — 重大决策记录（ADR）
- `docs/RUNBOOK-real-ble.md` — 真机 BLE 验收清单
- `docs/RUNBOOK-testflight.md` — TestFlight 分发流程
- 配套 Mac BLE 磨豆机模拟器（含协议权威文档）位于独立仓库。

## AI 辅助开发

本项目在严格的测试先行流程下由 AI 辅助开发。如果你想让 AI 助手参与本仓库开发，可直接使用 [docs/ai-development.md](docs/ai-development.md) 中的提示词（英文 + 中文）。`CLAUDE.md` 载有不可协商的规则（红绿 TDD、权威文档、安全约束）。

## 许可

MIT — 见 [LICENSE](LICENSE)。Copyright (c) 2026 Bochoy Grinder。
