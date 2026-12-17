# WattLens Community

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)

[English](README.en.md) · [读数含义](docs/MEASUREMENTS.md) · [隐私](PRIVACY.md) · [来源与许可](docs/DEPENDENCIES.md) · [参与贡献](CONTRIBUTING.md)

**4.0.0 RC1 · 社区版构建 25**，面向 macOS 13 及以上版本。WattLens 在本机读取 Mac 的电源、温度、磁盘、网络和接口状态。打开菜单栏面板即可自选常用读数，在主窗口追溯一次充电、发热或写盘高峰。日常监测无需管理员权限、账号或联网。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-zh-dark.webp">
    <img src="docs/screenshots/overview-zh-light.webp" width="100%" alt="WattLens 总览同时显示电池净功率、硬件温度、网络吞吐量和硬盘读写速度">
  </picture>
</p>

<p align="center"><sub>截图使用示例数据 · <a href="#功能截图">功能截图</a> · <a href="#从源码构建">从源码构建</a></sub></p>

## 可以看到什么

| 场景 | 功能与边界 |
| --- | --- |
| 充放电和续航 | 笔记本默认每 2 秒尝试采样。电池正值充电、负值放电。传感器可能更新得更慢。充电器额定值、PD 协商上限、当前输入和整机功耗分别展示。 |
| 性能和温度 | CPU、内存、应用活动、风扇和可读传感器。台式机保留系统监测，缺少电池或传感器时显示缺测。 |
| 磁盘和网络 | 物理盘、APFS、可用的 SMART 指标、应用写入与网络速率。手动测速会联网并消耗流量。 |
| 接口与体检 | 解析 USB-C、PD、外接显示器、线缆标记和供电能力，可做本地复测。厂商名来自社区名录，XID 来自设备自报。两者都不能证明原装或认证。 |
| 历史和自动化 | 本地历史、报告、CSV、命令行、菜单栏、自定义小组件及四个快捷指令动作。桌面小组件受系统调度限制。 |

## 功能截图

<h3 align="center">从放电到充电</h3>

<p align="center">接上电源，图中的短柱从橙色变成绿色。此时 Mac 从充电器取电 38.3 W，电池净功率为 +18.9 W。</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/power-zh-dark.webp">
    <img src="docs/screenshots/power-zh-light.webp" width="100%" alt="电量 68%，下方的功率图显示插电前后的变化，右下角列出 USB-PD 供电档位">
  </picture>
</p>

<h3 align="center">菜单栏和桌面卡片</h3>

<p align="center">把电池净功率、CPU 温度和网速放进菜单栏，再用桌面卡片看最近的充放电变化。</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/widgets-zh-dark.webp">
    <img src="docs/screenshots/widgets-zh-light.webp" width="100%" alt="左侧选择菜单栏读数和面板指标，右侧展示两种尺寸的桌面卡片">
  </picture>
</p>

<h3 align="center">温度和风扇转速</h3>

<p align="center">选择 CPU、GPU 或 SSD 查看温度变化。点一下曲线，就能固定那个时刻的读数。</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/thermal-zh-dark.webp">
    <img src="docs/screenshots/thermal-zh-light.webp" width="100%" alt="CPU 性能区最近 15 分钟的温度曲线、两个风扇的转速和各测点读数">
  </picture>
</p>

<h3 align="center">硬盘读写与健康</h3>

<p align="center">查看实时读写速度，或对比同一块 SSD 的两次记录，看看这几天写了多少数据、有没有新增介质错误。</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/storage-zh-dark.webp">
    <img src="docs/screenshots/storage-zh-light.webp" width="100%" alt="内置 SSD 的 APFS 可用空间、读写速度、跨日写入增量和 NVMe 健康记录">
  </picture>
</p>

<h3 align="center">回看功耗变化</h3>

<p align="center">按 7 天、30 天或一年回看整机功耗。蓝柱标出每个时段的高低值，紫线表示平均值。</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-zh-dark.webp">
    <img src="docs/screenshots/history-zh-light.webp" width="100%" alt="整机功耗的长期趋势和同期用电量，未采样的时段留空">
  </picture>
</p>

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
