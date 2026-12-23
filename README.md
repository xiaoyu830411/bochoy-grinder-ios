# Bochoy Grinder

[简体中文](README.zh-Hans.md)

Bochoy Grinder (菠菜研磨) is an iOS app that pairs with CRYSTAL coffee grinders over Bluetooth Low Energy (BLE): send grind parameters, run multi-step grind plans, and keep a local history of your grinds.

## Features

- **Drinks, beans, and grind profiles** — manage your coffee library with per-drink grind parameters (grind setting, motor RPM, feed RPM, optional reference dose).
- **Multi-step grinding** — 1–5 segments per profile, each prepared and started deliberately.
- **On-demand BLE connection** — the app connects when you pair, send, start, or stop; idle pages never hold a connection. Interrupted writes are recovered read-only and never replayed.
- **Grind records** — optional per-session history with elapsed time and multi-segment outcomes.
- **Bilingual UI** — English and Simplified Chinese, switchable in Settings.
- **Local-first** — all data stays on your device (SwiftData). No account, no server.

## TestFlight Beta

Join the public beta (tester slots are capped by Apple group settings):

https://testflight.apple.com/join/tWjEBQF6

A real CRYSTAL grinder is required for end-to-end use. The app works in demo mode without hardware.

## Related Projects

- [Bochoy Grinder for Android](https://github.com/xiaoyu830411/bochoy-grinder-android) — control the grinder and save presets on Android.

## Requirements

- iOS 17+ (a physical device; the iOS Simulator has no BLE)
- Xcode 26+ with automatic signing
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the project

## Build & Test

```bash
xcodegen generate
open BochoyGrinder.xcodeproj   # select your device, Cmd+R

# GrinderBLE package (protocol codecs, write queue, state machines)
swift test --package-path Packages/GrinderBLE

# App unit tests
xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:BochoyGrinderTests
```

UI tests (`BochoyGrinderUITests`) run against a simulator with the app in demo mode and must own the simulator exclusively.

## Documentation

- `CONTEXT.md` — domain glossary
- `docs/DECISIONS.md` — authoritative product and engineering decisions
- `docs/adr/` — architecture decision records
- `docs/RUNBOOK-real-ble.md` — real-device BLE verification checklist
- `docs/RUNBOOK-testflight.md` — TestFlight distribution process
- A companion Mac BLE grinder emulator (protocol reference) lives in a separate repository.

## AI-Assisted Development

This project is developed with AI assistance under a strict test-first workflow. If you want to use an AI coding assistant on this codebase, start with the ready-to-use prompt in [docs/ai-development.md](docs/ai-development.md) (English and 中文). `CLAUDE.md` carries the non-negotiable rules (red–green TDD, authoritative documents, safety constraints).

## License

MIT — see [LICENSE](LICENSE). Copyright (c) 2026 Bochoy Grinder.
