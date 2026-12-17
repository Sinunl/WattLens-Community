# WattLens Community

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)

[简体中文](README.md) · [Licenses](THIRD_PARTY_NOTICES.md) · [Dependency review](docs/DEPENDENCIES.md) · [Contributing](CONTRIBUTING.md)

WattLens is a local Mac monitor for macOS 13 and later. The current source release is 4.0.0 RC1, build 25. The default app requires no account, internet connection or administrator rights for monitoring. It uses its own preferences and history directory.

- Read battery charge and discharge, DC input, system load and USB-C negotiation. A positive battery value means charging. The default sampling target is two seconds. Hardware can refresh more slowly.
- Explore thermal sensors, fan speed, memory, network traffic, disk space, SMART data and per-process activity. Availability varies by Mac. Desktop Macs do not require a battery.
- Use the menu bar, desktop widgets, local history, charging tests, CSV, four Shortcuts actions and a command-line interface.
- Treat VID names and XIDs as identification hints. These readings cannot prove authenticity, certification or actual wall power.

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
