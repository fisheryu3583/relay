# Cairnet App Store 预检清单

- App Store / TestFlight 名称：`Cairnet VPN`
- 手机桌面显示名（`CFBundleDisplayName`）：`Cairnet`
- Bundle ID：`com.fjck375b5k.sfibox`
- 当前版本：`1.0.0 (11)`
- Team：`FJCK375B5K`
- 本文用途：TestFlight 之后的 App Store 正式提交预检。**不阻塞当前 TestFlight**。

TestFlight 交付步骤见 [`TestFlight.md`](TestFlight.md)。GPL 源码交付见
[`SourceOffer.md`](SourceOffer.md)。

## 1. 账号类型：VPN 类 App 的硬门槛

Apple App Review Guideline **5.4 VPN Apps** 要求：

- VPN App 必须由**组织（公司/法人）账号**提交，不能由个人账号提交。
- 组织账号必须有合法的法人名称和 **D-U-N-S Number**。
- App 必须使用 `NEVPNManager` 或 `NEPacketTunnelProvider`（Cairnet 使用
  Network Extension，满足）。
- 不得向用户出售、使用或向第三方披露通过 VPN 获得的数据。
- 必须提供隐私政策链接。
- 不能包含广告或滥用网络访问。

当前 Team `FJCK375B5K` 的个人账号身份需要确认。如果仍是个人账号：

- **TestFlight 通常可用**，可以先给朋友测试。
- **正式 App Store 很可能被拒**（5.4）。
- 解决方式：注册 Apple Developer Program 组织账号（需要 D-U-N-S），把
  Bundle ID / Team 迁移或重新签名。切换 Team 后 archive、profile、IPA 都
  要重做。

行动项：

- [ ] 确认 `FJCK375B5K` 是 Organization 还是 Individual。
- [ ] 如果是 Individual，决定是否注册组织账号；不改账号就只做 TestFlight。
- [ ] 组织账号注册后更新 Team、Bundle ID 归属和签名配置。

## 2. 隐私政策

App Store 要求所有 App 有隐私政策 URL，VPN 类审核更严格。

- [ ] 准备公开可访问的隐私政策页面（HTTPS）。
- [ ] 隐私政策要写清楚：
  - Cairnet 收集哪些数据：订阅 URL、节点配置、诊断日志、设备型号/系统版本。
  - 数据存在哪里：默认只存在本机 App Group；不上传到开发者服务器。
  - 是否共享给第三方：不共享；订阅提供方由用户自行配置。
  - 诊断日志如何导出/删除。
  - 联系方式和生效日期。
- [ ] App Store Connect 的 Privacy Policy URL 与 TestFlight 测试信息保持一致。
- [ ] App 内如有“关于/隐私”入口，链接到同一页面。

注意：Cairnet 不运营订阅服务，也不代理用户流量到自己的服务器；隐私政策要
如实描述“用户自备订阅/节点”，不要写成“我们不记录任何数据”这类无法验证的
绝对表述。

## 3. 出口合规（Export Compliance）

- 当前 `Info.plist`：`ITSAppUsesNonExemptEncryption = NO`。
- App 使用标准 TLS/HTTPS 和用户配置的代理协议。
- [ ] 在 App Store Connect 回答出口合规问题时选择与 TestFlight 一致的选项。
- [ ] 如果 Apple 追问，说明：没有自研非豁免加密；代理协议由用户配置的
  服务端决定；App 不提供加密库给第三方。
- [ ] 如未来加入自研混淆/加密，重新评估并更新 `ITSAppUsesNonExemptEncryption`。

## 4. App Store 素材

- [x] App Store Connect app record 名称：`Cairnet VPN`（已创建）
- [x] 手机桌面显示名：`Cairnet`（`CFBundleDisplayName`，短名）
- [ ] 名称冲突时备选：`Cairnet Proxy`、`Cairnet - Proxy Client`。
- [ ] 副标题：例如“订阅代理客户端”。
- [ ] 描述：说明是用户自备订阅的代理客户端，不提供订阅、不内置节点。
- [ ] 关键词：proxy、VPN、subscription、sing-box、network tool。
- [ ] 截图：iPhone 6.9" / 6.5" 必填；如支持 iPad，补 iPad 截图。
  - 首页（未连接/已连接）
  - 订阅导入
  - 节点选择
  - 路由模式
  - 外网自检
- [ ] 审核备注：提供一个**可用的测试订阅**给审核员，或说明如何导入。
  - 不要把真实用户订阅写进 App Store 描述。
  - 测试订阅应包含至少一个可用节点，审核期间保持有效。
- [ ] 支持 URL、营销 URL（可选）、版权信息。
- [ ] App 图标 1024×1024 无透明通道。

## 5. 内购与付费

- [ ] 当前无 IAP、无订阅、无广告、无账号系统。
- [ ] App Store 价格：Free。
- [ ] 不引导用户到 App 外购买订阅；如未来加入付费，必须走 IAP。
- [ ] 不展示“捐赠/解锁”之类绕过 IAP 的入口。

## 6. GPLv3 与源码

Cairnet 是 sing-box 的 GPLv3 衍生作品，分发二进制时必须提供对应源码。

- [x] 对应源码已发布：`https://github.com/fisheryu3583/relay`
- [x] 源码包含 `LICENSE`（GPLv3 全文）、`NOTICE`（上游版权声明）、`ATTRIBUTION.md`、`RELAY.md` 修改说明。
- [ ] Libbox / sing-box 对应源码版本写清楚（`v1.14.8`，commit `b557656`）。
- [ ] App Store 描述或支持页面提供源码链接。
- [ ] 确认源码链接在审核期间可访问，不需要登录。
- [ ] 不要只用上游仓库链接冒充 Cairnet 源码。

## 7. 审核风险点

按风险从高到低：

1. **5.4 账号类型**：个人账号提交 VPN 类 App 是最常见的直接拒绝原因。
   先确认账号类型，再决定是否投入正式提交流程。
2. **审核员无法连接**：没有可用测试订阅/节点，审核员会判定功能不可用。
   准备一个专用测试订阅，并在审核备注中写清导入步骤。
3. **隐私政策缺失或不一致**：VPN 类 App 必查；URL 打不开也会被拒。
4. **出口合规未回答**：构建会卡在 Missing Compliance，无法提交。
5. **GPL 源码不可访问**：属于合规风险，也可能被审核追问。
6. **描述/截图与实际功能不一致**：例如暗示提供免费节点、加速器、
   绕过地区限制等。
7. **订阅/节点内容合规**：不内置节点、不运营订阅服务，降低内容风险。
8. **Extension 版本不一致**：主 App 与所有 appex 必须同一版本号。
9. **Extension 最低系统版本高于主 App**：当前主 App `MinimumOSVersion =
   15.0`，Widget 是 `18.0`，Intents/Action/FileProvider/Share 是 `16.0`。
   App Store Connect 可能以上传校验错误拒绝构建。上传前必须把主 App 提到
   18.0，或把各 extension 降到 15.0 并重新编译；详见
   `docs/TestFlight.md` 3.1。

## 8. 提交前检查命令

```bash
# 版本与 bundle
APP=build/m4/Cairnet.xcarchive/Products/Applications/sing-box.app
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"

# 所有 extension 的最低系统版本（必须不高于主 App）
find "$APP/PlugIns" "$APP/Extensions" -maxdepth 1 -name '*.appex' -print | while read -r p; do
  echo "$(basename "$p"): $(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$p/Info.plist")"
done

# 签名与 entitlement
codesign -dvvv build/m4/export/appstore/Cairnet.ipa
codesign -d --entitlements :- build/m4/export/appstore/Cairnet.ipa

# 出口合规
/usr/libexec/PlistBuddy -c 'Print :ITSAppUsesNonExemptEncryption' "$APP/Info.plist"

# IPA hash
shasum -a 256 build/m4/export/appstore/Cairnet.ipa
```

## 9. 当前结论

- TestFlight：文档和源码包已准备；上传前先解决第 7 节第 9 项（extension
  最低系统版本），否则可能在上传校验阶段被拒。
- App Store：**先解决 5.4 账号类型和隐私政策 URL**，再谈正式提交。
- 当前版本没有 IAP、没有账号系统、没有自研加密，合规面相对简单。
- 最大不确定项是个人/组织账号；在确认前不要承诺 App Store 上架时间。
