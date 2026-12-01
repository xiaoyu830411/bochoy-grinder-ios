# ADR 0008：正式 Bundle ID 与 TestFlight 外部分发

## 状态

已接受（2026-12-01）。

## 背景

首个对外测试版本需要分发给真实 CRYSTAL 磨豆机用户。开发阶段使用的 `local.bocai.grinder` 不适合作为长期公开标识；同时需要明确新旧 App 数据、外部测试范围、隐私与出口合规、Apple 后台权限和发布验收边界。本轮只开启 TestFlight，不提交正式 App Store 上架。

## 决定

1. **正式身份**：iOS App、单元测试和 UI 测试 Bundle ID 分别为 `com.yanglinkui.bochoy.grinder`、`com.yanglinkui.bochoy.grinder.tests`、`com.yanglinkui.bochoy.grinder.uitests`。普通 Explicit App ID 注册不需要域名所有权验证。中文名“菠菜研磨”、英文名“Bochoy Grinder”、图标和 `0.1 (1)` 版本保持不变。
2. **新旧数据隔离**：更换 Bundle ID 后按全新 App 处理，不迁移旧开发版的配对、豆子、饮品、配置或研磨记录；旧 App 保留，新旧可共存。App Store Connect 新建记录使用简体中文为主要语言、SKU `bochoy-grinder-ios-001` 和完全访问权限。
3. **外部测试范围**：只进行 TestFlight 外部测试。群组名为“CRYSTAL 用户测试”，首个构建通过 Beta App Review 后启用 Open to Anyone 公开链接，不设招募筛选条件，上限 50 人。链接只交给项目所有者私下分享，不由工具公开发布；不发送额外测试员通知。
4. **测试资料**：测试员说明和 What to Test 使用中文，Apple 审核备注使用英文。测试要求 iPhone、iOS 17+ 和真实 CRYSTAL 磨豆机。使用 TestFlight 自带反馈与项目所有者的 Apple Developer 账号邮箱，不接入第三方统计、客服或崩溃分析服务。构建 90 天后过期。
5. **隐私与出口合规**：隐私清单声明不追踪、无收集数据类型，UserDefaults required-reason API 只使用 `CA92.1`。当前无网络、自定义加密或第三方加密库，`ITSAppUsesNonExemptEncryption` 为 `NO`，含义是不使用非豁免加密，而不是否认系统加密。
6. **后台权限最小化**：`asc` 网页会话只用于初始密钥和 App 记录创建。临时 Admin Key 只注册 Bundle ID，成功后立即撤销；长期 App Manager Key 用于上传、TestFlight 和审核管理，保存在 macOS Keychain。签名继续使用 Xcode 自动签名，Admin Key 不创建证书或描述文件。初始流程结束后清理网页会话和已保存密码，任何密钥、手机号或实际公开链接均不进入仓库。
7. **审核与 DSA**：首次只提交英文审核说明，不主动上传视频；Apple 要求视频时另行授权。当前仅 TestFlight、无欧盟 App Store 分发，按 Apple 指引由 Account Holder 或 Admin 申报非交易者；未来在欧盟 App Store 上架前必须重新评估交易者状态及公开联系信息要求。
8. **发布验收**：所有配置行为按 TDD 红绿循环落地，完整自动化测试通过后，使用新 Bundle ID 在授权 iPhone 与 Mac BLE 模拟器上验收。模拟器结果不得冒充真实磨豆机机械验收。归档来自当前功能分支的一次干净本地提交；不合并 main、不配置远程、不推送。
9. **发布代码边界**：本轮不额外剥离 demo、Fake Transport 或 UI 测试代码，但必须验证真机正常启动为 real 模式、无示例数据。公开链接只在审核通过后启用；审核拒绝、资源冲突、签名问题或需要新增材料时停止并报告，不自动扩大修复范围。

## 后果

- 新 Bundle ID 对应新的 App Store Connect App，不能作为旧开发标识的同一 App 更新；旧数据不会因安装新包而自动迁移。
- 公开链接测试员对项目所有者匿名；链接可停用，人数上限可调整。首个外部构建需要 Beta App Review，处理和审核时间没有保证。
- App Manager 权限足以维持后续上传和 TestFlight 管理；创建新的开发者资源或处理账号级合规仍可能需要重新进行网页登录或人工操作。
- 真实磨豆机用户将承担首版硬件验证范围；未在发布前实际执行的机械或 30 秒断连项目必须明确标记，不得沿用旧构建的验收结论。
