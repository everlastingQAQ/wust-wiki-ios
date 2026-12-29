# 第三方说明 · Third-party notices

## 武科大 Wiki

本项目经所有者授权使用 [jiangescn/wust-wiki](https://github.com/jiangescn/wust-wiki) 的武科大 Wiki 品牌、公开手册 Markdown、已审核的结构化数据及匿名只读食堂服务。公开资料保留原文、署名与来源链接。校园地点资料涉及 OpenStreetMap 贡献者及 Wikidata。请保留原资料中的来源和许可说明。

资料版本为 `9abbafe4e2d61096ae754786832a3f91d164d448`。逐项校验值见 [Data/upstream.lock.json](Data/upstream.lock.json)。只有既有资料清单中的输入用于生成随应用分发的资料。没有新增上游分发内容。

## WUSTFoundation

本次 M3 获所有者单独授权，可只读参考 WUSTFoundation 中的学校协议规格。核对范围包括本科统一身份认证和教务访问地址、表单、跳转、Cookie、学期与校历、课表、成绩字段和错误类别。参考版本与上方相同。参考文件的摘要单独记在 `protocolReferenceOnly` 中，构建、资料导出和测试不会加载这些源文件。

Swift 实现独立编写。未复制、翻译或分发 WUSTFoundation 的 AGPL 实现，也未引入 GPL 第三方界面。所有学校测试响应均为合成样本。学校登录和教务服务由武汉科技大学提供，应用由学生维护，非校方官方客户端。

The owner authorized a read-only review of WUSTFoundation protocol specifications for this milestone. The Swift client is independently implemented. No upstream AGPL implementation or GPL third-party UI is included. The reference hashes are recorded separately from distributable data inputs. School services belong to Wuhan University of Science and Technology. This is an unofficial student-maintained app.
