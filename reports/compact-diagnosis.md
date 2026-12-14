# Passive Live Activity classification • macOS 27.3 (26C60)

The strongest finding is a policy condition that the current test enables. The first-call log shows the hook changing NSScreen._isSafeAperture from 0 to 1. With nonempty center HUD rectangles, MenuBarAgent treats the display as having center HUD hardware. For this combination its classifier skips passive standard elements. An active alert takes another path.

## Evidence from the timer

The [visibility timeline](clock-visibility.txt) links the four Clock scenes to timer 3D509331. All four were initially backgrounded. At 23:47:06.169 the alert was requested and at 23:47:06.175 its expanded scene entered the foreground. The [hook log](oneshot.log) records the original values and the forced Boolean.

A compact-format unified-log search with info and debug enabled covered MenuBarAgent and ControlCenter from 23:39:06 to 23:47:06 exclusive on December 13, 2026, local time. The search included the requested type names, aperture and HUD terms, compact, minimal, inert, obstruction, margin, fit, space, width, suppression and the timer ID. The [matching scene and sizing records](compact-prealert.txt) show four requests with a 210 × 40 point obstruction and −1 point margin. I found no explicit policy decision, named aperture-style diagnostic or failure to fit. The system banner size updates belong to separate scenes. The logs do not expose per-frame classification options.

## Static trace

Source image is the arm64e slice of /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent, UUID 27E0A7C7-DDDC-32A3-9AFB-001A9C680FE6. Addresses are unslid. [Instruction excerpts](compact-routing.asm) come from dyld_info. [Swift field names](compact-fields.txt) come from relative type and field descriptors. Metadata offsets are slots holding field offsets, not byte offsets into instances. Function roles are inferred from the stripped binary.

1. At 0x100322CDC–0x100322DFC nonempty HUD geometry leads to the centerHUD variant. It packs 0x40 with a separate low capability bit. At 0x100322EF8 the display initialization path reads the result of the wrapper that calls _isSafeAperture at 0x1003235A8.
2. The shared eligibility helper at 0x100202EC8 is called in routing for activities (0x100017780) and banners (0x100018AEC). Its return value 2 also skips center HUD component work at 0x100318514. That general exclusion does not explain the successfully rendered expanded alert. I did not find direct imports of _SLSDisplayIsSafeAperture or _ControlCenterDeviceSupportsCenterHUD in this host.
3. A separate helper at 0x100202E7C checks whether the hardware style byte masked with 0xC0 equals 0x40. Only in that case does it return Display.Storage.isSafeAperture. Otherwise it returns false.
4. At 0x1001D28C4, bit 0 of CenterHUDClassificationOptions is set if menuBarHidden, isDisplayCaptured, or that helper is true. inExpose independently contributes 4. At 0x1001D27C0 and 0x1001D3FC4, the same safe-aperture predicate also prevents isInteractive from being set. See the stores into the root state machine input at 0x1001D2824 and 0x1001D2830.
5. The options pass from the root state machine into target-state determination at 0x1001EEAB8–0x1001EEB18, then into the classifier at 0x1000DF598 or 0x1000DF6E0. The classifier saves the options at 0x1000A61B4.
6. At 0x1000A6954 standard passive content gets a zero event tag. The alert path at 0x1000A6834 sets 0x4000. At 0x1000A6968–0x1000A6980 the classifier skips the element if (options & 1) and ((event & 0xC000) == 0). The skip at 0x1000A69E8 goes to the next iteration at 0x1000A6D48. Other hidden reasons are checked separately. Passing this branch does not guarantee foreground presentation.
7. The LiveActivityPolicyEngine input includes preferredVisibilityMode and alertArrivedAt. A separate selection path at 0x1003C6FE8 handles the selected identifier. Compact and inert model construction calls 0x10012F5CC and 0x10013A538 respectively. Neither direct body compares floating-point dimensions against a notch threshold. This does not exclude constraints elsewhere in the layout helpers.

## Scope of the conclusion

The Boolean branch is statically verified. Its execution for this timer is inferred from the logged input and timeline. A controlled comparison preserving the native safe-aperture Boolean while keeping all HUD frame responses identical would isolate this factor. That comparison has not been run. No hooks, preferences, service configuration or boot settings were changed for this investigation.
