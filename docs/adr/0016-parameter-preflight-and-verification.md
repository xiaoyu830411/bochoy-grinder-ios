# ADR 0016：参数发送前预读、有界最终校验与后续段双空闲闸门

## 状态

已接受（2026-12-18）。修订 ADR 0014 第 1、2、4 条及 ADR 0012 第 4、5 条中关于参数写入、回空闲后单次最终校验和后续段单轮 3 秒闸门的规则；ADR 0012 与 ADR 0014 的历史决策正文保留不变，冲突处以本 ADR 与 `docs/DECISIONS.md` 为准。不改变 BLE 协议编解码、启动联锁、手动启动与停止边界。

## 背景

重复发送与设备当前寄存器完全相同的参数时，旧流程仍无条件写入 `TF_ANGLE → BOOT_SIGN=5 → MT_RPM → XD_RPM` 并触发真实刀盘调整，带来不必要的机械转动与等待。

真机与模拟器联调同时暴露两类边界：其一，固件在刀盘调整回到 `SYS_STATE=0` 后，参数寄存器同步可能存在短暂竞态（例如伺服值晚一轮才到位），单次立即回读会把这种短暂不一致误判为最终失败；其二，若把读取失败或无法解码的字节兜底为 `0`，会把 transport 或 decode 错误误报为“实际值=0 的参数未到位”。此外，多段第 2 段起仅用一轮 3 秒等待加一次状态读取，在机械惯性与状态抖动下仍不够保守，且不能误伤无需等待的首段与单段。

## 决定

1. **发送前预读，一致则零写入**：`pushAllForAdjustment` 返回 `ParameterPushOutcome`（`.alreadyInPlace(GrinderSystemState)` 或 `.adjustmentStarted`）。在同一 `serial` 串行单元中先主动读取 `SYS_STATE`，只有刚刚读到已知 `0` 才顺序预读 `SERVO_ANGLE / MT_RPM / XD_RPM` 并严格解码。三项全部等于本次 App 快照时返回携带本次新鲜状态的 `.alreadyInPlace(state)`：不写 `TF_ANGLE`、`BOOT_SIGN=5`、`MT_RPM`、`XD_RPM`，不触发刀盘调整回调，不登记调整上下文。Coordinator 复查 generation、phase 和连接，并按 ADR 0018 的 `systemStateRevision` 规则采用主动读取或更新通知中的较新状态；已知空闲才直接进入 `.readyToStart`，显示“磨豆机参数已一致，无需重复调整”，仍只等待用户手动启动，绝不自动启动。旧缓存、旧主动读取或最终非空闲状态不得造成静默等待。
2. **真实不一致走完整四写**：任一预读值与本次快照真实不同，返回 `.adjustmentStarted`，不做部分写入优化，仍执行完整 `TF_ANGLE → BOOT_SIGN=5 → MT_RPM → XD_RPM`，保留真实刀盘调整与最终校验。
3. **预读失败的二次状态确认与零写入边界**：初始 `SYS_STATE` 读取失败、非空闲或未知时绝不写入。已确认初始已知 `0` 后，仅当预读发生 transport 或 decode 失败时，才在同一串行单元再次主动读取 `SYS_STATE`；复读仍为已知 `0` 才回退执行完整四写。复读非空闲、未知、读取失败或断连则抛错且零写入。
4. **回空闲后的约 3 秒有界最终校验**：真实刀盘调整回到 `SYS_STATE=0` 后，单轮 `verifyParameters` 在同一串行单元先主动读取 `SYS_STATE` 并确认为已知 `0`，再顺序读取三项参数并严格解码，彻底移除 `nil ?? 0` 兜底。Coordinator 立即执行首轮校验；仅当三项真实不一致（`notInPlace(expected:actual:)`）时，每约 300ms 重读一轮；三项全部一致立即就绪；约 3 秒窗口结束仍不一致才失败。使用注入的 `now/sleep`，以 0ms 起每 300ms、最多 11 轮兜底；校验为只读，不重写参数，也不使用硬杀在途 GATT 请求的 TaskGroup 3 秒超时。
5. **立即中止与超时边界**：每轮校验前及每次 `await`／`sleep` 后复查 generation、`.sending`、连接与已知空闲；非空闲、未知、断连、transport 或 decode 错误立即中止，不等待窗口结束。每轮主动校验状态与通知按 ADR 0018 的 `systemStateRevision` 新旧关系合并。单次 GATT 无响应仍由现有路由 5 秒超时归类为 transport，约 3 秒窗口不是砍断慢读的第二个传输超时。刀盘调整本身仍持续等待真实空闲，**没有固定 3 秒调整截止**；其 `SYS_STATE` 轮询的 transient transport 失败按 ADR 0018 连续计数，前两次继续、成功清零、连续第三次失败，未知、解码失败和真实断连立即结束。此窗口只属于回空闲后的最终参数校验，也不同于多段后续段的双 3 秒闸门。迟到一致结果不得覆盖取消、断连或新尝试。
6. **错误分类与诊断**：明确区分 `notInPlace(expected:actual:)`、`parameterTransportFailed(characteristic)` 与 `parameterDecodeFailed(characteristic)`。最终失败时只记录一条诊断，包含 `kind=mismatch/transport/decode`、特征、期望／实际值（transport／decode 不伪造实际值）及校验尝试数 `attempts`，避免每 300ms 刷屏环形日志。
7. **后续段连续双 3 秒空闲闸门**：多段 `currentStepIndex > 0` 时，连续执行两轮“等待完整 3 秒（`stepDelay`）→ 主动读取并确认 `SYS_STATE=0`”；第一轮通过后仍保持 `.waiting`，只更新本轮倒计时截止，不提前预读三项；第二轮通过后才 `markSynchronizingCurrentStep` 并进入第 1 条的预读／同步。首段、单段及其重试不增加等待，仍主动读到已知空闲后立即预读／同步。
8. **闸门中断、手动继续与不自动启动**：任一轮出现非空闲、未知、读取失败或断连，立即进入现有 `.awaitingContinuation`／手动重同步路径，零自动写入、无无限重试。用户手动继续后从第一轮重新开始完整两轮，不能只补剩余一轮；重复 idle 通知不增加 sleep、不重启计时。两轮结束也只准备下一段，绝不自动启动。

## 后果

- 参数已经一致时再次发送不再产生 BLE 写入或刀盘转动；只有真实差异才执行完整四写与调整。
- 固件寄存器晚一轮到位可在约 3 秒窗口内自动收敛，不再误报“参数未到位”；真实不一致、传输失败与坏字节在页面和诊断日志中可明确区分。
- 后续段准备增加一轮 3 秒确认，首段、单段及首段重试保持无额外等待；手动继续需重做完整两轮，机械与状态安全优先于速度。
- GrinderBLE 单元测试逐项断言操作序列与错误分类，Coordinator 注入时钟测试覆盖重读、立即中止、双闸门与迟到守卫，FakeTransport + XCUITest 覆盖关键界面路径。
- 本 ADR 不宣称真机验收通过；延迟寄存器到位、持续不一致诊断、双 3 秒中断恢复等仍须按 `docs/RUNBOOK-real-ble.md` 在真机逐项验收。
