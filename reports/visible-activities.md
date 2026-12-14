# Simultaneous Live Activities on macOS 27.3 (26C60)

MenuBarAgent created three distinct integrated minimal scenes at 00:17:30 on December 14, 2026. The last foreground state for each through 00:17:35 local time was as follows.

| Activity | Minimal scene | Foreground |
| --- | --- | --- |
| 6EEE22A4 | AAB0B9FA | Yes |
| A54086B6 | 6CD5F7F5 | Yes |
| 73E737C0 | 9775F707 | No |

The same activity may have leading, trailing, minimal and expanded scenes. Only different activity IDs count here. These logs establish the observed outcome. They do not give the reason for the third activity's background state.

## Local Swift metadata

The arm64e MenuBarAgent image (UUID 27E0A7C7-DDDC-32A3-9AFB-001A9C680FE6) contains the following field types, resolved from Swift field records and chained fixups.

- `CenterHUDMultiZoneModel.primary` holds one `CenterHUDPrimaryZoneModel`.
- `CenterHUDMultiZoneModel.adjunct` holds one optional `CenterHUDStandardZoneModel`. `AdjunctSelection` stores a single element ID and content item.
- `CenterHUDComposedTargetState.accessories` holds an ordered dictionary keyed by content item ID with values of type `CenterHUDAccessoryContentItem`. The same collection type appears in `CenterHUDClientElementExpandedContentList` and `CenterHUDClientElement.CampoContentList`. I found no evidence of automatic routing of extra independent Live Activities to these accessories.
- `CenterHUD.AdjunctAdmissionPolicy` has three Boolean fields, `admitsEveryElement`, `admitsAVModuleAnchored` and `admitsSystemInitiatedElements`. The separate `maximumLiveActivitiesPerApp` field does not establish a global visible slot count.

The model supports a primary and an optional secondary presentation. A third simultaneous activity would need a separate presentation path or a change to that model. The evidence does not establish a configurable global count or an absolute limit for every presentation mode.
