# Expanded Live Activity widths on macOS 27.3 (26C60)

## Now Playing

The expanded media view sets its own width to **286 pt**. The SwiftUI body of `NowPlayingUI.NowPlayingActivitySurface` applies a frame around the stack of activity session views. The frame has an explicit width and unspecified height. The view is hosted by MediaRemoteUIService. The scene's AppKit log identifies `NowPlayingUI.NowPlayingActivityContainerSurface` for scene 892175F1.

Both observations below belong to activity 6EEE22A4 on a display with a 208 × 37.5 pt notch. The requested obstruction was 210 × 40 pt and the scale was 1.

| Scene | Expanded range sent by MenuBarAgent | Size reported by client |
| --- | --- | --- |
| 31BB5243 | 208–408 pt | 286 × 157.5 pt |
| 892175F1 | 386–408 pt | 286 × 157.5 pt |

At 286 pt the centered view has 39 pt of space on either side of the physical notch. The screenshot suggests an inset of about 16 pt and artwork about 55 pt wide. At 386 pt each side would have 89 pt. Increasing the minimum did not move the artwork. Neither observation tested a fixed 408 pt request for Now Playing.

## Other widths

The 100 captured MenuBarAgent metric messages cover nine activity IDs and include repeated requests across roles. The only fixed list or expanded request below 386 pt in those messages is **374** at 0.8 scale (299.2 pt). The list and expanded roles share the constant in the [MenuBarAgent sizing logic](expanded-sizing.asm). The 510-unit override yields 408 pt for the expanded role. The list role retains 374. The 260 pt list and 208 pt expanded values on the native path are dynamic minima. These captures do not expose all compact and minimal request fields, or the private layouts of every activity provider.

The separate `NowPlayingLeadingActivitySurface.body` builds a `FlippingArtworkView` and selects a square of 16 or 20 pt based on two layout values. Those sizes apply to compact leading artwork. They do not set the expanded panel width.

## Evidence

The [scene log](artwork-scene.log) records the second request and result. The [earlier requests](fitted-metrics.txt) show the original range. The local arm64e NowPlayingUI framework has UUID 19AE7FC9-0E33-369A-A429-27AFAA5A10EC. Its exported `NowPlayingActivitySurface.body.getter` contains the following frame arguments. The first two instructions construct the double 286.0 (0x4071e00000000000).

```asm
0x2A1816E6C   mov      x0, #0xe00000000000
0x2A1816E70   movk     x0, #0x4071, lsl #48
0x2A1816E74   mov      w1, #0x0
0x2A1816E78   mov      x2, #0x0
0x2A1816E7C   mov      w3, #0x1
0x2A1816E80   bl       0x2a80b6d20
```
