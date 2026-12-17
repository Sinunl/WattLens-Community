# 参与 WattLens Community

先用当前源码复现，说明具体机型类别、系统主版本、操作和期望结果。请使用模拟值和最小示例。敏感问题按 [安全说明](SECURITY.md) 私下反馈。

- 原创贡献按 [Apache License 2.0](LICENSE) 第 5 条及项目条款提交。请确认有权提交，包括雇主或委托方的相关权利。作者保留自身版权。不要假定维护者取得了超出许可证的独家权利。
- 第三方代码、翻译、数据、字体和图片请附上来源、固定版本、许可及分发要求。修改上游文件说明改动，并保留原有声明。更新方式见[依赖审查](docs/DEPENDENCIES.md)。请勿复制专有实现、认证名录或参与者的设备样本。
- 监测保持只读，缺失传感器按缺测处理。兼顾 macOS 13、无电池设备、简体中文和英文。避免非必要联网、后台轮询与追加权限。
- 提交前运行 `python3 Tools/audit.py`、`python3 Tests/AuditChecks.py` 和 `./build.command`。根据影响补做[回归验证](Tests/ValidationNotes.md)。分别记录实机、模拟和未测情况。不要提交 build 目录或未脱敏截图。

## English

Submit only work you may contribute under Apache 2.0. Keep third-party terms and document provenance and changes. Use synthetic fixtures, preserve read-only monitoring and missing values, and test both languages and desktop layouts. Report coverage limits explicitly. Use the private security process for sensitive findings.
