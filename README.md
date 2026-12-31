# 武科大 Wiki · iOS

学生维护，非学校官方应用。面向武汉科技大学学生的校园生活指南，采用 SwiftUI，支持 iOS 17 及以上版本。

M3 可在飞行模式下启动。首页、课表、校园和个人四个标签页均可离线使用，页面结构参照安卓版。安卓版的钱包等模块尚未提供。应用内置获授权的 [武科大 Wiki](https://wiki.wustacm.com/) 手册和目录，支持全文检索。仅教务同步需要学校账号。应用没有跟踪或广告。课程、教学校历和办理要求请以学校最新通知为准。

## 使用说明

- **首页**顶部是“今日课表”卡片：蓝色标题显示教学周和时钟，轻点进入课表并回到本周，下方时间条标出当天课程和现在的时间。默认只显示正在上或接下来的课，附剩余时间，超过两个时段可展开全部。轻点课程查看详情。“学习”和“生活”是两列入口，标有 ↗ 的五项（平均分、第二课堂、图书馆、查宿舍、校车）在浏览器中打开网页。右上角铅笔可调整板块顺序、隐藏板块或时钟，设置只保存在本机。未登录时打开成绩查询会先进入登录，成功后继续显示成绩。
- **课表**占满整页，显示周一至周日的日期和每两节课的起止时间。左右滑动换周，轻点“第 N 周”展开周次条，第 1 至 25 周各有一张缩略课表。长按空白处可在该时段新建课程。其他周的课程显示为灰色，折角表示同一时段其他周还有课程。时间冲突的课程上下各占半格，轻点可查看这段时间的全部课程。无法识别周次或节次的课程列在课表下方的“排课时间待确认”。右上角“⋯”可切换列表视图和作息，辅助字号下会自动使用列表。默认使用黄家湖作息。第 10 节以后的课程只显示节次。
- **个人**提供学校账号、校区和学期设置、离线文件管理、隐私说明、诊断与关于。可选择登录武科大本科教务系统。手动课表、手动成绩和学期设置始终独立保存在本机。
- **校园**分为概览、校园、学习、生活、Coder 和关于，标有 ↗ 的文章在浏览器中打开。右上角可离线搜索 8 篇手册、12 类 78 个导航入口、培养方案、竞赛、22 个学院的 76 个本科专业、17 个地点，以及 21 个俱乐部和 7 个博客。2024 年与 2025 年的竞赛目录分别有 253 和 224 项。导航会显示外部网站的域名。地点坐标来自 OpenStreetMap 贡献者和 Wikidata，可按需交给苹果地图打开。
- **培养方案**包含 333 条专业记录和 4 份合编方案。19 条记录暂无附件，13 个网页引用可在浏览器打开。404 个文件只内置元数据，正文共约 705 MiB，按需下载。应用会核对字节数和 SHA-256，将通过校验的文件存放在本机。PDF 可跳转至对应页，Office 文件可用系统快速查看或分享。历史资料和待核版本仅供参考。
- **食堂美食**通过匿名只读代理在线查看食堂、档口与菜品，不提供评论功能。菜单不可用时仍可阅读离线手册。进入外部网站和打开地图可能需要联网。
- **已下载文件**可查看离线文件大小、左滑删除单个文件或清空全部文件。“个人 → 帮助与诊断”可查看、复制或清空脱敏诊断。Preview 中连续轻点“关于”里的版本行五次也可打开。

## 可选的教务同步

1. 在“个人 → 学校统一认证”登录，也可从课表右上角的同步按钮进入。设备直接访问学校统一身份认证与本科教务系统。可填写学号和密码，或直接打开学校登录页。若要求滑块、图片验证码、短信或二次验证，请在可见的学校页面手动完成整个登录，再点“完成”。设备验证入口仍需学校授权。
2. 登录后获取学期、校历及当前学期课表。可在“个人 → 登录设置”切换同步学期，在登录设置或课表中刷新课表。本机只缓存最近一次成功同步的学期课表。首页和课表按当前学期合并显示手动、导入和教务课程。教务课程在课程列表和详情中标明来源，只读，不会写入本机课程文件或导出 JSON。遇到“待确认”请核对学校原始时间。
3. 教学周优先使用你设置的第 1 周，其次采用已确认的教务日期及内置校历。都没有可靠日期时会提示确认，不会套用相邻学期的日期。
4. 打开“首页 → 成绩查询”会获取教务成绩，也可在“个人 → 登录设置”轻点“刷新成绩”。绩点计算可切换“手动成绩”和“教务同步成绩”。两类数据分别试算，均可逐门选择计入的成绩。教务成绩只保留在内存中。
5. 设备只在登录、同步课表、获取成绩和退出时与学校通信。会话过期请重新登录。切换账号或选择“退出学校账号”会移除本机会话、教务课表、校历和同步成绩，保留手动及导入数据。登录或刷新失败时请勿连续重试。学校页面变化或系统维护可能暂停同步。

当前只支持本科教务协议。联调使用离线合成样本，真实学校响应和设备交互仍需验证。接入方式见 [SchoolSession 技术说明](Packages/SchoolSession/README.md)。

## 开始使用课表和绩点

1. 进入“个人 → 学期与教学周”，或轻点课表标题下的学期。选择学期，打开“自定义第 1 周”，按学校通知选择第一周内的任意日期。应用自动对齐周一，保存前会显示今天对应的教学周。恢复默认校历后，未确认的学期会重新显示待确认。内置的 2026 年秋季起点尚未确认，春季日期留空，不会沿用秋季周次。
2. 新建课程时可填写 `1-16周`、`1-16周(单)`、`1,3,5,7` 等周次。也可加载虚构示例，随时移除。编辑过的示例会作为自己的课程保留。校历待确认时可在“课表”中手动选择周次预览。
3. 课表右上角的“⋯”菜单支持导入原生 v1 JSON 或武科大网页课表快照。选择文件或粘贴文本后，先核对目标学期、新增、重复、冲突和待确认数量，再确认导入。重复课程跳过，已有课程保留。可在横幅中撤销本次导入，已单独编辑的课程会保留。只接受不含登录凭据的文件，每次最多 2,000 门、2,000,000 字节。导出可分享本学期手动和导入课程的原生 JSON 文件或复制到本机剪贴板。
4. 在“首页 → 绩点计算”录入学分与绩点，或加载虚构示例。“加权平均绩点”只计入勾选的成绩，“全部尝试”计入每一次有效成绩，均按学分加权。同一课程代码默认勾选最新有效学期的一次，同学期优先采用重修或补考，可逐门更改。缺少课程代码的记录分别计入。若无法判定先后会提示核对，不自动换算分数。未填或无效的记录不能勾选，右侧显示原因。个人试算，以教务系统为准。
5. 本机数据损坏时可在“个人”重试读取，或确认重置损坏的单个文件。重置会删除原件。建议定期导出课表。课表文件不包含成绩和教学周设置。

## 无需 Mac 的验收流程

### Codemagic 真机包

在 Codemagic 点击 **Start new build**，选择包含 [codemagic.yaml](codemagic.yaml) 的分支和下方工作流。两个工作流都使用 `mac_mini_m2` 和最新版 Xcode，无需配置签名凭据。

- **`ios-unsigned-ipa`** 直接构建未签名的 Preview 真机包，最长 30 分钟。推送到 `main` 时自动运行，较新的推送会取消同分支上过时的自动构建。
- **`ios-full-check`** 仅手动运行，最长 60 分钟。先运行 iPhone 模拟器测试，导出 9 张必需截图及可用的回归截图，再构建未签名的 Preview 真机包。

从该次构建的 **Artifacts** 下载 `WUSTWiki-unsigned.ipa` 和 `WUSTWiki-unsigned.ipa.sha256`。若校验文件在 `*_artifacts.zip` 中，请解压后将两个文件放在同一目录，按下方 Windows 步骤校验并侧载。

### GitHub Actions

1. 推送提交或发起 PR 后，在 GitHub Actions 查看 **Checks**。Linux 校验工程、数据和三个 Swift 包。通过后，默认使用 `macos-15` 生成 Xcode 工程，在 iPhone 模拟器运行单元测试与界面测试，成功后再构建 Preview 真机包。手动运行 Checks 或 Deliver 时可用 `macos_runner` 改选 `macos-26`。
2. 在本次运行的 Artifacts 下载 `screenshots`，解压查看 9 张必需 PNG，覆盖首页浅色、深色与辅助字号 AX3，课表浅色与深色，以及绩点、校园、个人和教务同步浅色界面。`school-sync-light-standard` 通过 `-uiTestSeedSchoolSync` 在本机生成。另保留校园与个人深色、展开的今日课表、未同步的首页、编辑首页、周次条、课程详情、关于分类、搜索、登录设置、入学手册、培养方案、两年竞赛目录、诊断和冲突课程的回归截图，以及课表、校园、手册和个人的 AX3 截图。界面测试使用本机临时目录和虚构数据，时间固定为北京时间 2026 年 9 月 7 日 09:41。`xcresult` 供 Xcode 排错，产物保留 7 天。
3. 下载同一提交的 `WUSTWiki-unsigned` 并解压。也可在 **Deliver → Run workflow** 选择 `unsigned` 单独重建。Preview 使用 `xin.everlasting.wustwiki.preview`，只有一个 App，未签名，安装前需要本地签名。

### Windows 与 Sideloadly

1. 在 IPA 和校验文件所在的目录打开 PowerShell，比较实际散列与校验文件。两者一致后继续。

   ```powershell
   $expected = ((Get-Content .\WUSTWiki-unsigned.ipa.sha256 -Raw) -split '\s+')[0]
   if ((Get-FileHash .\WUSTWiki-unsigned.ipa -Algorithm SHA256).Hash -ne $expected) { throw "校验失败" }
   ```

2. 从 [Sideloadly 官网](https://sideloadly.io/) 安装 Windows 版和其要求的 Apple 驱动。用 USB 接入自己的 iPhone，解锁并信任电脑。
3. 在 Sideloadly 选择设备，拖入 IPA，在本机输入自己的 Apple ID，按提示完成签名与安装。首次记录实际签名使用的 Bundle ID。更新时沿用同一账号和标识。
4. 按 iOS 提示在“设置 → 隐私与安全性”启用开发者模式并重启，在“通用 → VPN 与设备管理”信任个人开发者。免费签名通常 7 天到期，到期前用相同设置重新签名覆盖。
5. 在线下载一份小型 PDF 并打开，开启飞行模式后重新启动应用。搜索“入学”并阅读手册，在“个人”里打开已下载的 PDF，再检查食堂不可用时的离线入口和校区切换。添加一门课程和一条成绩，重新启动后核对数据是否保留。

## 目录与本地验证

| 路径 | 内容 |
| --- | --- |
| `project.yml` | XcodeGen 工程唯一来源，生成的工程不入库 |
| `App/`、`Tests/` | 四个标签页、本机数据存储、内置资料、PDFKit、快速查看、网络与 iOS 测试 |
| `Packages/WikiContract/` | Foundation 数据模型、字段校验与合成样本 |
| `Packages/WikiCore/` | 离线检索、下载规则、食堂路由、教学周、课表、绩点和内存诊断 |
| `Packages/SchoolSession/` | 本科教务认证、隔离会话、学期、课表与成绩解析 |
| `Data/` | 学期基线、14 份资料输入、5 份导出资源及只读协议参考的版本与摘要 |
| `Scripts/`、`.github/workflows/`、`Config/` | 离线检查、模拟器、截图、打包、交付与导出模板 |

Python 3 安装 PyYAML 和 Pillow 后可离线检查。三套包测试需要 Swift 6。

```sh
python3 -m pip install PyYAML Pillow
python3 Scripts/validate-repo.py
for package in WikiContract WikiCore SchoolSession; do
  for mode in debug release; do
    swift test --package-path "Packages/$package" -c "$mode" \
      -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors
  done
done
```

在 Mac 上用 XcodeGen 2.42.0 执行 `xcodegen generate --spec project.yml`，打开生成的 `WUSTWiki.xcodeproj`，选择同名方案运行。工程设置只改 `project.yml`。

## 资料来源与复现

授权范围包括 `jiangescn/wust-wiki` 的品牌、公开 Markdown、结构化数据与匿名食堂接口。快照固定为 `9abbafe4e2d61096ae754786832a3f91d164d448`。使用已有的该版本本地检出目录执行以下命令。导出只依赖 Python 标准库与 Git，常规构建和测试无需上游仓库。

```sh
python3 Scripts/sync-upstream-data.py --upstream /workspace/everlasting/wust-wiki
python3 Scripts/sync-upstream-data.py --upstream /workspace/everlasting/wust-wiki --check
python3 Scripts/validate-repo.py
```

导出器只读取明确列出的文件，校验 Git 版本、字节数和 SHA-256。它把原文转换成原生阅读块，保留已发布的正文、公开联系方式、更新时间与原文链接。交互组件提供网页入口。专业数据仅接受静态对象、数组和字符串。更新数据时须重新审核授权、固定版本、输入列表和各项摘要。M3 获得单独授权，只读核对 WUSTFoundation 中的学校协议和响应格式。`protocolReferenceOnly` 单独记录版本和 SHA-256。导出器不会读取这些路径。Swift 代码独立实现，未引入上游实现或 GPL 第三方界面。详见 [第三方说明](THIRD_PARTY_NOTICES.md)。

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
| M3 | 可选本科教务同步、人工验证、独立会话和账号隔离 |
| M4 | 正式图标、审核材料、TestFlight 和上架准备 |

M4 预留 **Deliver → testflight** 手动入口，限默认分支。需 Apple Developer 资格、分发证书、匹配的描述文件和 App Store Connect API 密钥。仅在 GitHub Actions Secrets 配置 `P12_BASE64`、`P12_PASSWORD`、`PROFILE_BASE64`、`APPSTORE_API_PRIVATE_KEY`、`TEAM_ID`、`BUNDLE_ID`、`PROFILE_NAME`、`APPSTORE_ISSUER_ID`、`APPSTORE_API_KEY_ID`。签名通道使用 Release，缺少配置时立即停止。

参阅 [隐私说明](PRIVACY.md) 与 [协作约定](AGENTS.md)。
