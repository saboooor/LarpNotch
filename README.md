# LarpNotch

Self-contained macOS app (`LarpNotch.app`) that brings Dynamic Island-style notch integration, concave bezel ears, expanded Live Activity & Now Playing widths, Siri & Spotlight notch integration, and live settings to `MenuBarAgent` on Apple Silicon macOS.

Also check out [LarpDot](https://larpdot.luminescent.dev) — a customizable Dynamic Island overlay for Android with music playback, live activities, and shareable presets.

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/notch-docked.png" alt="LarpNotch docked to the top bezel with concave ears" width="420">
      <br><sub>Docked to the top bezel with concave ears</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/notch-floating-bubble.png" alt="Docked Live Activity with detached floating bubble" width="420">
      <br><sub>Detached floating secondary bubble</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/notch-now-playing.png" alt="Expanded Now Playing Live Activity in the notch" width="420">
      <br><sub>Expanded Now Playing width</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/notch-spotlight.png" alt="Siri and Spotlight Search or Ask pill in the notch" width="420">
      <br><sub>Siri &amp; Spotlight in the notch</sub>
    </td>
  </tr>
</table>

## Requirements

- **Apple Silicon Mac** (`arm64e`) with a built-in notch display
- **macOS 27.3 (26C60)** (private framework hooks target this build; incompatible builds safely no-op)
- **System Integrity Protection (SIP) disabled** — required so `LarpNotchDaemon` can attach `LarpNotch.dylib` to `MenuBarAgent`

To disable SIP:
1. Shut down your Mac, then press and hold the power button to enter **macOS Recovery**.
2. Open **Utilities → Terminal** and run `csrutil disable`.
3. Restart normally. Verify anytime with `csrutil status`.

If you launch `LarpNotch.app` while SIP is still enabled, it displays an in-app notice explaining what is required instead of failing silently.

## Install

### Option 1: GitHub Releases (Recommended)

1. Download the latest `LarpNotch` zip from [**Releases**](https://github.com/saboooor/LarpNotch/releases/latest) and unzip it.
2. Move `LarpNotch.app` into `/Applications`.
3. Open `LarpNotch.app`. Because the app is ad-hoc signed, macOS Gatekeeper may block the first launch — open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to `LarpNotch`.
4. Click the notch icon in the menu bar, open **Service**, and click **Set Up…** to install the background service (no terminal scripts required).

### Option 2: Build from Source

```sh
make
make test
open build/LarpNotch.app
```

`make` builds the self-contained `build/LarpNotch.app` bundle with `LarpNotch.dylib` and `LarpNotchDaemon` inside `Contents/Resources/`. To install directly into `/Applications` and set up persistence from the terminal, run `make install`.

To build a verified release archive (`build/LarpNotch-v1.0.0-arm64e.zip`) after running the full local and portable test suites:

```sh
make release
```

## Settings

Click the notch icon in the menu bar to open LarpNotch. The main panel has quick toggles and width sliders. Drag a slider or use the arrow keys for precise changes. **Layout** contains padding, corner radii, and cursor clamping settings. **Service** manages setup, status, restarts, and one-click revert.

Click outside the panel to close it. Preferences save automatically to `~/.config/larpnotch.json` (see [larpnotch.example.json](larpnotch.example.json)). Use **•••** to reset preferences, revert/unload, or quit the settings app.

<table>
  <tr>
    <td align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-main-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/images/settings-main-light.png">
        <img src="docs/images/settings-main-dark.png" alt="LarpNotch main settings panel" width="250">
      </picture>
      <br><sub><b>Main</b></sub>
    </td>
    <td align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-layout-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/images/settings-layout-light.png">
        <img src="docs/images/settings-layout-dark.png" alt="LarpNotch layout settings panel" width="250">
      </picture>
      <br><sub><b>Layout</b></sub>
    </td>
    <td align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-service-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/images/settings-service-light.png">
        <img src="docs/images/settings-service-dark.png" alt="LarpNotch service settings panel" width="250">
      </picture>
      <br><sub><b>Service</b></sub>
    </td>
  </tr>
</table>

## One-Command Revert

To immediately unload LarpNotch and restore stock macOS behavior without uninstalling, either click **Service → Revert / Unload…** (or **••• → Revert / Unload…**) in `LarpNotch.app`, or run:

```sh
python3 -c 'import json,pathlib; p=pathlib.Path.home()/".config/larpnotch.json"; d=json.loads(p.read_text()) if p.exists() else {}; d["enabled"]=False; p.parent.mkdir(parents=True,exist_ok=True); p.write_text(json.dumps(d,indent=2)+"
")' && launchctl kickstart -kp "gui/$(id -u)/com.apple.MenuBarAgent" && (launchctl kickstart -kp "gui/$(id -u)/com.apple.campo" 2>/dev/null || true) && (killall MediaRemoteUIService 2>/dev/null || true) && rm -f /tmp/NotchIsland.dylib /tmp/LarpNotch.dylib
```

To completely remove the background LaunchDaemon, installed support binaries, and `LarpNotch.app`:

```sh
sudo /Applications/LarpNotch.app/Contents/MacOS/LarpNotch --uninstall && rm -rf /Applications/LarpNotch.app
```

(Or click **Service → Uninstall…** inside `LarpNotch.app` and drag `LarpNotch.app` to the Trash.)

## How It Works

LarpNotch ships as three components bundled inside `LarpNotch.app`:

1. **`LarpNotch.app` (Menu Bar UI & Setup Helper)** — SwiftUI Control Center panel that edits `~/.config/larpnotch.json` (mirrored to `/tmp/larpnotch.json` for sandboxed hosts), posts Darwin reload notifications (`com.local.larpnotch.reload`), and performs self-contained `--install` / `--uninstall` setup without external scripts.
2. **`LarpNotchDaemon` (LaunchDaemon)** — Lightweight background watchdog installed at `/Library/Application Support/LarpNotch/LarpNotchDaemon`. When enabled, it attaches `LarpNotch.dylib` to `com.apple.MenuBarAgent` and `com.apple.campo` (`Siri AI`) via `launchctl debug` + `kickstart`, with crash-loop backoff protection. When disabled, it restarts both services cleanly in stock mode.
3. **`LarpNotch.dylib` (Runtime Hooks)** — Process-gated constructor (`src/Entry.m`) that only activates in explicitly matched hosts:
   - **`MenuBarAgent`**: Hooks `NSScreen` safe-aperture HUD geometry (`src/ScreenHooks.m`), Swift `SystemApertureMetricsRequest` expanded widths (`src/ExpandedWidth.m`), bezel-docked concave ears and floating bubble separation (`src/CornerHooks.m`), and optional bottom screen corner overlays (`src/ScreenCornerOverlay.m`).
   - **`Siri AI`**: Adjusts Spotlight / Siri notch presentation (`src/SpotlightHooks.m`) when toggled on.
   - **`MediaRemoteUIService`**: Strictly verifies the exact expected 5-instruction `286.0` constant sequence in `NowPlayingUI` before patching (`src/NowPlayingHooks.m`), safely no-oping with a clear log on unrecognized macOS builds.
   - **`WindowServer` (strictly opt-in)**: Never loaded automatically and defaults to `bottomCornersNative: false`. Only activates if the user explicitly copies and runs the opt-in attach command from **Service → WindowServer** (`src/WindowServerHooks.m`).

## GitHub releases

[Release Build](.github/workflows/release.yml) runs on pushes to `main`. Each commit in a push gets its own [macOS build and tests](.github/workflows/release-commit.yml). A failed build skips that commit’s release and leaves the others running.

Each release uses the tag `build-<first 12 characters of the commit SHA>` and includes `LarpNotch.zip` and `update.json`. Only the current tip of `main` is marked **Latest**. Rerunning the workflow skips already published releases.

For pushes larger than the [GitHub Actions matrix limit](https://docs.github.com/en/actions/reference/limits) of 256 commits, split the push into smaller batches. The workflow stops before publishing if the push exceeds that limit.

## Floating bubble rendering

With **Float Bubbles** and **Dock to Bezel** enabled, LarpNotch disables the shared blur that joins the two HUD backgrounds. This removes the liquid connection during separation. The original blur returns when floating mode is off or the second pill leaves the group.

Run `make test-bubble-render` on a Mac with Metal to compare two offscreen Core Animation scenes. The test uses separate pill and bubble layers with an 8-point gap and holds the primary corner at its full radius to reproduce the transition. It checks that the control joins, the floating version stays separated, both shapes remain visible during motion, and replacement filters are restored. It does not capture the screen or restart any services.

## Logs

```sh
/usr/bin/log stream --style compact --level info --predicate 'subsystem == "com.local.larpnotch"'
```

The `_isSafeAperture` hook logs and preserves the native result. Only screens with a positive top safe-area inset qualify for HUD frame replacement. It preserves the original `_notchFrame`. Each of the three HUD frame getters uses that notch rectangle when its own result equals `CGRectZero` or `forceHUDFrame` is true. Empty or invalid replacement geometry falls back to the original.

## Now Playing layout test

`nowPlayingWidth` defaults to 408 points. It currently controls only the [offscreen SwiftUI test](tests/NowPlayingLayout.swift). The dylib still activates only in MenuBarAgent. Changing this value has no effect on the live media service.

The test results use an estimated 55-point cover and a 16-point inset with a 208-point notch. Widening the outer frame from 286 to 408 points kept 32 points of overlap in the fixture. Giving the inner stack the same 408-point width left 29 points of clearance. The log is from the test executable. The framework's fixed inner width is a separate constraint from the MenuBarAgent scene request.

## Expanded activity width

`expandedWidth` specifies rendered points and defaults to 440. A matching fixed 374-point expanded request at scale 0.8 receives 440 / 0.8 = 550 layout points by default. On this Mac the affected activity reported a 408-point frame and clipped content at 440. The local configuration uses 408 / 0.8 = 510 layout points for that reason. A value of 299.2 restores the original nominal width at this scale. Values must be positive, finite and at most 1024. Requests with no obstruction or a target no wider than the obstruction pass through unchanged.

[ExpandedWidth.m](src/ExpandedWidth.m) interposes the imported Swift SystemApertureMetricsRequest initializer. It replaces the expanded item's width dimension before construction, preserving scale, position, margin, height, the other roles and the separate list item. The runtime method encodings and width disassembly are from build 26C60. Private framework interfaces may change. Recheck the isolated integration tests after updating the OS.

The width-ready log confirms setup. The first matching request logs the actual dimension read back after the setter. Now Playing on the tested Mac requested a dynamic 208–408 point range, scale 1 and a 210 × 40 point obstruction. A 386-point dynamic minimum still yielded a 286-point scene. For this combination the experiment now requests a fixed expanded width capped at 408 points, reserving up to 99 points per side. Other expanded native activities with identical metrics, including a Clock timer, can also widen. Compact and minimal requests are unchanged. To check the fixed-width change, expand the same mirrored activity that previously wrapped.

Entry.m handles the host guard and startup. Config.m parses settings. ScreenHooks.m owns Objective-C replacement and first-call logging. No ControlCenter modifications or persistent injection are included.

---

# Phase 1 — macOS 27.3 (26C60), arm64e

Run from the project directory with Xcode selected.

```sh
python3 scripts/discover.py
mkdir -p reports
python3 scripts/inspect_methods.py > reports/methods.txt
```

The scanner records direct dependencies with otool, inspects the hosts with nm, strings and dyld_info, and demangles Swift symbols. It prefers matching extracted binaries under cache and falls back to dyld_info imports, exports, C strings and selector references from the installed cache. Use matching OS builds. The helper enumerates direct Objective-C instance methods within its own process. The saved disassembly excerpts are specific to this build and are separate from the scanner.

The initial scan covered 106 unique linked images across four apps, including ActivityKit. No full cache extraction was attempted with only 2.1 GiB available. Once space permits, the [upstream extractor](https://github.com/keith/dyld-shared-cache-extractor#usage) supports this workflow.

```sh
brew install keith/formulae/dyld-shared-cache-extractor
mkdir -p ./cache
dyld-shared-cache-extractor /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_arm64e "$PWD/cache" /usr/lib/dsc_extractor.bundle
python3 scripts/discover.py --all-extracted
```

## Evidence

- ControlCenter contains ControlCenterApp.LiveActivitiesController, LiveActivitiesStatusItemsController, LiveActivityStatusItem, LiveActivityWindow and LiveActivityBackgroundView. The last class implements -layout. It imports WidgetRenderer.InProcessJindoActivityInstanceView and ActivityUIServices.SystemApertureMetricsRequest.
- NotificationCenter imports SkyLight safe-aperture transaction functions. SystemUIServer links ControlCenter.framework. Neither showed the same presentation classes.
- MenuBarAgent imports ActivityKit.ActivityPresentationOptions.ActivityPresentationDestination.systemAperture and calls ActivityUIServices.SystemApertureMetricsRequest.init(obstructionSize:obstructionTopMargin:expandedMetricsRequest:compactLeadingMetricsRequest:compactTrailingMetricsRequest:minimalMetricsRequest:). Call sites show the three center HUD frame queries, _isSafeAperture and _notchFrame. Addresses are unslid.
- Host metadata shows MenuBarCore.CenterHUDPrimaryInertZoneModelComponent, CenterHUDPrimaryCompactZoneModelComponent, CenterHUDPrimaryExpandedZoneModelComponent, MenuBarLiveActivitySizingComponent and LiveActivityController in MenuBarAgent. No direct Objective-C methods appeared for those five classes. DisplayApertureStyle, hardwareApertureStyle, containerRestingFrame, restingFrame and restingCornerRadius appear as strings. Their names alone do not establish selectors.
- Runtime method encodings verify NSScreen and MBCenterHUDPrimaryTakeoverDisplayConfigurationXPC geometry. The XPC class carries rectangles. The producer of the resting rectangle remains unverified.
- Framework evidence includes the following exact install names. These identify cache images and may have no standalone file on disk.

| Image | Evidence |
| --- | --- |
| `/System/Library/Frameworks/ActivityKit.framework/Versions/A/ActivityKit` | System Aperture presentation destination |
| `/System/Library/PrivateFrameworks/ActivityUIServices.framework/Versions/A/ActivityUIServices` | SystemApertureMetricsRequest, obstructionSize, obstructionTopMargin, compactLeadingMetricsRequest, compactTrailingMetricsRequest |
| `/System/Library/PrivateFrameworks/WidgetRenderer.framework/Versions/A/WidgetRenderer` | InProcessJindoActivityInstance and InProcessJindoActivityInstanceView |
| `/System/Library/PrivateFrameworks/MenuBarClient.framework/Versions/A/MenuBarClient` | MBCenterHUDPrimaryTakeoverDisplayConfigurationXPC |
| `/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit` | NSScreen |
| `/System/Library/PrivateFrameworks/ControlCenter.framework/Versions/A/ControlCenter` | _ControlCenterDeviceSupportsCenterHUD, DeviceSupportsDynamicIsland string, ControlCenterFeature.AVLiveActivity and ControlCenterFeature.LiveActivitiesQFA |
| `/System/Library/PrivateFrameworks/MediaRemote.framework/Versions/A/MediaRemote` | _MRDeviceSupportsSystemAperture |
| `/System/Library/PrivateFrameworks/TelephonyUtilities.framework/Versions/A/TelephonyUtilities` | _TUDeviceHasDynamicIsland |
| `/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight` | _SLSDisplayIsSafeAperture, _SLSTransactionSetSafeApertureOverride and _SLSTransactionSetSafeApertureSpaceReveal |

The ControlCenter capability function caches its result. No direct import of that C function was found in MenuBarAgent. No observed selector or C export has been established as the deciding hardware gate. Static evidence does not establish how the UI renders on this display.
