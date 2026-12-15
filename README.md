# LarpNotch

Self-contained macOS app (`LarpNotch.app`) that brings Dynamic Island-style notch integration, concave bezel ears, expanded Live Activity widths, and persistent live settings to `MenuBarAgent` on Apple Silicon macOS (requires SIP disabled).

Also check out [LarpDot](https://larpdot.luminescent.dev) — a customizable Dynamic Island overlay for Android with music playback, live activities, and shareable presets.

<p align="center">
  <img src="docs/images/notch-docked.png" alt="LarpNotch docked to the top bezel with concave ears" width="520">
  <br>
  <sub>Docked to the top bezel with concave ears</sub>
</p>

## Settings

Click the notch icon in the menu bar to open LarpNotch. The main panel has quick toggles and width sliders. Drag a slider or use the arrow keys for precise changes. **Layout** contains padding, corner radii, and cursor settings. **Service** shows setup and status.

Click outside the panel to close it. Settings save automatically. Use **•••** to reset preferences or quit the settings app.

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

## GitHub releases

[Release Build](.github/workflows/release.yml) runs on pushes to `main`. Each commit in a push gets its own [macOS build and tests](.github/workflows/release-commit.yml). A failed build skips that commit’s release and leaves the others running.

Each release uses the tag `build-<first 12 characters of the commit SHA>` and includes `LarpNotch.zip` and `update.json`. Only the current tip of `main` is marked **Latest**. Rerunning the workflow skips already published releases.

For pushes larger than the [GitHub Actions matrix limit](https://docs.github.com/en/actions/reference/limits) of 256 commits, split the push into smaller batches. The workflow stops before publishing if the push exceeds that limit.

## Build & Run

```sh
make
make test
open build/LarpNotch.app
```

`make` builds the self-contained `build/LarpNotch.app` bundle containing `LarpNotch.dylib` and `LarpNotchDaemon` inside `Contents/Resources/`.

To install `LarpNotch.app` into `/Applications` and set up persistence from the app:
1. Copy `build/LarpNotch.app` to `/Applications/LarpNotch.app` (or run `make install`).
2. Open **LarpNotch** and click **Set Up…** under **Service** (no terminal scripts required).
3. Use the **Enable LarpNotch** toggle to turn LarpNotch on or off persistently across restarts and reboots.

Preferences are stored in `~/.config/larpnotch.json` (see `larpnotch.example.json`).

## Floating bubble rendering

With **Float Bubbles** and **Dock to Bezel** enabled, LarpNotch disables the shared blur that joins the two HUD backgrounds. This removes the liquid connection during separation. The original blur returns when floating mode is off or the second pill leaves the group.

<p align="center">
  <img src="docs/images/notch-floating-bubble.png" alt="Docked Live Activity with a detached floating secondary bubble" width="600">
  <br>
  <sub>Docked Live Activity with detached floating bubble</sub>
</p>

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
