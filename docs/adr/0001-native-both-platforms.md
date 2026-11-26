# ADR 0001：iOS/Android 双原生实现，共享行为规范而非源码

## 状态

已接受（2026-11-25）

## 背景

产品需要同时支持 iOS 与 Android。用户明确提出“先做 iOS，后面 copy 一个 Android”。可选路线：

- 双原生（iOS SwiftUI/CoreBluetooth，Android Kotlin/Compose/BLE）
- Kotlin Multiplatform 共享核心 + 原生 UI
- Flutter/React Native 单代码库

磨豆机控制依赖各平台原生 BLE 栈，且协议有大量平台相关细节（扫描过滤、GATT 缓存、写类型、后台策略）。跨平台框架的 BLE 插件会把这些差异藏进第三方层，排障困难。

## 决定

iOS 首版使用 SwiftUI + CoreBluetooth 原生实现。Android 后续用 Kotlin + Jetpack Compose + Android BLE 重写。

两端共享的不是源码，而是**行为规范**：领域词汇（见 CONTEXT.md）、协议编解码测试向量、设备状态机定义、连接初始化时序、安全约束清单，以及模拟器场景驱动的验收用例。Android 实现以“复制行为，不复制源码”为原则。

## 后果

- 优点：iOS 首版无跨平台抽象负担；BLE 问题可在原生层直接诊断；Android 实现有一份可对照的、经过验证的行为规范与测试向量。
- 代价：业务逻辑需要实现两遍；两端行为漂移是长期风险，靠共享验收用例缓解。
- 如果未来维护成本成为主要矛盾，可重新评估 KMP，届时领域层已有清晰边界，迁移成本可控。
