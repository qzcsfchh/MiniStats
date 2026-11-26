# MiniStats

English | [简体中文](README.zh-CN.md)

A lightweight, native macOS menu-bar system monitor. CPU, memory, network
throughput and disk I/O at a glance — with per-process detail one click away.
Pure Swift, zero third-party dependencies, no privileged helper.

<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="MiniStats app icon" />
</p>

## Features

- **Four menu-bar metrics** — CPU usage, memory pressure, network up/down
  rates and disk read/write rates, drawn as a compact fixed-width template
  image so the bar never jitters as values change.
- **Per-process detail popovers** — click any segment to see the top
  processes with live 2-second refresh, aggregate totals and aligned numeric
  columns. Long process names are truncated in place and reveal their full
  text on hover.
- **Process management** — terminate a misbehaving user process with the
  inline Kill button. System daemons, other users' processes and MiniStats
  itself are protected and show no button.
- **Configurable monitors** — right-click the bar to toggle each metric
  independently. Disabling a monitor immediately releases its sampler and
  stops every related system call (for example, `nettop` is never spawned
  while the network monitor is off).
- **Launch at login** — one checkmark in the settings menu registers the
  app with the system `SMAppService`, so MiniStats starts automatically
  after every login; no helper daemon or privileged installer required.
- **Menu-bar agent** — `LSUIElement` app with no Dock icon; the template
  rendering adapts automatically to light and dark menu bars.
- **Small and quiet** — ~15 MB resident memory, effectively 0% idle CPU.
- **Universal distribution** — separate Apple Silicon (`arm64`) and
  Intel (`x86_64`) disk images built from one SwiftPM package.

## Screenshots

> All process names shown below are synthetic and deliberately masked; no
> real process data leaves your machine.

### Menu bar

<p align="center">
  <img src="docs/screenshots/status-bar.png" alt="Menu bar segments" width="502" />
</p>

### Settings menu

<p align="center">
  <img src="docs/screenshots/settings-menu.png" alt="Right-click settings menu" width="360" />
</p>

### CPU detail

<p align="center">
  <img src="docs/screenshots/detail-cpu.png" alt="CPU per-process detail" width="380" />
</p>

### Memory detail

<p align="center">
  <img src="docs/screenshots/detail-memory.png" alt="Memory per-process detail" width="380" />
</p>

### Network detail

<p align="center">
  <img src="docs/screenshots/detail-network.png" alt="Network per-process detail" width="380" />
</p>

### Disk detail

<p align="center">
  <img src="docs/screenshots/detail-disk.png" alt="Disk per-process detail" width="380" />
</p>

## Requirements

- macOS 13 Ventura or later
- Apple Silicon or Intel Mac

## Install

1. Download the disk image matching your Mac from the
   [Releases](https://github.com/) page:
   - `MiniStats_arm64_<version>.dmg` — Apple Silicon
   - `MiniStats_x86_64_<version>.dmg` — Intel
2. Open the image and drag **MiniStats** into `Applications`.
3. Launch MiniStats; it appears only in the menu bar.

The app is ad-hoc signed. On first launch, if Gatekeeper blocks it, right-
click the app and choose **Open**, or allow it in
**System Settings → Privacy & Security**.

## Usage

- **Left-click** a menu-bar segment to open its per-process popover; click
  another segment to switch, click the same one to close.
- **Right-click** the bar to toggle monitors, enable **Launch at Login**,
  or quit the app. The current version is shown at the top of this menu.
- Hover a truncated process name to see its full path/name in a tooltip.
- Use the **Kill** button to send `SIGTERM` to one of your own processes.

## Build from source

Requirements: Xcode Command Line Tools and Swift 5.9+.

```sh
# Debug build and full unit-test suite
swift build
swift test

# Release bundles and compressed disk images for both architectures
./build.sh
```

`build.sh` regenerates the app icon, cross-compiles both architectures and
produces:

```
build/MiniStats_arm64.app
build/MiniStats_arm64_0.1.0.dmg
build/MiniStats_x86_64.app
build/MiniStats_x86_64_0.1.0.dmg
```

Useful overrides:

```sh
ARCHS="arm64" ./build.sh                         # single architecture
MARKETING_VERSION=1.2.3 BUILD_NUMBER=42 ./build.sh
```

The documentation screenshots are rendered headlessly by the test suite:

```sh
MINISTATS_GENERATE_SCREENSHOTS=1 swift test      # writes docs/screenshots/
```

Tagged pushes and manual workflow dispatches are published as GitHub
releases by the workflow in `.github/workflows/release.yml`.

## Privacy

MiniStats performs no network requests, collects no analytics and requires
no special permissions or entitlements. All readings come from public macOS
interfaces: `host_processor_info` / `host_statistics64`, IOKit storage
statistics, `getifaddrs`, libproc process information and the system
`nettop` utility for per-process network bytes.

## License

[MIT](LICENSE)
