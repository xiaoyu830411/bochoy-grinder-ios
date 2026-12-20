# TestFlight 外部分发 Runbook（ADR 0008、0013–0019）

目标：从干净源码构建 `com.yanglinkui.bochoy.grinder`，完成真机验收、TestFlight 上传和外部 Beta App Review。当前公开链接已启用，人数上限按 ADR 0013 为 100；上限调整是独立且立即生效的群组级操作。

> 本文只使用占位符。不得把 `.p8`、Apple 密码、审核联系人手机号、实际公开链接或签名私钥写入仓库。所有 `asc` 调用均设置 `DO_NOT_TRACK=1`；网页会话只用于一次性初始化，后续优先使用公开 API。

## 1. 固定配置与前置条件

- App：中文“菠菜研磨”／英文“Bochoy Grinder”。
- Bundle ID：`com.yanglinkui.bochoy.grinder`。
- 版本：`BochoyGrinder/Info.plist` 是唯一版本来源；当前发布候选为 `1.0 (8)`，TestFlight Beta 标识为 `1.0-beta.1`。原 Build 5 已 Processing 成功但从“CRYSTAL 用户测试”移除；Build 6 包含 ADR 0014 同步修正，Build 7 进一步明确左滑编辑只保存、直接打开发送的入口分工。Build 8 包含 ADR 0015–0019（按需连接与命令事务恢复）、2026-12-20 真机排障修复（servoAngle ±1 容差、建连两次尝试、「重试连接」入口、扫描 raw 诊断）与 23 个缺失本地化条目补全；RUNBOOK-real-ble.md 第 34–36 项已于 2026-12-20 真机 E310 验收通过，其余旧验收项状态不变。Build 8 已于 2026-12-20 上传（Processing VALID）、加入既有外部群组“CRYSTAL 用户测试”并提交 Beta 审核（WAITING_FOR_REVIEW），未发送额外 tester 通知、未改动公开链接。
- App Store Connect：主要语言 `zh-Hans`，SKU `bochoy-grinder-ios-001`，完全访问权限。
- 外部群组：“CRYSTAL 用户测试”；Open to Anyone 已启用，当前上限 100。人数上限调整须单独确认生效时机，因为它也会立即影响当前旧构建。
- Team：`XR8GH765LP`；Xcode 自动签名。临时 Admin Key 不得用于证书或描述文件。
- 工具：XcodeGen、Xcode 26+、`asc` 7.9+。构建产物放 `.build/testflight/`，该目录已被 Git 忽略。

一次性初始化前：

```bash
export DO_NOT_TRACK=1
asc web auth status
asc web agreements status
asc web business dsa status
```

许可协议必须有效。当前只分发 TestFlight、不上架欧盟 App Store，按 ADR 0008 由 Account Holder 或 Admin 在 App Store Connect 官方页面申报非交易者；不要由自动化代替本人作法律声明。未来上架欧盟前重新评估。

## 2. 一次性创建密钥与 Bundle ID

以下命令中的 Key ID、Issuer ID 和文件路径只保留在本机，不复制进文档或 Git：

```bash
asc web api-keys create --name "bochoy-bootstrap-admin" \
  --role ADMIN --output-dir ~/.asc/keys
asc web api-keys create --name "bochoy-app-manager" \
  --role APP_MANAGER --output-dir ~/.asc/keys

asc auth login --name bochoy-bootstrap-admin \
  --key-id <ADMIN_KEY_ID> --issuer-id <ISSUER_ID> \
  --private-key ~/.asc/keys/AuthKey_<ADMIN_KEY_ID>.p8 --network
asc auth login --name bochoy-app-manager \
  --key-id <APP_MANAGER_KEY_ID> --issuer-id <ISSUER_ID> \
  --private-key ~/.asc/keys/AuthKey_<APP_MANAGER_KEY_ID>.p8 --network
```

注册并读回 Explicit iOS Bundle ID；先 list 避免重复创建：

```bash
asc --profile bochoy-bootstrap-admin bundle-ids list
asc --profile bochoy-bootstrap-admin bundle-ids create \
  --identifier com.yanglinkui.bochoy.grinder \
  --name "Bochoy Grinder" --platform IOS
asc --profile bochoy-bootstrap-admin bundle-ids list
```

如果目标 ID 已存在，先确认归属；与本流程完全匹配才复用，其他冲突停止并询问。BLE 后台模式在 Info.plist 声明，不额外注册 Associated Domains 等能力。

确认 Bundle ID 后立即撤销 Admin，并移除其本地凭证：

```bash
asc web api-keys revoke --key-id <ADMIN_KEY_ID> --type team --confirm
asc auth logout --name bochoy-bootstrap-admin --confirm
# 只删除本次创建的已撤销 Admin .p8；路径必须先核对。
rm -i ~/.asc/keys/AuthKey_<ADMIN_KEY_ID>.p8
```

App Manager `.p8` 在 Keychain 验证成功后也可删除，长期凭证保留在系统 Keychain。所有后续命令显式使用 `--profile bochoy-app-manager`。

## 3. 配置与完整自动化验证

修改 `project.yml` 或新增文件后重新生成工程，不直接编辑被 Git 忽略的 `.xcodeproj`：

```bash
xcodegen generate
swift test --package-path Packages/GrinderBLE
xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:BochoyGrinderTests
xcodebuild test -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:BochoyGrinderUITests
```

- 发布配置测试位于 `BochoyGrinderTests/ReleaseConfigurationTests.swift`，覆盖正式 Bundle ID、当前版本与 Build、出口合规、隐私清单，以及手写 Info.plist 下必须显式保留的 `UILaunchScreen`／`UIApplicationSceneManifest`。App target 使用 `INFOPLIST_FILE` 和 `GENERATE_INFOPLIST_FILE = NO`；不要只添加 `INFOPLIST_FILE` 而继续保持自动生成，否则 Xcode 会忽略手写 plist。
- UI 测试必须完整执行；自动化环境有单次命令时限时按类／用例分批，不得删减范围。
- XCUITest 必须独占目标模拟器。开始前检查其他项目的 `xcodebuild`／XCTRunner；不得强杀其他会话的进程，先协调独占窗口。失败日志若出现其他 App 的 Bundle ID、App 被切到后台或点击坐标落到其他 App，先将该轮标记为环境无效，不得算作产品回归或通过结果。
- 校验 `PrivacyInfo.xcprivacy`、`Info.plist`、本地化 JSON 和 `git diff --check`。

后续上传需要递增 Build：先在发布配置测试中加入新 Build 的期望并看到断言失败，再修改 `Info.plist` 的 `CFBundleVersion` 使其通过。Apple 不接受同一 App 版本下重复 Build 号。

## 4. 新 Bundle ID 真机验收

使用已授权 iPhone 和 Mac `bochoy-grinder-emulator`。此轮只授权一次新包安装；额外安装需重新询问。设备需连接、解锁并信任，Xcode 必须能用团队自动签名。

```bash
cd /Users/jonas/Projects/bochoy-grinder-emulator
bash Scripts/build.sh debug
bash Scripts/run.sh
```

另开终端：

```bash
cd /Users/jonas/Projects/bochoy-grinder-ios
xcodebuild -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -configuration Debug -destination 'platform=iOS,id=<COREDEVICE_ID>' \
  -derivedDataPath .build/testflight/DerivedData \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device <COREDEVICE_ID> \
  .build/testflight/DerivedData/Build/Products/Debug-iphoneos/BochoyGrinder.app
xcrun devicectl device process launch --device <COREDEVICE_ID> \
  com.yanglinkui.bochoy.grinder
```

验收并保留模拟器 JSONL 日志：

1. 新 App 空数据首次启动、real 模式、无示例饮品／配置；旧 `local.bocai.grinder` 及其数据不变。两者名称和图标相同，不要误开旧包。
2. 首次安全提醒先于首次配对和蓝牙权限；确认前无扫描或蓝牙系统授权，点击确认后才进入配对。既有升级用户缺少当前版本确认记录时同样看一次。
3. 蓝牙权限、首次配对、连接和 `SYS_STATE` 主动读取。
4. 发送前参数预读（全部一致零写入，任一不同完整四写）、刀盘调整状态分类、通知与 300ms 主动状态读取兜底、真实空闲后的有界三项最终校验、App 启动／停止和 App 会话建档；慢速调整期间不得显示“磨豆机正在忙”，启动写失败关闭提示后不得误报“磨豆中”且可重试。
5. “禁止 App 启停磨豆机”提示、物理运行不自动建档。
6. 设置内中英文即时切换与设置中重看安全内容；系统权限弹窗和桌面名称不随 App 内语言设置改变。
7. 空闲零连接与按需建连：冷启动、回前台、普通页面与空闲断连不自动连接、不弹重连窗口；未连接时发送／启动／停止由该次操作按需建连（共享在途建连、单次尝试最多 10 秒且首次失败隔约 3 秒自动再试一次），设置页手动「重试／断开」保留；配对重试使用新 Transport，同一设备不重复并发连接；未实际执行的项目明确标为未验收。
8. 全局唯一默认设备、新配置捕获默认、结构编辑改机及未关联配置禁止发送；新设备提醒只处理未关联配置。
9. 删除确认、不转移／批量转移、默认设备衔接、使用中禁止删除及删除不写 STOP；历史记录设备名快照保留。新增项目逐项实跑前保持未验收。
10. **未验收**：设置页原 Sheet 重新配对显示“连接中”并禁止重复操作，失败原地提示可重试、成功自动关闭；新设备关联配置提醒在 Sheet 关闭后才出现一次。
11. **未验收**：断连后从参数页发送、准备页恢复入口与多段全屏继续均按需建连，成功不自动写参数、不进入准备页或启动；准备页按恢复模型分流（确定未写→重试发送、结果未确认→只读「重新检查」、真实不一致→「重新同步」），入口不因未连接禁用；多段快照、返回确认与无记录完成终态保留，全屏封面期间无底层重连弹层竞争。
12. **未验收**：参数一致时零写入直接就绪，任一不同执行完整四写与刀盘调整；回空闲后约 3 秒只读最终校验容忍晚一轮到位的寄存器，日志区分 `mismatch`／`transport`／`decode`；后续段连续双 3 秒主动确认空闲后才同步，首段与单段不等待；活动前台禁止自动锁屏且手动电源键锁屏、后台恢复不受影响。
13. **未验收**：真实 E310 重复同特征 GATT 请求并执行 600→70 慢速调整，旧定时器不误杀新请求，未按机身启动时同一轮调整不误报“磨豆中”；调磨轮询前两次瞬时失败可恢复、成功清零、连续第三次显示失败原因与只读「重新检查」入口，断连后换连接继续只读等待，启动仍隐藏；新鲜 idle 不被旧缓存卡死，更新通知不被旧主动读取覆盖；servo 回读 expected±1 内直接就绪（2026-12-20 起工厂确认的量化抖动容差），超出 ±1 或 motor/feed 任一不相等继续严格失败并保留 `kind=mismatch` 诊断。
14. **未验收**（ADR 0019）：写结果未知绝不自动重放、恢复只读且绝不自动启动／停止；停止事务读到已知空闲零写不标手动停止；启动未见 SYS1 直接新鲜 SYS0 不建档并提示「启动结果未确认」；已确认会话断连保留全屏与原 `startedAt`、以恢复确认时间作 `endedAt`、连续三次无法确认显示「会话状态确认失败」与只读「重新检查」；多段段间与确定未写预检断连自动重做双 3 秒闸门、写结果未知不重发；回前台只恢复已存在的只读结果检查、不重放任何写；transport／decode／断连的三次完整检查与「重新检查」／「重新同步」入口分流。

这只是 iPhone + Mac 模拟器 BLE 验收，不等于真实磨豆机机械验收。若自动签名要求 Xcode 账号，由账号本人在 Xcode Settings → Accounts 完成；不得改用 Admin API Key 创建证书。

## 5. 本地提交与 App 记录

真机验收后提交一次 release candidate，归档只能来自干净提交；不合并、不推送。

```bash
git status --short --branch
git diff --check
```

创建 App 记录前先检查 DSA 提示；需要时由用户在官方页面完成非交易者声明：

```bash
asc web apps create --name "菠菜研磨" \
  --bundle-id com.yanglinkui.bochoy.grinder \
  --sku bochoy-grinder-ios-001 --primary-locale zh-Hans \
  --platform IOS --version 0.1 --access full \
  --auto-rename=false --if-exists fail
asc --profile bochoy-app-manager apps list \
  --bundle-id com.yanglinkui.bochoy.grinder
```

- `--auto-rename=false` 和 `--version 0.1` 必须显式传入，避免 CLI 默认改名或使用 `1.0`。
- 名称、Bundle ID、SKU 或权限冲突均停止询问，不自动换名、不临时提高 Admin 权限。
- 记录返回的 `APP_ID` 仅用于本机环境变量，不写入仓库。

App 记录及所有网页操作确认成功后，最后清理本账号网页凭证：

```bash
asc web auth logout --apple-id <APPLE_ACCOUNT_EMAIL> --forget-password --confirm
```

不要使用 `--all`。清理后任何网页操作重试都可能要求用户重新进行 2FA。

## 6. 归档、导出和上传

```bash
xcodebuild -project BochoyGrinder.xcodeproj -scheme BochoyGrinder \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath .build/testflight/DerivedData \
  -archivePath .build/testflight/BochoyGrinder.xcarchive \
  -allowProvisioningUpdates archive

asc xcode export-options generate \
  --archive-path .build/testflight/BochoyGrinder.xcarchive \
  --method app-store-connect --signing-style automatic \
  --team-id XR8GH765LP --output-path .build/testflight/ExportOptions.plist

xcodebuild -exportArchive \
  -archivePath .build/testflight/BochoyGrinder.xcarchive \
  -exportPath .build/testflight/export \
  -exportOptionsPlist .build/testflight/ExportOptions.plist \
  -allowProvisioningUpdates

asc --profile bochoy-app-manager ipa-info --ipa .build/testflight/export/BochoyGrinder.ipa
asc --profile bochoy-app-manager xcode validate \
  --ipa .build/testflight/export/BochoyGrinder.ipa
asc --profile bochoy-app-manager publish testflight --app <APP_ID> \
  --ipa .build/testflight/export/BochoyGrinder.ipa --upload-only --wait
```

检查 IPA：Bundle ID、版本与 Build 必须和 `Info.plist` 一致，并检查图标、`PrivacyInfo.xcprivacy`、`ITSAppUsesNonExemptEncryption = false` 和签名。等待 processing 完成，通过 `asc builds list/info` 取得 `BUILD_ID`；未处理成功不得提交审核。

## 7. 中文测试资料与英文审核备注

Beta App Description 应包含：CRYSTAL BLE 配对、饮品／豆子／配置和研磨记录、本机数据、iOS 17+、真实磨豆机要求、卸载删除本机数据、构建 90 天过期。反馈邮箱使用项目所有者确认的 Apple Developer 账号邮箱。

```bash
asc --profile bochoy-app-manager testflight app-localizations create \
  --app <APP_ID> --locale zh-Hans \
  --description @file:.build/testflight/beta-description.zh-Hans.txt \
  --feedback-email @env:ASC_FEEDBACK_EMAIL

asc --profile bochoy-app-manager builds test-notes create \
  --build-id <BUILD_ID> --locale zh-Hans \
  --whats-new @file:.build/testflight/what-to-test.zh-Hans.txt
```

What to Test 覆盖：首次安全提醒（确认前无蓝牙权限或扫描）、首次配对与设置页原 Sheet 重新配对（连接中禁重复、失败原地重试、成功自动关闭且关联提醒在 Sheet 关闭后出现）、全局默认磨豆机、新配置自动关联与结构编辑改机、未关联配置禁止发送、新设备批量关联提醒、删除磨豆机的配置转移／解除关联与默认衔接、左滑编辑底部保存与直接打开发送的分工、空闲零连接与按需建连（冷启动／回前台不自动连接、无重连弹层，未连接可发送／启动、由操作按需建连且显示「正在连接并检查」，设置页手动重试／断开保留）、断连后恢复入口按模型分流（确定未写→重试发送、结果未确认→只读「重新检查」、真实不一致→「重新同步」，不因未连接禁用、保留快照与无记录完成终态）、发送前预读一致零写入直接就绪与不一致完整四写、刀盘调整无固定时长截止、取消调整不误报机身研磨、调磨轮询瞬时失败连续三次才结束且成功清零、断连换连接继续只读等待、失败原因以只读「重新检查」入口呈现且不被运行状态吞掉、真实空闲后约 3 秒有界只读最终参数校验（仅真实不一致每约 300ms 重读、最多 11 轮，transport／decode／断连进三次完整检查，日志区分 `mismatch`／`transport`／`decode`）、同特征 GATT 请求独立身份与定时器（旧定时器不得误杀新请求）、单次 GATT 请求 5 秒无响应超时与约 3 秒最终校验窗口的区别、首段与单段立即预读／同步不等待、多段后续段连续双 3 秒等待并主动确认空闲后才同步（段间与确定未写预检断连自动重做两轮，运行或未知中断后手动继续重做两轮）、写结果未知不自动重放且恢复只读、停止读到已知空闲零写、启动未见 SYS1 不建档、会话断连保留原 `startedAt` 并以恢复确认时间收尾、三次失败保留全屏与「会话状态确认失败」、回前台只恢复只读检查不重放写、App 启停与建档、禁止 App 启停、物理运行不建档、活动前台禁止系统自动锁屏（手动电源键可锁屏、切后台或他 App 恢复）、设置内中英文切换与安全内容重看，豆子详情研磨配置卡片、新增豆子随机颜色与默认豆袋图无灰条（0.8.5 起），以及 TestFlight 截图／崩溃反馈。

审核备注使用英文：无账号、无服务器、无 demo account；完整功能需要 CRYSTAL 硬件；列出首次 Safe Use 提醒→配对→同步→启停步骤；解释 `bluetooth-central` 只用于活跃研磨状态通知，相机照片只留本机。首次不提交视频，Apple 要求时另行取得授权。

```bash
asc --profile bochoy-app-manager testflight review view --app <APP_ID>
asc --profile bochoy-app-manager testflight review edit --id <DETAIL_ID> \
  --contact-first-name <FIRST_NAME> --contact-last-name <LAST_NAME> \
  --contact-email @env:ASC_FEEDBACK_EMAIL --contact-phone @env:ASC_REVIEW_PHONE \
  --demo-account-required false \
  --notes @file:.build/testflight/review-notes.en.txt
```

手机号通过本机安全输入放进环境变量，不写入文件、命令历史或 Git；输出不得公开粘贴。`demoAccountRequired` 必须为 false。

## 8. 外部群组、审核和公开链接

先创建不开放链接的外部群组：

```bash
asc --profile bochoy-app-manager testflight groups list --app <APP_ID>
asc --profile bochoy-app-manager testflight groups create \
  --app <APP_ID> --name "CRYSTAL 用户测试" --feedback-enabled

asc --profile bochoy-app-manager builds add-groups \
  --build-id <BUILD_ID> --group <GROUP_ID>
asc --profile bochoy-app-manager testflight review submit \
  --build-id <BUILD_ID> --confirm
```

不发送额外 tester notification。只读跟踪状态：

```bash
asc --profile bochoy-app-manager testflight review submissions list --build-id <BUILD_ID>
asc --profile bochoy-app-manager testflight distribution view --build-id <BUILD_ID>
```

审核拒绝或需要补充材料时停止。当前公开链接已经启用；本轮按 ADR 0013 单独确认**立即**把上限调整为 100，因此旧构建也立即获得更大容量，不等待新版审核：

```bash
asc --profile bochoy-app-manager testflight groups edit --id <GROUP_ID> \
  --public-link-limit-enabled --public-link-limit 100
asc --profile bochoy-app-manager testflight groups list \
  --app <APP_ID> --id <GROUP_ID> \
  --fields name,isInternalGroup,publicLinkEnabled,publicLinkLimitEnabled,publicLinkLimit
asc --profile bochoy-app-manager testflight groups recruitment view --group-id <GROUP_ID>
```

确认无招募筛选条件、构建可用和人数上限后，只把实际链接交给项目所有者私下分享；链接不写入本文或 Git。

## 9. 排错与恢复

- **重试**：先 list/read 已存在资源，避免重复创建 App、群组或审核提交。Apple App ID／App 记录不得自动删除。
- **上传校验失败**：修复后按 TDD 递增 Build，再归档上传；不能重用旧 Build 号。
- **审核拒绝**：读取 submission 详情。元数据修正可不换 Build；产品代码修改、视频上传或新增公开发布必须另行授权。
- **链接需要关闭**：`asc --profile bochoy-app-manager testflight groups edit --id <GROUP_ID> --public-link-enabled=false`。已启用链接的停用需项目所有者授权。
- **网页会话已清理**：需要新建 App、创建／撤销 Key 等网页操作时，由用户重新 `asc web auth login` 和 2FA；普通上传和状态查询不需要网页会话。
- **90 天过期**：递增 Build 并上传新包，测试员通过 TestFlight 更新。

## 已知边界

- 新旧 App 不共享容器，不做数据迁移；旧 App 不得为“清理同名图标”而擅自删除。
- 公开链接测试员匿名，当前上限按 ADR 0013 为 100 人；链接只私下分享，不公开发布。
- 本 Runbook 不涉及正式 App Store 上架、App 隐私营养标签、欧盟交易者联系方式公开或 App Store 审核提交。
