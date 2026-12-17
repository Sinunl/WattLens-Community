# WattLens Community

[English](README.en.md) · [下载源码](https://github.com/Sinunl/WattLens-Community/releases) · [反馈问题](https://github.com/Sinunl/WattLens-Community/issues)

充电头上写着 65 W，真正充进电池的有多少？

我做 WattLens，最早就是想在 Mac 的菜单栏里看一眼这个数。后来又加了温度、网速和硬盘读写。要是 Mac 突然发烫，点开「应用排行」就能看看哪个 App 在忙。

## 在菜单栏看充放电

打开菜单栏里的 WattLens，点左下角的齿轮，把第一项换成「电池净功率」。

看到 `+12.0 W`，电池正在充电。拔掉充电线，数字可能就变成了 `−8.0 W`，这时 Mac 正从电池取电。WattLens 默认每两秒读一次。

插着电也可能看到负数。比如渲染视频时，充电头供的电不够，电池就得补上差额。想看得更清楚，可以把旁边两项设成「外接输入」和「整机功耗」。

## 还能拿它做什么？

- 想比较两条充电线，打开「供电对比」，用同一个充电头分别测一次。
- 硬盘一直在写，打开「应用写入」看看是哪个进程写了多少。
- 下午那阵子掉电特别快？点面板右下角的时钟，回看当时的功耗曲线。

菜单栏的三个位置都能自己选。用 Mac mini 的话，可以试试 CPU 温度、内存占用和双行网速。

## 在自己的 Mac 上跑起来

装好 Xcode 和 Python 3，解压[源码包](https://github.com/Sinunl/WattLens-Community/releases)，在项目目录里打开终端，运行下面两行。

```zsh
./build.command
open "build/WattLens Community.app"
```

编译好的应用就在 `build` 文件夹里。下次直接双击就能打开。

<details>
<summary>在终端里看数据</summary>

```zsh
cli="build/WattLens Community.app/Contents/Helpers/wattlens"
"$cli" --monitor --samples 5
"$cli" --temperatures
"$cli" --disks
"$cli" --help
```

</details>

<details>
<summary>系统要求和快捷指令</summary>

应用支持 macOS 13 及以上。编译需要完整的 Xcode 和 Python 3.10 或更高版本。要是「快捷指令」里找不到 WattLens 的操作，可以用带团队标识的开发证书重新签名。

</details>

[读数说明](docs/MEASUREMENTS.md) · [隐私](PRIVACY.md) · [参与贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [测试](Tests/ValidationNotes.md)

WattLens 由 [Sinunl](https://github.com/Sinunl) 维护，采用 [Apache 2.0](LICENSE) 许可。[项目声明](NOTICE) · [第三方许可](THIRD_PARTY_NOTICES.md) · [数据来源](docs/DEPENDENCIES.md)

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)
