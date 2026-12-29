<p align="center"><img src="Icons/final-plain.png" width="128" alt="Basalt icon"></p>

# Basalt

**English** · [Русский](README.ru.md)

Play your Windows Steam games on an Apple silicon Mac. Free, no ads, no telemetry.

![Home screen](Screenshots/en-home.png)

| ![Game library](Screenshots/en-library.png) | ![Game page](Screenshots/en-game.png) |
| --- | --- |

- Installs everything with one button
- Shows your whole Steam library, no Steam for Mac needed
- Estimates FPS before you install, shows the real number after you play
- Supports DirectX 9–12

**Requires:** M1 or newer, macOS 26, 8 GB of free space, a Steam account.

## Start

1. Download Basalt from [Releases](https://github.com/apathywoke/Basalt/releases), unzip it, move it to Applications and open it. The first time macOS will block it, see [below](#first-launch).
2. Click **Start** and wait for the setup.
3. Sign in to Steam in its own window. Basalt never sees your password.
4. Pick a game and play.

DirectX 12 games also need Apple's free Game Porting Toolkit 3.0. Basalt shows where to get it.

## First launch

Basalt is not notarized by Apple, so macOS stops it once:

1. Open Basalt and click **Done** in the warning.
2. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Basalt.
3. Confirm with your password or Touch ID.

Do this only for a copy downloaded from this page.

## Limits

This is an early version, and not every game runs. Games with strict anti-cheat (EasyAntiCheat, BattlEye) don't work. Only Steam is supported so far.

## Build

```bash
scripts/build-app.sh
```

Needs Swift 6.2. The app appears in `build/`.

---

Built on [Wine](https://www.winehq.org), [Gcenx's macOS builds](https://github.com/Gcenx/macOS_Wine_builds) and [DXMT](https://github.com/3Shain/dxmt). Not affiliated with Valve, Apple or Microsoft.

Licensed under [GPL-3.0](LICENSE). The `Engine` folder is under [LGPL-2.1 or later](Engine/LICENSE), see its [notice](Engine/NOTICE.md).
