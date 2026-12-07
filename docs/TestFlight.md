# Cairnet TestFlight 交付说明

- App Store / TestFlight 名称：`Cairnet VPN`
- 手机桌面显示名（`CFBundleDisplayName`）：`Cairnet`
- Bundle ID：`com.fjck375b5k.sfibox`
- 版本：`1.0.0 (16)`
- Team：`FJCK375B5K`
- 最低系统：主 App 与全部 extension 统一为 iOS 16.0
- 当前 archive：`build/m4/Cairnet.xcarchive`
- 当前 App Store IPA：`build/m4/export/appstore/Cairnet.ipa`
- App Store IPA SHA-256：`af5fe5e759c84f036ac4aaaab900f083a85bf62517edbb94bdd382947eb24ace`

当前状态：App Store Connect app record 已创建（`Cairnet VPN`）；archive 和 App Store IPA 已生成并签名；**尚未上传**。`1.0.0 (16)` 包含语言切换（11 种语言）和订阅二维码分享/扫码，并保留 ASC 90362/90360 修复；development IPA 已安装/启动到 Duo 和 iPhone 13 Pro Max，`devicectl` 确认 `Cairnet 1.0.0 (16)`（见 `evidence/m4/language-switch/install-both.txt`）。本文只记录交付步骤和命令模板。

## 1. 版本与签名确认

Archive 内的 app：

```bash
APP=build/m4/Cairnet.xcarchive/Products/Applications/sing-box.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"
codesign -dvvv "$APP"
```

预期：

- `CFBundleDisplayName = Cairnet`（短名，手机桌面显示）
- `CFBundleShortVersionString = 1.0.0`
- `CFBundleVersion = 16`
- `CFBundleIdentifier = com.fjck375b5k.sfibox`
- archive 使用开发签名是正常的；导出 App Store IPA 时会重新签成 `Apple Distribution`。

App Store IPA：

```bash
shasum -a 256 build/m4/export/appstore/Cairnet.ipa
codesign -dvv build/m4/export/appstore/Cairnet.ipa
codesign -d --entitlements :- build/m4/export/appstore/Cairnet.ipa
```

预期：

- 签名：`Apple Distribution: Zhuangxie Yu (FJCK375B5K)`
- `beta-reports-active = true`
- `get-task-allow = false`
- `application-identifier = FJCK375B5K.com.fjck375b5k.sfibox`
- 主 App 与全部 extension 的版本都是 `1.0.0 (16)`

## 2. App Store Connect app record

上传前必须已经在 App Store Connect 创建 app record。当前已创建：`Cairnet VPN`。

建议字段：

| 字段 | 值 |
| --- | --- |
| Platform | iOS |
| Name | `Cairnet VPN`（App Store Connect 的 app record 名称，已创建） |
| Primary Language | 简体中文（或 English） |
| Bundle ID | `com.fjck375b5k.sfibox`（必须完全一致） |
| SKU | 任意唯一值，例如 `cairnet-ios-001`；不可见，不可重复 |
| Category | Utilities（主），Productivity（可选副） |
| Price | Free |
| Availability | 按你的测试地区选择 |
| User Access | Full Access（或至少 App Manager） |

注意：

- App Store 名称全局唯一；Bundle ID 不能改，否则 archive/IPA 和 provisioning profile 都要重做。
- App Store Connect 的 app record 名称是 `Cairnet VPN`；手机桌面显示名是 `CFBundleDisplayName = Cairnet`。两者不是同一个字段，不要写成两边都叫 `Cairnet VPN`。
- app record 创建后，Xcode 上传时才能按 Bundle ID 找到目标 App。
- TestFlight 可以先使用个人开发者账号；正式 App Store 的 VPN 类 App 有 5.4 组织账号要求，见 `docs/AppStore.md`。不要因为 TestFlight 能上传就假设 App Store 一定能过。

## 3. 上传 App Store IPA

### 3.1 上传前确认：ASC 90362 与最低系统

`1.0.0 (11)` 的 ASC `--validate-app` 报：

```text
Invalid Info.plist value: NSExtensionActivationRule in
PlugIns/ActionExtension.appex is invalid.
```

原因：`ActionExtension/Info.plist` 声明 `com.apple.ui-services`，却带了
Share 扩展的 `NSExtensionActivationRule = FALSEPREDICATE`。

中间版本尝试删除整个 `NSExtensionAttributes`，又触发 ASC 90360：这个 key
本身是 Action extension 必需的。

`1.0.0 (14)` 采用最终方案：把 `ActionExtension` 从主 App 的
`Embed Foundation Extensions` 和依赖中移除。`ActionExtension` target 仍保留
在工程里，但不再嵌入 App；它原本的 `FALSEPREDICATE` 就表示永远不显示，实际
分享入口由 `ShareExtension` 承担。

最终 archive/IPA 只包含 5 个扩展：

1. `IntentsExtension.appex`
2. `Extension.appex`
3. `FileProviderExtension.appex`
4. `ShareExtension.appex`
5. `WidgetExtension.appex`

`ActionExtension.appex` 不在 App bundle 内；`ShareExtension` 仍正常嵌入。
`ActionExtension/Info.plist` 保留合法的空 `NSExtensionAttributes`，避免 target
自身出现 90360，但它不参与 App 分发。

最低系统保持统一：

| Bundle | MinimumOSVersion |
| --- | --- |
| 主 App | 16.0 |
| Extension（Network Extension） | 16.0 |
| IntentsExtension | 16.0 |
| FileProviderExtension | 16.0 |
| ShareExtension | 16.0 |
| WidgetExtension | 16.0 |

Widget 的 `ServiceToggleControl` 是 iOS 18 的 Control Widget，已加
`@available(iOS 18.0, *)`，只在 iOS 18+ 暴露；Widget target 本身降到 16.0。
代价是不再支持 iOS 15，保留 iOS 16/17 的主 App 和其他扩展。

本地 Xcode archive/export 不会做 ASC 的 activation-rule 校验；本版本用
`plutil`、archive/IPA 检查确认 archive/IPA 中不存在 `ActionExtension.appex`，
只剩 5 个扩展。正式 `altool` 校验由发布 session 执行。

### 方式 A：Xcode Organizer（推荐手动操作）

1. Xcode → Window → Organizer → Archives。
2. 选择 `Cairnet` 的 `1.0.0 (16)` archive（`build/m4/Cairnet.xcarchive`）。
3. Distribute App → App Store Connect → Upload。
4. Team 选择 `FJCK375B5K`，确认版本 `1.0.0 (16)`。
5. 保持 `Manage Version and Build Number` 关闭，确认上传符号。
6. Upload；等待 App Store Connect 处理完成（通常几分钟到几十分钟）。

### 方式 B：App Store Connect API Key + altool

在 App Store Connect → Users and Access → Integrations → App Store Connect API 创建 Key：

- 角色：App Manager（或更高）
- 下载 `.p8`，只能下载一次
- 记录 Key ID 和 Issuer ID
- 不要把 `.p8`、Key ID、Issuer ID 提交到仓库

验证和上传模板（**不要在本阶段执行**）：

```bash
export ASC_KEY_ID="<KEY_ID>"
export ASC_ISSUER_ID="<ISSUER_ID>"
export IPA="build/m4/export/appstore/Cairnet.ipa"

xcrun altool --validate-app \
  --type ios \
  --file "$IPA" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID"

xcrun altool --upload-app \
  --type ios \
  --file "$IPA" \
  --apiKey "$ASC_KEY_ID" \
  --apiIssuer "$ASC_ISSUER_ID"
```

如果 Xcode 27 的 `altool` 不可用或被弃用，使用 Transporter App：打开 → 添加 `Cairnet.ipa` → Deliver。Xcode Organizer 仍然是最直接的方式。

上传成功后，在 App Store Connect → TestFlight 等待构建状态从 Processing 变为 Ready to Submit / Ready to Test。首次处理可能要求填写出口合规信息。

## 4. 内部测试 vs 外部测试

Apple 的限额可能调整，操作前以 App Store Connect 当前页面为准。

### 内部测试（Internal Testing）

- 最多 100 名团队成员。
- 测试员必须是 App Store Connect 团队用户，并拥有合适角色（Admin / App Manager / Developer 等）。
- 通常无需 Beta App Review；构建处理完成后即可分配给内部群组。
- 适合先给朋友/同事小范围验证。
- 仍然受出口合规、构建处理、90 天有效期等限制。

### 外部测试（External Testing）

- 最多 10,000 名测试员。
- 可以使用公开链接（Public Link）邀请，不要求对方是团队成员。
- 首个外部构建通常需要 Beta App Review；后续构建在重大变更时也可能再次审核。
- 外部构建 90 天后过期；过期前需要上传新构建。
- 需要填写测试信息、反馈邮箱、隐私政策 URL 等。
- Beta App Review 被拒时，TestFlight 外部测试无法开始；内部测试通常不受影响。

## 5. 测试群组配置（用户手动操作）

### 内部群组

1. App Store Connect → Apps → Cairnet VPN → TestFlight。
2. Internal Testing → 新建群组，例如 `Friends`。
3. 添加团队成员为测试员；确认他们有 App Store Connect 访问权限。
4. 选择构建 `1.0.0 (16)`，分配給群组。
5. 填写 Test Information：
   - Beta App Description：一句话说明 Cairnet 是订阅代理客户端。
   - Feedback Email：你的测试反馈邮箱。
   - Contact Information：联系人姓名/邮箱。
   - Privacy Policy URL：正式隐私政策地址（外部测试必填）。
   - Marketing URL：可选。
6. 保存后，测试员会收到 TestFlight 邀请；在 TestFlight App 中接受并安装 Cairnet。

### 外部群组

1. TestFlight → External Testing → 新建群组，例如 `Friends External`。
2. 分配构建 `1.0.0 (16)`。
3. 填写 “What to Test”：例如“导入订阅 URL、连接、节点切换、外网自检、订阅二维码、语言切换（含 RTL）、诊断导出”。
4. 填写 Beta App Description、反馈邮箱、隐私政策 URL。
5. 提交 Beta App Review；通过后添加测试员邮箱或启用 Public Link。
6. 测试员安装 TestFlight，接受邀请，安装 Cairnet。

### 构建合规

首次上传后 TestFlight 可能显示 **Missing Compliance**：

- 当前 `Info.plist` 设置 `ITSAppUsesNonExemptEncryption = NO`。
- 在 App Store Connect 回答出口合规问题时，选择“仅使用豁免加密/标准加密”等对应选项。
- 如果 Apple 要求进一步说明，准备好解释：App 使用标准 TLS/HTTPS 和用户配置的代理协议，不实现自定义非豁免加密。
- 正式 App Store 前仍需按 `docs/AppStore.md` 复核出口合规。

## 6. 常见上传/审核错误

### `No app record found` / `Bundle ID not found`

先创建第 2 节的 app record，确认 Bundle ID 完全一致。

### `Invalid Binary` / `CFBundleVersion` 重复

每次上传必须使用新的 Build 号；当前是 `10`，下一次至少 `11`。主 App 和所有 extension 的版本必须一致。

### `Missing Compliance`

在 TestFlight 构建页面回答出口合规；见第 5 节。未回答时构建不能测试。

### `Provisioning profile doesn't include ...` / `Invalid provisioning profile`

确认 App Store IPA 使用 `Apple Distribution` 和 App Store 类型的 profile；重新用 `xcodebuild -exportArchive -allowProvisioningUpdates` 导出，不要上传 development IPA。

### `altool` 认证失败

检查 Key ID、Issuer ID、`.p8` 是否匹配，API Key 是否有 App Manager 权限；`--apiKey` 不是文件名。也可以改用 Xcode Organizer 或 Transporter。

### Beta App Review 被拒

常见原因：

- VPN 类 App 不是组织账号提交（5.4）。
- 没有提供审核用的演示订阅/节点，审核员无法验证连接。
- 隐私政策缺失或与数据实践不符。
- 出口合规未说明。
- 缺少 GPL 源码链接/源码不可访问。
- 描述、截图与实际功能不一致。

### 测试员无法安装

确认构建已分配給对应群组、测试员已接受邀请、设备系统版本满足 iOS 15.0+、公开链接未过期；构建 90 天后会过期。

### 上传后一直 Processing

通常是 Apple 后端处理延迟；超过数小时可检查邮箱和 App Store Connect 的二进制状态。不要重复上传同一个 Build 号。

## 7. GPLv3 / 源码交付

TestFlight 也是 GPL 二进制分发。对应源码已发布到公开仓库：

```text
https://github.com/fisheryu3583/relay
```

- 源码说明：`docs/SourceOffer.md`
- 上游 attribution：`ATTRIBUTION.md`
- 修改说明：`RELAY.md`（文件名保留历史仓库名，内容为 Cairnet 修改）
- License：`LICENSE`

在 Test Information 或支持页面放入上面的仓库链接。App Store 正式提交前必须确认链接公开可访问，见 `docs/SourceOffer.md`。

## 8. 本阶段状态

- [x] `1.0.0 (16)` Release archive 已生成
- [x] 订阅二维码分享/扫描已加入（CoreImage 生成 + AVFoundation 扫码）
- [x] 语言切换已加入（11 种语言，`AppleLanguages` 持久化）
- [x] App Store IPA 已导出并验证签名/版本
- [x] TestFlight 交付文档、App Store 预检清单已准备
- [x] GPL 对应源码已发布到 `https://github.com/fisheryu3583/relay`
- [x] ASC 90362/90360 修复：ActionExtension 从 App bundle 移除；archive/IPA 只剩 5 个扩展
- [x] 主 App 与全部 extension 最低系统统一为 iOS 16.0
- [x] development profile 覆盖 Duo 和 iPhone 13 Pro Max；16 已装到两台设备
- [x] App Store Connect app record（`Cairnet VPN`，用户已创建）
- [ ] API Key 或 Xcode 登录上传（用户手动执行）
- [ ] TestFlight 内部/外部群组配置（用户手动执行）
- [ ] 外部 Beta App Review
- [ ] App Store 正式提交（先确认 5.4 组织账号）
