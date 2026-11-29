# iPhone Mirror

See and control your iPhone from your Mac: a live picture of the iPhone's screen in a window,
and your mouse, trackpad and keyboard control the phone.

- **Smooth video** (about 55–60 fps) through AirPlay screen mirroring.
- **Control**: click = tap, click and hold = long press, drag = swipe (as fast as you drag),
  two-finger scroll = swipe (one scroll = next TikTok/Reel), typing goes into the focused text field.
- **Portrait and landscape**: turn the phone on its side and the window turns with it.
- **Wi-Fi**: no cable needed after the first setup.
- **No region lock**: it doesn't use Apple's own "iPhone Mirroring" feature (which isn't
  available everywhere, for example in the EU), so it works anywhere in the world.
- **Free**: a free Apple ID is enough.

> **Quick start:** `./install.sh`, then open **iPhone Mirror.app**.
> Step-by-step guide: **[TUTORIAL.md](TUTORIAL.md)**.

## Before you start: the downsides

This is a hobby project, not a finished product. Know what you're getting:

- **There is delay.** The picture lags roughly a tenth to a quarter of a second behind the
  phone, and touches take about as long to arrive. Fine for scrolling and apps, not for
  fast games. Without AirPlay (the backup video) it's slower and choppier (≤ 30 fps).
- **The iPhone's battery drains faster.** The phone is constantly encoding video for AirPlay
  and running a test-automation helper (WebDriverAgent) in the background.
- **The iPhone can get warmer than normal**, for the same reasons, especially during long
  sessions.
- **It isn't perfect and can still crash sometimes.** WebDriverAgent can stop and need a
  restart, a touch can occasionally get lost, and very heavy apps can still freeze or be
  closed by iOS. Reopening the app usually fixes it.
- **Only tested on a Mac.** It only runs on macOS, and it has only been tested on one setup:
  macOS 27.2 on an Apple Silicon MacBook, Xcode 27.2, and an iPhone 16 Pro on iOS 27.2.
  Other Macs, iPhones and iOS versions may work but haven't been tried.
- **Free Apple ID = re-sign every 7 days.** Apple lets free accounts run their own apps for
  7 days. The app re-signs WebDriverAgent by itself when that runs out, but the iPhone has
  to be reachable from Xcode then (plugging it in always works).
- **Some screens can't be controlled**: the Lock Screen and Control Center are limited by
  Apple's automation framework. Unlock the phone first.
- **Needs a big install**: full Xcode (several GB) and GStreamer (about 1 GB).
- **Same Wi-Fi only**: the Mac and iPhone have to be on the same network.

## How it works

| Part | What it does |
|---|---|
| **iPhone Mirror.app** (this repo, Swift) | The window you use. Shows the picture, turns clicks/scrolls/keys into touches. |
| **[WebDriverAgent](https://github.com/appium/appium-ios/tree/main/packages/webdriveragent)** (Appium, downloaded by the installer) | Runs on the iPhone and performs the touches and typing. Built with Xcode and signed with your Apple ID. Includes a small fix from `patches/`. |
| **[UxPlay](https://github.com/FDH2/UxPlay)** (downloaded and built by the installer) | An AirPlay receiver on the Mac. The iPhone mirrors its screen to it ("iPhone Mirror"); the app shows that picture. |

Why not the Mac's built-in AirPlay receiver? On recent macOS it shows mirroring as a full-screen
system dialog that blocks the whole Mac, so iPhone Mirror runs its own receiver instead and keeps
its window hidden behind the app.

## Install

Requirements: a Mac (Apple Silicon or Intel), [Homebrew](https://brew.sh), Xcode from the App Store,
an iPhone with a cable for the first setup, and a (free) Apple ID.

```zsh
git clone <this repo> iphone-mirror
cd iphone-mirror
./install.sh
```

The installer checks Xcode, installs the Homebrew packages, downloads and builds WebDriverAgent and
UxPlay, finds your Apple ID team and iPhone, signs WebDriverAgent and builds the app. It tells you
when you need to do something on the iPhone. Details: [TUTORIAL.md](TUTORIAL.md).

Your personal settings (Apple signing team, iPhone ID, bundle IDs) are detected automatically and
saved in `config.local.sh`, which is git-ignored and stays on your Mac.

## Files

| File | |
|---|---|
| `install.sh` | One-time setup (safe to run again). |
| `make-app.sh` | Rebuilds `iPhone Mirror.app` after code changes. |
| `start-wda.sh` | Starts WebDriverAgent on the iPhone (the app does this itself). `--resign` re-signs. |
| `build-uxplay.sh` | Builds UxPlay into `uxplay-build/`. |
| `mirror.sh` | Old USB-cable mode for the terminal (needs `brew install libimobiledevice`). |
| `config.sh` | Detects your settings; yours are saved in `config.local.sh`. |
| `patches/wda-airplay-touch.patch` | WebDriverAgent fix: AirPlay mirroring counts as a second screen, which made WDA switch to its foldable-iPhone touch mode and fail every tap. |
| `Sources/` | The Mac app. |

Logs: `~/Library/Logs/iPhoneMirror.log` and `~/Library/Logs/iPhoneMirror-uxplay.log`.

## Credits and licenses

This project (the app, scripts and docs in this repository) is under the [MIT License](LICENSE).
The `patches/` file changes WebDriverAgent and falls under WebDriverAgent's BSD-3-Clause license.

- WebDriverAgent by Appium (originally Facebook), BSD-3-Clause.
- UxPlay by F. Duncanh and contributors, GPL-3.0.

Neither is included in this repository; the installer downloads them from their official sources.
iPhone, AirPlay, Mac and Xcode are trademarks of Apple Inc. This project isn't affiliated with Apple.
