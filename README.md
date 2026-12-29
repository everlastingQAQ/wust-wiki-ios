# 武科大 Wiki · iOS

学生维护，非学校官方应用。面向武汉科技大学学生的校园生活指南，采用 SwiftUI，支持 iOS 17 及以上版本。

M2 可在飞行模式下启动。今日、课表、校园和我的四个标签页均可离线使用。应用内置获授权的 [武科大 Wiki](https://wiki.wustacm.com/) 手册和目录，支持全文检索。无需登录，也没有跟踪或广告。课程、教学校历和办理要求请以学校最新通知为准。

## 使用说明

- **今日**按北京时间显示日期、校区和教学周。上课时显示剩余分钟数，课间显示距离下一节课还有多久。轻点课程查看详情，时间冲突会标出门数。无法识别周次或节次的课程单独列出，可逐项修正。
- **课表**可新建、编辑和删除课程，在第 1 至 25 周之间切换。周视图按周一至周日排列，重叠课程并排显示。可切换到按天分组的列表，辅助字号下会自动使用列表。默认使用黄家湖作息，切换青山后同一课表按青山时间显示。第 10 节以后的课程只显示节次。
- **我的**提供绩点试算、校区和学期设置、离线文件管理、隐私与关于。课程、成绩和学期设置分开保存在本机，无需学校账号，暂不提供教务同步。
- **校园**可离线搜索 8 篇手册、12 类 78 个导航入口、培养方案、竞赛、22 个学院的 76 个本科专业、17 个地点，以及 21 个俱乐部和 7 个博客。2024 年与 2025 年的竞赛目录分别有 253 和 224 项。导航会显示外部网站的域名。地点坐标来自 OpenStreetMap 贡献者和 Wikidata，可按需交给苹果地图打开。
- **培养方案**包含 333 条专业记录和 4 份合编方案。19 条记录暂无附件，13 个网页引用可在浏览器打开。404 个文件只内置元数据，正文共约 705 MiB，按需下载。应用会核对字节数和 SHA-256，将通过校验的文件存放在本机。PDF 可跳转至对应页，Office 文件可用系统快速查看或分享。历史资料和待核版本仅供参考。
- **食堂美食**通过匿名只读代理在线查看食堂、档口与菜品，不提供评论功能。菜单不可用时仍可阅读离线手册。进入外部网站和打开地图可能需要联网。
- **已下载文件**可查看离线文件大小、左滑删除单个文件或清空全部文件。Preview 中连续轻点版本行五次即可查看、复制或清空脱敏诊断。Release 提供可见的“帮助与诊断”。

## 开始使用课表和绩点

1. 在“今日”轻点教学周，或进入“我的 → 学期与教学周”。选择学期，打开“自定义第 1 周”，按学校通知选择第一周内的任意日期。应用自动对齐周一，保存前会显示今天对应的教学周。恢复默认校历后，未确认的学期会重新显示待确认。内置的 2026 年秋季起点尚未确认，春季日期留空，不会沿用秋季周次。
2. 新建课程时可填写 `1-16周`、`1-16周(单)`、`1,3,5,7` 等周次。也可加载虚构示例，随时移除。编辑过的示例会作为自己的课程保留。校历待确认时可在“课表”中手动选择周次预览。
3. “课表 → 更多”支持导入原生 v1 JSON 或武科大网页课表快照。选择文件或粘贴文本后，先核对目标学期、新增、重复、冲突和待确认数量，再确认导入。重复课程跳过，已有课程保留。可在横幅中撤销本次导入，已单独编辑的课程会保留。只接受不含登录凭据的文件，每次最多 2,000 门、2,000,000 字节。导出可分享本学期的原生 JSON 文件或复制到本机剪贴板。
4. 在“我的 → 绩点试算”录入学分与绩点，或加载虚构示例。“全部尝试”按学分加权。“最近一次”按同一课程代码的最新有效学期计算，同学期优先采用重修或补考。缺少课程代码的记录分别计入。若无法判定先后会提示核对，不自动换算分数。可展开查看跳过原因。个人试算，以教务系统为准。
5. 本机数据损坏时可在“我的”重试读取，或确认重置损坏的单个文件。重置会删除原件。建议定期导出课表。课表文件不包含成绩和教学周设置。

## 无需 Mac 的验收流程

1. 推送提交或发起 PR 后，在 GitHub Actions 查看 **Checks**。Linux 校验工程、数据和两个 Swift 包。通过后，macOS 26 生成 Xcode 工程，在 iPhone 模拟器运行单元测试与界面测试，成功后再构建 Preview 真机包。
2. 在本次运行的 Artifacts 下载 `screenshots`，解压查看 8 张必需 PNG，覆盖今日浅色、深色与辅助字号 AX3，课表浅色与深色，以及绩点、校园和我的浅色界面。另保留校园深色、入学手册、培养方案、两年竞赛目录和诊断的回归截图。界面测试使用本机临时目录和虚构数据，时间固定为北京时间 2026 年 9 月 7 日 09:00。`xcresult` 供 Xcode 排错，产物保留 7 天。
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
5. 在线下载一份小型 PDF 并打开，开启飞行模式后重新启动应用。搜索“入学”并阅读手册，在“我的”里打开已下载的 PDF，再检查食堂不可用时的离线入口和校区切换。添加一门课程和一条成绩，重新启动后核对数据是否保留。

## 目录与本地验证

| 路径 | 内容 |
| --- | --- |
| `project.yml` | XcodeGen 工程唯一来源，生成的工程不入库 |
| `App/`、`Tests/` | 四个标签页、本机数据存储、内置资料、PDFKit、快速查看、网络与 iOS 测试 |
| `Packages/WikiContract/` | Foundation 数据模型、字段校验与合成样本 |
| `Packages/WikiCore/` | 离线检索、下载规则、食堂路由、教学周、课表、绩点和内存诊断 |
| `Data/` | 学期基线和 14 份上游输入、5 份导出资源的版本与摘要 |
| `Scripts/`、`.github/workflows/`、`Config/` | 离线检查、模拟器、截图、打包、交付与导出模板 |

Python 3 安装 PyYAML 和 Pillow 后可离线检查。两套包测试需要 Swift 6。

```sh
python3 -m pip install PyYAML Pillow
python3 Scripts/validate-repo.py
swift test --package-path Packages/WikiContract
swift test --package-path Packages/WikiCore
swift test -c release --package-path Packages/WikiContract
swift test -c release --package-path Packages/WikiCore
```

在 Mac 上用 XcodeGen 2.42.0 执行 `xcodegen generate --spec project.yml`，打开生成的 `WUSTWiki.xcodeproj`，选择同名方案运行。工程设置只改 `project.yml`。

## 资料来源与复现

授权范围包括 `jiangescn/wust-wiki` 的品牌、公开 Markdown、结构化数据与匿名食堂接口。快照固定为 `9abbafe4e2d61096ae754786832a3f91d164d448`。使用已有的该版本本地检出目录执行以下命令。导出只依赖 Python 标准库与 Git，常规构建和测试无需上游仓库。

```sh
python3 Scripts/sync-upstream-data.py --upstream /workspace/everlasting/wust-wiki
python3 Scripts/sync-upstream-data.py --upstream /workspace/everlasting/wust-wiki --check
python3 Scripts/validate-repo.py
```

导出器只读取明确列出的文件，校验 Git 版本、字节数和 SHA-256。它把原文转换成原生阅读块，保留已发布的正文、公开联系方式、更新时间与原文链接。交互组件提供网页入口。专业数据仅接受静态对象、数组和字符串。更新数据时须重新审核授权、固定版本、输入列表和各项摘要。不得读取、复制或移植上游 `mobile/lib/foundation/` 或 `mobile/lib/third_party/` 实现。

## 提交署名

本 iOS 仓库的 Git 作者和提交者均为 `everlastingQAQ`。有 AI 参与时，在提交说明后空一行，为实际参与的每个协作者添加一条标准署名。

| 协作者 | 署名 |
| --- | --- |
| GPT / Codex | `Co-authored-by: Codex <noreply@openai.com>` |
| Gemini / Antigravity | `Co-authored-by: Gemini <218195315+gemini-cli@users.noreply.github.com>` |
| Claude | `Co-authored-by: Claude <noreply@anthropic.com>` |

## 里程碑

| 阶段 | 目标 |
| --- | --- |
| M0 | 离线样例、诊断、自动化测试与真机侧载闭环 |
| M1 | 原生手册、校园目录、离线搜索、培养方案阅读与匿名食堂浏览 |
| M2 | 本地课表、学期确认、课程导入导出、绩点试算 |
| M3 | 获得许可后加入可选教务同步和独立会话 |
| M4 | 正式图标、审核材料、TestFlight 和上架准备 |

M4 预留 **Deliver → testflight** 手动入口，限默认分支。需 Apple Developer 资格、分发证书、匹配的描述文件和 App Store Connect API 密钥。仅在 GitHub Actions Secrets 配置 `P12_BASE64`、`P12_PASSWORD`、`PROFILE_BASE64`、`APPSTORE_API_PRIVATE_KEY`、`TEAM_ID`、`BUNDLE_ID`、`PROFILE_NAME`、`APPSTORE_ISSUER_ID`、`APPSTORE_API_KEY_ID`。签名通道使用 Release，缺少配置时立即停止。

参阅 [隐私说明](PRIVACY.md) 与 [协作约定](AGENTS.md)。
