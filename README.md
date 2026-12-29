# 武科大 Wiki · iOS

学生维护，非学校官方应用。面向武汉科技大学学生的校园生活指南，采用 SwiftUI，支持 iOS 17 及以上版本。

M0 可在飞行模式下启动。今日页展示虚构课程、时间冲突和加权绩点，默认校区为黄家湖。可在设置切换青山。2026 年秋季学期起点尚待确认，春季日期留空。示例课表仅供体验，请以学校通知为准。钴蓝底白色几何 W 是用 Pillow 绘制的 M0 占位图标，正式图标待定。

## 无需 Mac 的验收流程

1. 推送提交或发起 PR 后，在 GitHub Actions 查看 **Checks**。Linux 校验提交、工程和两个 Swift 包。通过后，macOS 26 生成 Xcode 工程，在 iPhone 模拟器运行单元测试与界面测试，成功后再构建 Preview 真机包。
2. 在本次运行的 Artifacts 下载 `screenshots`，解压查看今日浅色、深色、辅助字号 AX3，以及设置和诊断的五张 PNG。`xcresult` 供 Xcode 排错，产物保留 7 天。
3. 下载同一提交的 `WUSTWiki-unsigned` 并解压。也可在 **Deliver → Run workflow** 选择 `unsigned` 单独重建。Preview 使用 `xin.everlasting.wustwiki.preview`，只有一个 App，未签名，安装前需要本地签名。

### Windows 与 Sideloadly

1. 在解压目录打开 PowerShell，比较实际散列与校验文件。两者一致后继续。

   ```powershell
   $expected = ((Get-Content .\WUSTWiki-unsigned.ipa.sha256 -Raw) -split '\s+')[0]
   if ((Get-FileHash .\WUSTWiki-unsigned.ipa -Algorithm SHA256).Hash -ne $expected) { throw "校验失败" }
   ```

2. 从 [Sideloadly 官网](https://sideloadly.io/) 安装 Windows 版和其要求的 Apple 驱动。用 USB 接入自己的 iPhone，解锁并信任电脑。
3. 在 Sideloadly 选择设备，拖入 IPA，在本机输入自己的 Apple ID，按提示完成签名与安装。首次记录实际签名使用的 Bundle ID。更新时沿用同一账号和标识。
4. 按 iOS 提示在“设置 → 隐私与安全性”启用开发者模式并重启，在“通用 → VPN 与设备管理”信任个人开发者。免费签名通常 7 天到期，到期前用相同设置重新签名覆盖。
5. 开启飞行模式，重新启动应用，检查教学周提示和校区切换。在设置连续轻点版本行五次，检查、复制或清空脱敏报告。Release 使用可见的“帮助与诊断”。

## 目录与本地验证

| 路径 | 内容 |
| --- | --- |
| `project.yml` | XcodeGen 工程唯一来源，生成的工程不入库 |
| `App/`、`Tests/` | 双标签页、图标、隐私清单和 iOS 测试 |
| `Packages/WikiContract/` | JSON 模型、值域校验与合成样本 |
| `Packages/WikiCore/` | 教学周、课表、绩点和内存诊断 |
| `Data/` | 学期基线和上游四份 JSON 的版本、字节数与摘要。应用仅打包学期文件 |
| `Scripts/`、`.github/workflows/`、`Config/` | 离线检查、模拟器、截图、打包、交付与导出模板 |

Python 3 安装 PyYAML 和 Pillow 后可离线检查。后两条需要 Swift 6。

```sh
python3 -m pip install PyYAML Pillow
python3 Scripts/validate-repo.py
swift test --package-path Packages/WikiContract
swift test --package-path Packages/WikiCore
```

在 Mac 上用 XcodeGen 2.42.0 执行 `xcodegen generate --spec project.yml`，打开生成的 `WUSTWiki.xcodeproj`，选择同名方案运行。工程设置只改 `project.yml`。

## 里程碑

| 阶段 | 目标 |
| --- | --- |
| M0 | 离线样例、诊断、自动化测试与真机侧载闭环 |
| M1 | 授权手册内容、校园导航、搜索和独立餐饮服务 |
| M2 | 本地课表、学期确认、课程导入导出、绩点试算 |
| M3 | 获得许可后加入可选教务同步和独立会话 |
| M4 | 正式图标、审核材料、TestFlight 和上架准备 |

M4 预留 **Deliver → testflight** 手动入口，限默认分支。需 Apple Developer 资格、分发证书、匹配的描述文件和 App Store Connect API 密钥。仅在 GitHub Actions Secrets 配置 `P12_BASE64`、`P12_PASSWORD`、`PROFILE_BASE64`、`APPSTORE_API_PRIVATE_KEY`、`TEAM_ID`、`BUNDLE_ID`、`PROFILE_NAME`、`APPSTORE_ISSUER_ID`、`APPSTORE_API_KEY_ID`。签名通道使用 Release，缺少配置时立即停止。

参阅 [隐私说明](PRIVACY.md) 与 [协作约定](AGENTS.md)。
