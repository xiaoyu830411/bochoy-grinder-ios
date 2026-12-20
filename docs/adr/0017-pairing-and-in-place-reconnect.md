# ADR 0017：设置配对反馈、按 ID 原地重连与前台常亮

## 状态

已接受（2026-12-18）。补充 ADR 0015 的配对反馈、关联提醒时序、按目标 ID 原地重连、自动重连竞态守卫及前台防自动锁屏规则；ADR 0015 历史决策正文不变，冲突处以本 ADR 与 `docs/DECISIONS.md` 为准。

## 背景

设置页重新配对此前以 fire-and-forget 方式触发连接并吞掉错误，用户难以分辨连接中与失败，也无法原地重试；配对成功后的新设备关联配置提醒还可能与配对 Sheet 竞争呈现。

参数页、准备页和多段全屏页在目标设备断连时缺少按目标 ID 的原地重连入口；无参 `connectGrinder()` 的 demo 特判可能误连默认机，自动重连弹层可能与全屏运行封面竞争，无记录完成终态可能被断连改写，`connect()`／`send()`／`start()` 的迟到 `await` 结果也可能覆盖取消、断连或研磨中的新状态。此外，用户在配对、设置或全屏研磨页停留观察时，系统自动锁屏会打断操作。

## 决定

1. **设置原 Sheet 配对反馈**：`GrinderPairingSheet` 复用 `pairOnboarding`，局部维护 `pairingDeviceID`、行内错误及异步任务。点击设备立即停扫描、显示“连接中”和进度指示，禁止重复点击及冲突操作（连接中禁止下滑关闭），直接 `await` 配对结果，不再 fire-and-forget 吞错。只有配对成功才关闭 Sheet；失败留在原 Sheet 显示蓝牙不可用或连接失败原因并恢复重试入口，不写全局 `connectionError`、不登记半成品设备，也不误用全局“发送失败”alert。
2. **延迟关联提醒**：`pairOnboarding` 增加默认关闭的延迟关联选项，首次向导默认行为不变。设置 Sheet 配对成功时先保存 `deferredAssociationOffer`，待 Sheet `onDismiss` 调用 `publishDeferredProfileAssociationOffer()` 后只发布一次；删除目标设备等清理路径同时使待发布提醒失效。
3. **统一按 ID 连接路径**：移除无参 `connectGrinder()` 的 demo 特判，设置、重连弹层和页内入口统一走 `connectGrinder(id:)`。demo 按 ID 创建并持有 `FakeTransport + DemoGrinderDevice`，多设备不得误连默认机或裸 `FakeTransport`。通过 `grinderID(for:)` 与统一的手动重连错误状态解析目标：普通参数页按 `profile.grinderId`，准备／多段页优先按当前 coordinator 所属设备，禁止退回“随便连一台”。
4. **三处页内原地重连**：`ConfigParamsView` 在目标已关联但未连接时显示页内重连、进度及行内失败原因，成功后只恢复发送按钮，不自动进入准备页或写参数，`.failure` 且没有 `pushedParameters` 时不重弹空准备页；`ReadyView` 断连时提供重连，保留参数快照与“重连后手动重新同步／继续下一段”提示，成功仍停留原页，只有用户点击现有 `ready.retry`／`multi.continue` 才继续；多段全屏复用同一 `ReadyView` 自动获得相同入口，运行封面显示时不让根视图重连 Sheet 在底层竞争呈现。重连本身绝不自动写参数或启动。
5. **会话与终态保留**：单段 `.starting/.grinding` 断连后清掉旧会话并回参数页；多段已完成快照、记录上下文及“已开始返回须确认放弃”保留；`.completedWithoutRecord` 终态不被断连或重连改写，只能由用户主动返回清理。
6. **自动重连弹层与忽略语义**：自动重连失败原因按设备进入 `reconnectErrors`，直接显示在重连弹层，不污染设置页全局 alert；多设备只有全部登记设备已连接才解除超时状态，部分成功不提前关弹层。30 秒窗口到期同时失效并清理 `connectionAttemptTransports` 与旧 `transports`；窗口到期、退后台或删除导致的取消降级日志，不再误报 `[ERROR] connectionFailed/RECONNECT failed`。“忽略”只取消本轮自动重连及在途 auto attempt，不写 `intentionalDisconnects`，页内手动入口与下次回前台的新一轮仍可用。
7. **迟到 `await` 守卫**：`connect()` 末尾迟到初始快照不得复活已断连状态；`send()` catch 不得用 actor 旧快照覆盖取消／断连；`start()` catch 在挂起后必须重查 phase、连接和真实状态，不得把已进入研磨的会话退回 `.readyToStart`。
8. **活动前台禁止系统自动锁屏**：在 App 最外层 `WindowGroup` 根视图监听 `scenePhase`（`initial: true`），通过小型 `IdleTimerLifecycle` 适配注入的 `@MainActor (Bool) -> Void`（生产仅转调 `UIApplication.shared.isIdleTimerDisabled`），仅 `.active` 传 `true`，`.inactive` 和 `.background` 传 `false`。覆盖首次安全提醒、初始化页、RootTabView、Onboarding 和 fullScreenCover；手动按电源键仍可正常锁屏，解锁回 App 后再次禁止自动锁屏；切到其他 App 或回桌面恢复系统原自动锁定行为。前台常亮不构成后台执行保证，多段全屏仍提示“研磨期间不要退出 App”；安全使用提醒先于 CoreBluetooth 初始化的约束保持不变。

## 后果

- 配对、重连与关联提醒的呈现顺序确定，失败可原地恢复，不再互相遮挡或污染全局错误。
- 页内重连只恢复目标设备的连接，参数写入与启动主权完全留给用户；迟到异步结果不能回退或复活状态。
- 前台常亮仅禁止系统自动锁定，不阻止手动锁屏，进入非活动／后台即恢复系统行为，也不承诺后台持续执行。
- 模型层与生命周期适配由单元测试覆盖，关键界面路径由 FakeTransport + XCUITest 覆盖；XCUITest 无法读取另一进程的 idle-timer 属性，前台常亮与真实 BLE 重连须按 Runbook 人工验收，未验收前不得宣称真机通过。
