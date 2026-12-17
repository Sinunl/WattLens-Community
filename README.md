# WattLens Community

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)

[English](README.en.md) · [读数含义](docs/MEASUREMENTS.md) · [隐私](PRIVACY.md) · [来源与许可](docs/DEPENDENCIES.md) · [参与贡献](CONTRIBUTING.md)

**4.0.0 RC1 · 社区版构建 25**，面向 macOS 13 及以上版本。WattLens 在本机读取 Mac 的电源、温度、磁盘、网络和接口状态。打开菜单栏面板即可自选常用读数，在主窗口追溯一次充电、发热或写盘高峰。日常监测无需管理员权限、账号或联网。

## 可以看到什么

| 场景 | 功能与边界 |
| --- | --- |
| 充放电和续航 | 笔记本默认每 2 秒尝试采样。电池正值充电、负值放电。传感器可能更新得更慢。充电器额定值、PD 协商上限、当前输入和整机功耗分别展示。 |
| 性能和温度 | CPU、内存、应用活动、风扇和可读传感器。台式机保留系统监测，缺少电池或传感器时显示缺测。 |
| 磁盘和网络 | 物理盘、APFS、可用的 SMART 指标、应用写入与网络速率。手动测速会联网并消耗流量。 |
| 接口与体检 | 解析 USB-C、PD、外接显示器、线缆标记和供电能力，可做本地复测。厂商名来自社区名录，XID 来自设备自报。两者都不能证明原装或认证。 |
| 历史和自动化 | 本地历史、报告、CSV、命令行、菜单栏、自定义小组件及四个快捷指令动作。桌面小组件受系统调度限制。 |

## 从源码构建

使用已选择完整 Xcode 的 Mac，建议使用当前 Swift 6 工具链、Python 3.10+ 和系统 zsh。使用本机架构构建。部署目标为 13.0，构建用的 Xcode 可以要求更高版本的 macOS。默认构建使用源码树内的依赖，构建脚本不会下载任何包。

```zsh
python3 Tools/audit.py
./build.command
python3 Tools/audit.py --app "build/WattLens Community.app"
open "build/WattLens Community.app"
```

构建会执行逻辑测试，输出位于 `build/`。普通构建采用本机临时签名，适合自己编译运行。系统快捷指令可能需要带团队标识的签名。请勿将临时签名包当作已公证的发行版分享。遇到系统拦截时请核对来源和签名，保留系统安全设置。

## 快速验证

```zsh
cli="build/WattLens Community.app/Contents/Helpers/wattlens"
"$cli" --compatibility
"$cli" --monitor-json --samples 5
"$cli" --disks --json
"$cli" --help
```

反馈兼容性时优先使用 `--compatibility` 并在分享前检查内容。其他命令的输出可能包含设备标识。社区版的应用标识、设置和历史独立保存，首次打开会新建记录，不迁移现有数据。详见[验证方法](Tests/ValidationNotes.md)、[发布检查](docs/RELEASING.md)和[安全说明](SECURITY.md)。

## 许可

WattLens 原创部分采用 [Apache License 2.0](LICENSE)，支持商业使用和再分发。请保留 [NOTICE](NOTICE) 和[第三方声明](THIRD_PARTY_NOTICES.md)，并遵守各组件自己的许可。社区版无需授权码。项目名称、标识及第三方商标不随代码许可授予品牌使用权。
