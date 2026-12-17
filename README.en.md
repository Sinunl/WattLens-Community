# WattLens Community

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)

[简体中文](README.md) · [Licenses](THIRD_PARTY_NOTICES.md) · [Dependency review](docs/DEPENDENCIES.md) · [Contributing](CONTRIBUTING.md)

WattLens is a local Mac monitor for macOS 13 and later. The current source release is 4.0.0 RC1, build 25. The default app requires no account, internet connection or administrator rights for monitoring. It uses its own preferences and history directory.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/overview-en-dark.webp">
    <img src="docs/screenshots/overview-en-light.webp" width="100%" alt="WattLens overview with battery power, temperatures, network traffic and disk activity">
  </picture>
</p>

<p align="center"><sub>Screenshots use sample data · <a href="#screenshots">Screenshots</a> · <a href="#local-build">Local build</a></sub></p>

- Read battery charge and discharge, DC input, system load and USB-C negotiation. A positive battery value means charging. The default sampling target is two seconds. Hardware can refresh more slowly.
- Explore thermal sensors, fan speed, memory, network traffic, disk space, SMART data and per-process activity. Availability varies by Mac. Desktop Macs do not require a battery.
- Use the menu bar, desktop widgets, local history, charging tests, CSV, four Shortcuts actions and a command-line interface.
- Treat VID names and XIDs as identification hints. These readings cannot prove authenticity, certification or actual wall power.

## Screenshots

<h3 align="center">From battery power to charging</h3>

<p align="center">The bars turn from orange to green when the charger connects. The Mac draws 38.3 W from the adapter, and the battery charges at 18.9 W.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/power-en-dark.webp">
    <img src="docs/screenshots/power-en-light.webp" width="100%" alt="Battery at 68% with a one-minute power chart and the available USB-PD profiles">
  </picture>
</p>

<h3 align="center">Menu bar and desktop cards</h3>

<p align="center">Choose what goes in your menu bar, from battery power to CPU temperature and network speed. Keep a desktop card nearby to see recent changes.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/widgets-en-dark.webp">
    <img src="docs/screenshots/widgets-en-light.webp" width="100%" alt="Menu bar settings alongside two sizes of desktop card showing charge and discharge history">
  </picture>
</p>

<h3 align="center">Temperatures and fan speeds</h3>

<p align="center">Pick the CPU, GPU or SSD to see its temperature over time. Click the curve to pin a reading.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/thermal-en-dark.webp">
    <img src="docs/screenshots/thermal-en-light.webp" width="100%" alt="A 15-minute CPU temperature chart with a marked peak, two fan speeds and individual sensor readings">
  </picture>
</p>

<h3 align="center">SSD activity and health</h3>

<p align="center">Check live read and write speeds. Compare two readings from the same SSD to see new writes and media errors.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/storage-en-dark.webp">
    <img src="docs/screenshots/storage-en-light.webp" width="100%" alt="APFS space, live transfer rates, changes in writes and NVMe health counters for an internal SSD">
  </picture>
</p>

<h3 align="center">Power over time</h3>

<p align="center">Look back over a week, a month or a year. Each blue bar spans the lowest and highest readings in that interval. The purple line follows the average.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/history-en-dark.webp">
    <img src="docs/screenshots/history-en-light.webp" width="100%" alt="System power over several days, with gaps for missing samples and total energy use below">
  </picture>
</p>

## Local build

Select a recent full Xcode with a Swift 6 toolchain. Install Python 3.10 or later. Build on macOS using zsh. Tools use the host architecture. The default build uses bundled sources and local signing.

```zsh
python3 Tools/audit.py
./build.command
python3 Tools/audit.py --app "build/WattLens Community.app"
cli="build/WattLens Community.app/Contents/Helpers/wattlens"
"$cli" --compatibility
"$cli" --monitor-json --samples 5
open "build/WattLens Community.app"
```

Ad hoc builds are for local testing. System Shortcuts registration may require team signing. Keep Gatekeeper enabled. See [verification](Tests/ValidationNotes.md), [privacy](PRIVACY.md), [security](SECURITY.md) and [release checks](docs/RELEASING.md).

Original work is distributed under [Apache 2.0](LICENSE). Preserve the [NOTICE](NOTICE) and [third-party terms](THIRD_PARTY_NOTICES.md). No activation is required.
