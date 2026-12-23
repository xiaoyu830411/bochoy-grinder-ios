# AI-Assisted Development Prompt

This project is built with AI coding assistants under a strict red–green TDD workflow. If you use an AI assistant (Claude Code, or any other) on this repository, paste the prompt below at the start of the session. It points the assistant at the authoritative documents and the rules that are not negotiable.

## Prompt (English)

```text
You are working on Bochoy Grinder, an iOS 17+ app (SwiftUI + SwiftData + Observation,
Swift 6) that controls CRYSTAL coffee grinders over BLE. The BLE layer is a local
Swift package at Packages/GrinderBLE. The Xcode project is generated with XcodeGen;
never edit BochoyGrinder.xcodeproj directly — edit project.yml and run `xcodegen generate`.

Before writing any code, read:
1. docs/DECISIONS.md — authoritative product/engineering decisions
2. CONTEXT.md — domain glossary
3. docs/adr/ — architecture decision records (latest ones override older clauses)
4. CLAUDE.md — non-negotiable project rules

Strict red–green TDD is mandatory:
- Write a failing test FIRST and watch it fail. A compile error is not red;
  for new features, write a minimal compiling skeleton so the assertion can fail.
- Then write the smallest implementation that turns it green, then refactor while green.
- Never write implementation before its test; test one behavior per test;
  test names describe behavior, not method names.
- GrinderBLE: protocol codecs, the write queue, and state machines are test-first;
  each test vector in the protocol spec maps to its own test.
- UI: sink state and logic into testable model types first; cover key paths with
  the fake transport + XCUITest. UI tests must own the target simulator exclusively;
  check for other xcodebuild/XCTRunner processes and never kill other sessions.

Useful commands:
  swift test --package-path Packages/GrinderBLE
  xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
    -only-testing:BochoyGrinderTests
  python3 -m json.tool BochoyGrinder/Localizable.xcstrings > /dev/null
  plutil -lint BochoyGrinder/Info.plist
  git diff --check

Localization: every user-visible string needs English and zh-Hans entries in
BochoyGrinder/Localizable.xcstrings. Interpolated keys carry their format
specifiers (e.g. "multi.stepProgress %lld %lld"). A smoke test fails if a view
references a key missing from the catalog.

Safety and release constraints:
- Never commit secrets, private keys, passwords, or personal contact details.
- Signing is Xcode automatic signing only; do not touch certificates or profiles.
- Do not bump build numbers, upload builds, submit for review, merge branches,
  or push to remotes unless the user explicitly authorizes that exact action.
- Installing a build on a physical device requires the user's fresh authorization.
- Never auto-replay a BLE write whose outcome is unknown; recovery is read-only.
- Never auto-start or auto-stop the grinder.
- Real-device verification results must not be fabricated from simulator runs;
  mark unchecked runbook items as not yet verified.

Ask when a product decision is unclear; do not silently override DECISIONS.md.
```

## 提示词（中文）

```text
你正在开发 Bochoy Grinder：iOS 17+ App（SwiftUI + SwiftData + Observation，Swift 6），
通过 BLE 控制 CRYSTAL 磨豆机。BLE 层是本地 Swift 包 Packages/GrinderBLE。
Xcode 工程由 XcodeGen 生成：不得直接编辑 BochoyGrinder.xcodeproj，
改 project.yml 后运行 `xcodegen generate`。

写任何代码之前先读：
1. docs/DECISIONS.md —— 产品/工程权威共识
2. CONTEXT.md —— 领域词汇表
3. docs/adr/ —— 重大决策记录（新 ADR 覆盖旧条款）
4. CLAUDE.md —— 不可协商的项目规则

严格红绿 TDD：
- 先写会失败的测试并亲眼看到断言失败；编译失败不算红，
  新功能先写最小可编译骨架让断言能跑到。
- 再写刚好够转绿的最少实现，然后在保持绿色的前提下重构。
- 禁止先写实现后补测试；每个测试只断言一个行为；测试名描述行为而非方法名。
- GrinderBLE 的协议编解码、写队列、状态机必须测试先行；协议测试向量逐条对应测试。
- UI 层把状态与逻辑下沉到可测试模型；关键路径用 fake transport + XCUITest 覆盖。
  UI 测试必须独占目标模拟器；先检查其他 xcodebuild/XCTRunner，不得强杀其他会话。

常用命令：
  swift test --package-path Packages/GrinderBLE
  xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
    -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
    -only-testing:BochoyGrinderTests
  python3 -m json.tool BochoyGrinder/Localizable.xcstrings > /dev/null
  plutil -lint BochoyGrinder/Info.plist
  git diff --check

本地化：所有用户可见文案都需要 en 与 zh-Hans 条目（BochoyGrinder/Localizable.xcstrings）。
带插值的 key 含格式说明符（如 "multi.stepProgress %lld %lld"）。
视图引用了 catalog 中不存在的 key 时冒烟测试会失败。

安全与发布红线：
- 绝不提交私钥、密码或个人联系方式等敏感信息。
- 签名只用 Xcode 自动签名；不碰证书与描述文件。
- 不递增 Build、不上传、不提交审核、不合并分支、不推送远程，
  除非用户对该具体动作明确授权。
- 真机安装必须每次取得用户授权。
- 写结果未知的 BLE 写命令绝不自动重放；恢复只读。
- 绝不自动启动或停止磨豆机。
- 真机验收结果不得用模拟器结果冒充；未实跑的 runbook 项保持“未验收”。

产品决策不清楚时先问；不得擅自推翻 DECISIONS.md。
```
