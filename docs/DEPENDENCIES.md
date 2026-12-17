# 依赖与数据来源

本清单适用于 WattLens Community 4.0.0 构建 25，核对日期为 2026-12-17。范围涵盖源码树、默认应用包和可选更新构建。分发时请同时保留[许可正文](../LICENSE)、[项目声明](../NOTICE)和[第三方声明](../THIRD_PARTY_NOTICES.md)。[软件物料清单](sbom.cdx.json)记录随源码提供的主要组件及可选更新框架。

## 代码

| 组件 | 核对依据 | 处理 |
| --- | --- | --- |
| WattLens 应用、命令行、组件、工具与测试 | 此版本的原创部分按 [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0) 提供 | 允许按条款使用、修改和商业分发。衍生分发保留许可、适用的归属与 NOTICE，修改文件须明确说明改动。商标与后续产品另行处理。 |
| WhatCable 1.5.1 | [上游许可及例外](https://github.com/darrylmorley/whatcable/blob/v1.5.1/LICENSE)，[原始第三方声明](https://github.com/darrylmorley/whatcable/blob/v1.5.1/THIRD_PARTY_NOTICES.md) | 仅选取 WhatCableCore、WhatCableDarwinBackend 的公开部分及翻译，按 MIT 保留原文。上游专有插件、界面、网站、图标及研究样本未导入。 |
| edid-decode | [该子目录的 MIT 许可](https://github.com/gjasny/v4l-utils/blob/95ad25f6a77a0a6650f5f657ac2c5046efcd04a0/utils/edid-decode/LICENSE) | 上游的 EDIDTimingFormulas、EDIDBaseBlockParser、EDIDEstablishedTimings 继续附带原始移植声明，时序表另行生成。许可核查只覆盖引用的子目录。 |
| Sparkle 2.11.0 | [发布包完整许可](https://github.com/sparkle-project/Sparkle/blob/2.11.0/LICENSE) | 可选。框架 MIT，bsdiff/bspatch 及 SUSignatureVerifier 为两条款 BSD，sais-lite 为 MIT，Ed25519 保留其 zlib 式声明。开发包与随附的完整许可逐字节核对。 |
| SQLite、系统框架和工具 | [SQLite 版权声明](https://www.sqlite.org/copyright.html)，本机 SDK 及运行时 | 使用系统 SQLite3、IOKit、SwiftUI 等。未内嵌 SDK、SQLite 源码或工具链。AppKit 绘制应用图标，系统符号在运行时调用。部分传感器使用未公开或无稳定承诺的接口，需单独评估分发渠道。 |
| GitHub Actions | [actions/checkout 6.0.2](https://github.com/actions/checkout/blob/v6.0.2/LICENSE) | CI 以提交哈希引用 MIT 动作。代码库不复制该动作，应用也不链接它。 |

[逐文件清单](vendor.lock.json)以 [WhatCable 固定提交](https://github.com/darrylmorley/whatcable/tree/18d6ad0c828c102524ccba4db4e38d772f1df811) 的 Git 文件内容为基准。两个模块共 163 个原文件，排除 6 个，143 个保持一致，13 个做了适配，1 个用新数据源生成。另增加 1 个 Apache 2.0 资源桥和 1 份 BSD 厂商表。加上两份未修改的上游声明，Vendor 共 161 个文件。适配涉及系统读取、时钟与并发、资源加载、显示用名称、线缆提示及去除示例中的设备标识等。各项当前哈希、修改前哈希与排除路径均可复查。

### 显示器代码复核

从 [LinuxTV 上游 Git](https://git.linuxtv.org/v4l-utils.git) 提取两个提交的 `utils/edid-decode/LICENSE`，均与仓库内 [MIT 原文](../LICENSES/edid-decode-MIT.txt) 的 SHA-256 一致。上游移植代码引用的历史提交以 LinuxTV Git 为准，部分镜像缺少该提交。

| 提交 | 直接核对的输入 |
| --- | --- |
| `f341ed8e3742118a86619e5f499017db2de30d94` | 上游 WhatCable 引用的 calc-gtf-cvt.cpp、parse-base-block.cpp、parse-cta-block.cpp、parse-displayid-block.cpp、parse-vtb-ext-block.cpp。五份文件均标有 MIT。 |
| `95ad25f6a77a0a6650f5f657ac2c5046efcd04a0` | 社区版时序生成器读取的 parse-base-block.cpp 和 parse-cta-block.cpp。镜像文件与 LinuxTV 原始提交逐字节相同。 |

## 三类数据库分别处理

1. **USB 名称。** [USB ID Repository](https://usb-ids.gowdy.us/) 明确提供 GPL-2.0-or-later 与 BSD-3-Clause 两个选项，本项目选择 [BSD-3-Clause](../LICENSES/USB-IDs-BSD-3-Clause.txt)。从 [usb.ids](https://usb-ids.gowdy.us/usb.ids) 2026.11.25 版仅抽取 3,423 个厂商编号和名称，过滤 0000、FFFF 和 unknown，保留维护者与出处。不会从缺失的名称推断假冒、注册状态或质量。
2. **显示时序。** 未随附上游直接转录的 VESA/CTA 表、标准文本或内核代码。新表从 [parse-base-block.cpp](https://github.com/gjasny/v4l-utils/blob/95ad25f6a77a0a6650f5f657ac2c5046efcd04a0/utils/edid-decode/parse-base-block.cpp) 和 [parse-cta-block.cpp](https://github.com/gjasny/v4l-utils/blob/95ad25f6a77a0a6650f5f657ac2c5046efcd04a0/utils/edid-decode/parse-cta-block.cpp) 生成，按时钟、消隐和隔行参数归一化。88 条 DMT 和 154 条 VIC。上游声明末段描述其原有数据来源，替换后以本清单为准。
3. **本地监测历史。** 应用首次运行在用户目录创建 SQLite 文件。发布源码、测试包和程序资源都不包括用户的监测库、端口快照或测试人员的报告。

## 暂不分发的资料

[上游构库脚本](https://github.com/darrylmorley/whatcable/blob/v1.5.1/scripts/build-cable-db.swift) 混合了多种来源。[USB-IF 开发资料](https://www.usb.org/developers)及[产品检索](https://www.usb.org/products)允许在线查询。此次检查没有找到足以覆盖整份名单和认证记录随应用复制、修改、商业再分发的明确许可，亦未逐项确认线缆投稿的再分发权。因此排除原数据库、厂商清单、认证记录、手工补录及样本库。未使用上游专有功能。若以后取得可核验授权，应另做来源和范围审查。

## 复核

日常运行 `python3 Tools/audit.py` 核对 [8 份声明的摘要](notices.lock.json)、依赖内容、敏感信息模式及应用标识。提供独立上游副本可做完整核对。

```zsh
python3 Tools/verify-vendor.py "$WHATCABLE_CHECKOUT"
python3 Tools/generate-data.py "$INPUTS"
python3 Tools/audit.py --app "build/WattLens Community.app"
```

第一条命令从本地 Git 对象读取指定提交。第二条命令只读外部目录中的上述三个输入文件，逐一检查 [SHA-256](../Tools/generate-data.py) 后在内存中重建并比较。usb.ids 下载链接会更新，当前网页若已升级，请使用匹配的归档。日常构建使用已生成文件，不访问上游。更新依赖时先核对许可、摘要、内容差异和显示效果，审查后才运行对应脚本的 `--write`，同步提交新清单、声明和测试。不要为使检查通过而直接更新哈希。

可选更新器通过 [下载脚本](../Tools/fetch-updates.zsh) 获取指定开发包并校验 SHA-256，构建时再核对版本和许可。所有签名材料保存在仓库外。具体分发条件见[发布检查](RELEASING.md)。
