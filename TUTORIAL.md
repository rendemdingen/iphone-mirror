# Tutorial: setting up iPhone Mirror

Takes about 30–60 minutes the first time, mostly waiting for downloads. After that, it's one
double-click. Read the [downsides in the README](README.md#before-you-start-the-downsides) first.

You need: a Mac, an iPhone, a cable to connect them (only for the setup), a free Apple ID,
and roughly 15 GB of free disk space (Xcode + GStreamer).

---

## Part 1: Install the tools on the Mac

### 1.1 Homebrew
If you don't have it yet, install [Homebrew](https://brew.sh): paste the command from its
homepage into Terminal and follow what it says.

### 1.2 Xcode
1. Open the **App Store**, search **Xcode**, install it (it's big; this takes a while).
2. Open Xcode once. If it offers to download extra platforms (iOS Simulator etc.),
   you can skip them: iPhone Mirror runs on your real iPhone and doesn't need them.
3. In Terminal, run:
   ```zsh
   sudo xcode-select -s /Applications/Xcode.app
   ```
   (type your Mac password; nothing shows while you type).

### 1.3 Add your Apple ID to Xcode
Xcode → **Settings** → **Accounts** → **+** → **Apple ID** → sign in.
A free account is fine: it shows up as "*Your Name* (Personal Team)".

## Part 2: Prepare the iPhone

1. Connect the iPhone to the Mac with a cable and **unlock** it.
2. When the iPhone asks **"Trust This Computer?"**, tap **Trust** and enter your passcode.
3. Turn on **Developer Mode**: iPhone **Settings → Privacy & Security → Developer Mode → On**.
   The iPhone restarts; after it's back, unlock it and confirm **Turn On**.
   (If you don't see the switch: keep the iPhone plugged in, open Xcode → Window →
   Devices and Simulators once, then look again.)

## Part 3: Run the installer

In Terminal, in the iphone-mirror folder:
```zsh
./install.sh
```
It installs what's missing, downloads and builds the two open-source parts (WebDriverAgent
and UxPlay), finds your Apple ID team and your iPhone, and builds **iPhone Mirror.app**.
If it stops and asks you to do something (add your Apple ID, plug in the iPhone, …), do it and
press Return. You can run it again any time; it skips what's already done.

## Part 4: First start

1. Keep the iPhone **unlocked** and on the **same Wi-Fi** as the Mac.
2. Double-click **iPhone Mirror.app** (in the iphone-mirror folder; drag it to the Dock if you like).
3. The first time, the window may say the developer certificate isn't trusted. On the iPhone:
   **Settings → General → VPN & Device Management** → tap your Apple ID under
   "Developer App" → **Trust**. The app retries by itself.
4. macOS asks for two permissions. Allow both for **iPhone Mirror** in
   **System Settings → Privacy & Security**:
   - **Accessibility**: so it can keep the AirPlay window hidden behind its own window.
   - **Screen & System Audio Recording**: so it can show the AirPlay picture in its window.
   If macOS asks you to reopen the app, do so.

You should now see the iPhone's screen, and clicking in it taps the phone.

## Part 5: Turn on the smooth video (AirPlay)

On the iPhone: open **Control Center** → **Screen Mirroring** → choose **iPhone Mirror**.

The bottom bar of the app then starts with **"AirPlay ·"** and the picture becomes smooth.
To end it: **Stop AirPlay** in the app's bottom bar, or Stop Mirroring on the iPhone.

> ⚠️ Don't choose your Mac's own name in that list (e.g. "MacBook Air"): that's macOS's built-in
> receiver, which shows mirroring full screen and blocks the whole Mac until you stop it from
> the iPhone. To remove it from the list: Mac **System Settings → General → AirDrop & Handoff →
> AirPlay Receiver → Off**.

## Everyday use

1. Unlock the iPhone (same Wi-Fi as the Mac).
2. Open **iPhone Mirror.app**.
3. Optional: Screen Mirroring → **iPhone Mirror** for smooth video.

Controls: click = tap · click and hold = long press · drag = swipe · two-finger scroll = swipe ·
type = keyboard (needs a text field selected on the phone) · **Home** button or ⇧⌘H = home screen.

Quitting the app also stops the helper on the iPhone.

### Every 7 days (free Apple ID)
The signature runs out after 7 days. The app notices and re-signs by itself. If that fails,
plug the iPhone in once and reopen the app, or run `./start-wda.sh --resign`.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Window says "Unlock your iPhone" | Unlock it; the app continues by itself. |
| "Developer App Certificate is not trusted" | iPhone: Settings → General → VPN & Device Management → your Apple ID → Trust. |
| Stuck on "Starting WebDriverAgent…" | iPhone unlocked? Same Wi-Fi? Plug it in once with the cable and reopen the app. |
| "iPhone Mirror" isn't in the Screen Mirroring list | Make sure the app is open; wait ~10 s; same Wi-Fi as the Mac. |
| AirPlay picture stays black | Allow Screen & System Audio Recording for iPhone Mirror, then reopen it. |
| The AirPlay window shows up instead of hiding | Allow Accessibility for iPhone Mirror. |
| Taps don't do anything | Wait a second and tap again (the app reconnects after a restart). Lock Screen and Control Center can't be controlled. |
| An app freezes or closes | Heavy apps can still struggle with the automation helper running. Reopen the app on the phone. |
| Moved the folder and things broke | Run `./make-app.sh` again, then re-allow the two permissions (macOS treats a moved app as new). |
| Signing fails after 7 days | Plug the iPhone in, unlock it, run `./start-wda.sh --resign`. |

Logs for bug hunting: `~/Library/Logs/iPhoneMirror.log` and `~/Library/Logs/iPhoneMirror-uxplay.log`.

## Uninstall

1. Delete the iphone-mirror folder.
2. On the iPhone, delete the **WebDriverAgentRunner** app.
3. Optional: `brew uninstall gstreamer`, and turn Developer Mode off on the iPhone.
4. Optional: remove iPhone Mirror from System Settings → Privacy & Security → Accessibility and
   Screen & System Audio Recording.
