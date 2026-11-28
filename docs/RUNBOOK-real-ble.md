# 真机 BLE 联调 Runbook（M1d）

目标：iPhone 17 Pro Max 运行 App（real 模式），通过真实 BLE 连接 Mac 上的
bochoy-grinder-emulator，完成扫描 → 连接 → 发送 → 启动 → 停止 → 自动建档全链路。

> iOS 模拟器没有 BLE，此流程必须用真机。Mac 与 iPhone 不能是同一台设备自广播自连。

## 1. 启动 Mac 模拟器

```bash
cd /Users/jonas/Projects/bochoy-grinder-emulator
bash Scripts/build.sh debug   # 首次或代码变更后
bash Scripts/run.sh           # 默认场景：BLE + CLI，广播 CRYSTAL-E57C
```

首次运行需在 macOS「系统设置 → 隐私与安全性 → 蓝牙」允许该终端/App 使用蓝牙。

## 2. 安装 App 到 iPhone

1. iPhone 用数据线连接 Mac，解锁并选择「信任」。
2. Xcode 打开 `BochoyGrinder.xcodeproj`（若刚 pull，先 `xcodegen generate`）。
3. Signing & Capabilities → Team 选择个人开发者账号（免费证书可调试，7 天需重签）。
4. 目标设备选 iPhone，Cmd+R 运行。
5. 首次启动真机 App：iPhone「设置 → 通用 → VPN与设备管理」信任开发者证书。
6. App 首次扫描会弹蓝牙权限，选「允许」。

真机构建默认 real 模式（`AppModel.Mode.default`），模拟器默认 demo 模式。

## 3. 验收步骤

| 步骤 | 操作 | 预期 |
| --- | --- | --- |
| 1 | 设置页点「扫描」 | 列表出现 CRYSTAL-E57C（含信号强度 dBm） |
| 2 | 点该设备行 | 状态变为「已连接」，模拟器 CLI 显示 central 接入与订阅 |
| 3 | 参数页修改研磨度/电机/下豆；需要存档时主动打钩 | 不显示 Dirty 标记；未打钩的编辑不会落库，发送仍使用当前编辑值 |
| 4 | 点「发送」 | 模拟器日志出现 TF_ANGLE×2（含 BOOT=5）、MT_RPM、FEED_RPM 写入与回读；App 弹准备页 |
| 5 | 滑动启动（VoiceOver 可激活等价按钮） | 模拟器 SYS_STATE=1；App 进入研磨会话页，圆环仅显示本机倒计时，归零不结束会话 |
| 6a | 等待模拟器自动结束 | SYS_STATE=0 → App 自动建档并弹快捷补录 |
| 6b | 或点「停止」 | BOOT=4 写入；记录带「手动停止」标记 |
| 7 | 在模拟器 CLI/Web 控制台直接触发物理启动（不经 App） | App 连接期间识别物理按钮研磨，结束后生成「待对账」记录 |

## 4. 排错

- 扫描无结果：确认模拟器在广播（CLI 有 advertising 日志）；iPhone 蓝牙已开；两设备靠近。
- 连接即失败：看模拟器日志是否收到连接；主服务校验失败会主动断开（协议 §2）。
- 发送失败「参数未到位」：回读不一致，保留模拟器日志对照 PROTOCOL §13 向量排查。
- 权限问题：iPhone「设置 → App → 菠菜研磨」确认蓝牙权限开启。

## 已知边界

- 前台意外断线按 1、2、4、8、16、30 秒封顶退避重连；手动断线不自动重连，退后台停止扫描，回前台恢复重连。
- 多台磨豆机可同时连接，每台有独立写队列；物理按钮记录保留实际设备名，不伪造配置关联。
- 饮品、豆子、配置和记录使用本地磁盘持久化，重启保留；无账号、服务器或云同步。
- 停止命令依赖有效蓝牙连接；断链时必须在磨豆机上停止，不得把 App 停止当作人身安全保障。
- 可在设置页导出本机诊断日志；只有用户主动选择分享目的地时才会离开 App。
