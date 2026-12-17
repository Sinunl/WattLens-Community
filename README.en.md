# WattLens Community

[简体中文](README.md) · [Download source](https://github.com/Sinunl/WattLens-Community/releases) · [Report an issue](https://github.com/Sinunl/WattLens-Community/issues)

The charger says 65 W. How much of that actually reaches the battery?

I built WattLens because I wanted to see that number in my Mac’s menu bar. Along the way I added temperatures, network speeds and disk activity. When the Mac starts running hot, I can open **Apps** to see what’s keeping it busy.

## Put battery power in the menu bar

Open the WattLens panel, click the gear in the bottom left and choose **Net battery** for the first slot.

A reading of `+12.0 W` means the battery is charging. Unplug the cable and you might see `−8.0 W` as the Mac draws power from the battery. WattLens takes a reading every two seconds by default.

You can see a negative number even while plugged in. If your Mac needs more power than the charger can supply, the battery makes up the difference. Put **AC input** and **System draw** in the other two slots to see it happen.

## A few things to try

- Swapping cables? Open **Tests** and run a charging test with each cable, keeping the charger the same.
- If your SSD is busy, open **App writes** to see how much each process has written.
- To look back at a sudden drop in battery level, click the clock in the bottom right of the panel and find that stretch of time.

On a Mac mini, try filling the three slots with CPU temperature, memory usage and network speeds.

## Run it on your Mac

Install Xcode and Python 3, unpack the [source archive](https://github.com/Sinunl/WattLens-Community/releases) and run these commands in the project directory.

```zsh
./build.command
open "build/WattLens Community.app"
```

Next time, open the app in the `build` folder.

<details>
<summary>Readings in Terminal</summary>

```zsh
cli="build/WattLens Community.app/Contents/Helpers/wattlens"
"$cli" --monitor --samples 5
"$cli" --temperatures
"$cli" --disks
"$cli" --help
```

</details>

<details>
<summary>System requirements and Shortcuts</summary>

WattLens runs on macOS 13 or later. Building it takes a full Xcode installation and Python 3.10 or later. If the actions don’t appear in Shortcuts, try signing the app with a development certificate that includes your team ID.

</details>

[Measurements](docs/MEASUREMENTS.md) · [Privacy](PRIVACY.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Tests](Tests/ValidationNotes.md)

Maintained by [Sinunl](https://github.com/Sinunl). Licensed under [Apache 2.0](LICENSE). [Notice](NOTICE) · [Third-party licenses](THIRD_PARTY_NOTICES.md) · [Data sources](docs/DEPENDENCIES.md)

[![Community CI](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml/badge.svg?branch=main)](https://github.com/Sinunl/WattLens-Community/actions/workflows/community.yml)
