# WattLens Community 隐私说明

**本地监测。** 默认构建在本机读取电源、温度、系统负载、应用活动、网络收发计数、磁盘和接口信息，不要求创建账号。读取范围取决于当前用户和系统允许的接口。监测不会更改充电策略、强制线缆认证或调整风扇。登录启动和系统通知由用户选择。

**存储。** 社区版的历史与档案位于 `~/Library/Application Support/WattLens Community/`，偏好由 macOS 在社区版标识下保存。原始功率采样按约 24 小时滚动保留，分段统计、应用活动摘要、线缆与充电器记录等可保留更久。正常退出会刷新缓存，意外中止可能留下待写或待恢复文件。数据库使用本地文件存储，未提供应用层加密。请保护系统账号与备份。删除应用本身可能保留数据，清理前先退出并备份所需记录，仅处理社区版目录及对应偏好。自行导出的文件需要单独管理。

**网络边界。** 常规监测无需联网。主动点击网络测速时，系统 networkQuality 会连接测试服务并消耗上下行流量。默认构建没有更新源。带 Sparkle 的可选构建在手动检查或开启自动检查时联系配置的服务器，可能产生请求时间、IP 地址、版本等常规日志，配置关闭 Sparkle 系统概况上报。打开外部网页或分享文件由你控制。

**反馈。** 优先使用版本窗口的兼容性摘要或 `--compatibility`。摘要限定为应用版本、系统主版本、芯片代际、设备类型和七项可用性标志。其他 JSON、终端输出、截图、CSV、诊断和历史可能包含设备名称、EDID、接口标识、应用名和活动时间。分享前请逐项检查，勿公开用户目录、联网地址、私钥、原始报告或数据库。

## English

The default app stores readings, summaries and preferences locally. Power samples roll off after about 24 hours. Aggregates and saved device records can persist longer. Protect your account, backups and exported files. The manual network test connects to a test service and consumes bandwidth. Optional Sparkle builds contact their configured update host on request or after automatic checks are enabled. Review the limited compatibility summary before sharing. Keep raw diagnostics, identifiers and history private.
