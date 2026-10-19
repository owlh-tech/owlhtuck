# Touchpad swipes (3 fingers): design

## Intent

tuck on Linux stashes the focused window with a 4-finger swipe toward a side,
and brings it back with a swipe inward. The swipe is aimed: its angle picks
the height the window lands at (SPEC 6.3). tuck-win has had nothing for this
(`docs/WINDOWS.md`: "Windows owns the gestures"). The owner wants it on
Windows, on **3 fingers**, without jank, lag or input fighting with Windows.

Feasibility was proven on 2026-10-19 with a throwaway listen-only probe
(`tools/touch-probe/`, not committed). The probe read raw input from the
Precision Touchpad (a Pixart PIXA3854, 120 x 73 mm, 5 contacts, about 140 Hz,
the same mm per unit on both axes). Contacts arrive while another app has
focus. With Windows' 3-finger swipes on "Nothing", 20+ swipes caused no
foreground switch, no cursor movement and no wheel. The owner's aims came out
at about +40° for the top, +7° for the middle and -40° for the bottom, which
works with tuck's calibration.

## Goals

- A 3-finger swipe left or right, lifted, does what tuck's 4-finger swipe
  does (tuck `StashService.swipeAt`):
  - focused window on the stage: stash it on that side, at the height the
    angle aims at (`aimY`, SPEC 6.3: anchors 52°→0, 29°→0.14, 7°→0.5,
    -31°→0.86, -54°→1, ±3.5 % jitter);
  - focused window stashed, swipe toward the stage (a left stash swiped
    right, a right stash swiped left): unstash it, as Win+Alt+Return does
    (it fills the stage);
  - focused window stashed, swipe toward its own side: nothing.
- Nothing moves until the fingers lift. No live tracking, so nothing can lag.
- Zero fighting: tuck acts only while Windows' 3-finger swipes are set to
  "Nothing". Otherwise tuck stays silent and Settings says what to change.

## Non-goals

- 3-finger up, down, tap and pinch. tuck uses pinch for "stash others" and
  "unstash all"; on 3 fingers that can come later. Up and down stay free.
- Live window movement under the fingers.
- Touchpads that aren't Precision Touchpads (old Synaptics or ELAN drivers).
  They simply never report; nothing breaks.
- Changing Windows' touchpad settings for the user.
- The Mac app and the Linux side.

## Anti-goals (a failure even if it works)

- Any input swallowed, delayed or injected. tuck-win only listens: raw input
  with `RIDEV_INPUTSINK`, never `RIDEV_NOLEGACY`, no hook on the input path.
- Anything firing while Windows also acts on the same swipe.
- A palm, a 2-finger scroll, a fumble or a 4-finger swipe moving a window.
- Extra load on the low-level mouse hook's thread (Windows unhooks a slow
  hook).

## How it works

### Input: `src/Touchpad.{h,cpp}` (new)

Its own thread with a message-only window (the probe's setup), so the mouse
hook thread in `Hooks` is untouched. It registers for raw input on usage page
0x0D, usage 0x05 (touch pad), with `RIDEV_INPUTSINK`. It reads each report
with the HID parser (`hid.lib`), as the probe does:

- per device, cached by handle: the finger link collections (X, Y and
  contact id), the contact count collection, which collections report
  confidence, and mm per logical unit from the descriptor's physical extent
  (units cm or inch, exponent). Without a physical extent it falls back to
  logical units (angles may then be off; logged once).
- frames: a report with a contact count > 0 starts a frame of that many
  contacts; hybrid devices fill it over several reports. A contact counts
  when its tip switch is on and it is confident (not a palm).

The recognizer is a pure class (`SwipeRecognizer`, no Win32) fed frames of
contacts in mm, so it can be tested:

- **Palms** (contacts not confident) are ignored everywhere: they neither
  count as fingers nor block arming, so a resting thumb changes nothing.
- **Arms** only from no fingers down: after a swipe, or a touch that didn't
  become one, it waits until every finger has lifted (the probe saw ghost
  gestures from fingers lifting one by one).
- **Starts** when exactly 3 fingers are down within 200 ms of the first
  finger of that touch. A touch that is still at 1 or 2 fingers after 200 ms
  (moving the cursor, a 2-finger scroll) is spent until every finger lifts,
  so adding fingers to a scroll never turns it into a swipe.
- **Tracks** the centre's movement, summing per frame only when the same
  three contact ids are in both frames.
- **Spoiled** if a 4th contact ever touches during the gesture.
- **Ends** on the first frame with fewer than 3 down. 250 ms with no report
  **cancels** the gesture instead (a lost lift report; firing then could move
  a window while the fingers are still down) and waits for a full lift.
- **Fires** on a lift end only if not spoiled, the distance is ≥ 10 mm, and the
  angle `atan2(-dy, |dx|)` is within ±60° (horizontal). It reports
  `(dir, dx, dy)` with dx, dy in mm, y down. Vertical and short swipes
  report nothing.

When a swipe fires, `Touchpad` checks Windows' setting (below) and drops the
swipe unless 3-finger swipes are "Nothing". Then it calls its callback.
Backend posts that to the Qt thread as a signal `swipe(dir, dx, dy)`, like
the existing `hotkey`.

### Windows' setting

`HKCU\Software\Microsoft\Windows\CurrentVersion\PrecisionTouchPad`,
`ThreeFingerSlideEnabled`: 0 is "Nothing". The value is absent until the
user first changes the setting, and absent means Windows' default
(switching apps), so absent counts as not free. `Touchpad` reads it at each
fired swipe (cheap, and always current). Backend exposes it as a property
`threeFingerFree` (bool) plus `hasTouchpad` (a Precision Touchpad has
reported since start, or the key exists). It re-reads on the settings
window opening, so the hint is current.

### Stash logic: `qml/StashService.qml`, `qml/StashGeometry.js`

- `StashGeometry.js` gets `aimY(z, dx, dy, rnd)` back, copied from tuck's,
  and the header comment loses "the aimed swipes (aimY) are gone".
- `StashService.swipeAt(dir, dx, dy)`: tuck's logic on `_onActive`.
  Stashing goes through the same path as Win+Alt+H / L, so
  `stashAppWindows` (the app's other windows follow) applies to swipes too.
  The only difference is the landing height: `aimY` instead of the window's
  own centre, for the focused window only. The app's other windows land at
  their own centres, as with the hotkey. `stashActive` gets an optional `cy`
  for the focused window. `aimY` uses the focused window's zone (its
  record's monitor if stashed, else its own).
- Wired as `Backend.onSwipe` → `swipeAt`, and as the command `swipe <dir> <dx>
  <dy>` (so `tuck-win.exe swipe left -30 -10` can drive it without a
  touchpad, for testing).
- Mode off: nothing (`_onActive` already returns "off").

### Settings window

One card under Behaviour: "Touchpad swipes", text "Swipe with 3 fingers
toward a side to stash the focused window, back to bring it out."

- `threeFingerFree`: the card says it's on.
- Not free: the card says "Set Three-finger gestures > Swipes to Nothing in
  Windows' touchpad settings" and has a button opening
  `ms-settings:devices-touchpad`.
- No Precision Touchpad: the card is hidden.

No new tuck setting: the Windows setting is the switch.

## Docs

- `docs/WINDOWS.md` line 22: the row becomes "Trackpad swipes: 3 fingers,
  left and right only, aimed as on tuck; only while Windows' 3-finger swipes
  are set to Nothing. No pinch." with the reason (Windows keeps 4 fingers
  for desktops; 3 is free once set to Nothing; raw input can't swallow, so
  Windows' setting is the gate).
- `README.md`: a line under the keys table.
- SPEC.md: unchanged (the difference lives in WINDOWS.md).

## Tests

- `tests/tst_geometry.qml` (or the existing geometry test): `aimY` at the
  anchors, clamping past the ends, jitter bounds.
- A new Qt Test exe for `SwipeRecognizer`, built with `build.cmd test`:
  arming after full lift, 4th finger spoiling, palm ignored, the 250 ms
  timeout, short, vertical and diagonal edges, contact id changes
  mid-gesture, hybrid frames are the device layer's job (not tested here).
- By hand (the owner swipes, nothing injected): stash left and right at
  top, middle and bottom; unstash inward; Windows' setting back to default
  makes tuck silent and shows the hint.

## Left to the builder

- File layout inside `Touchpad.cpp` (device parsing vs. thread).
- How `hasTouchpad` is first known before any touch (the registry key's
  presence is enough).
- Wording polish in the settings card, following the existing cards.

## Calls I made (not discussed with the owner)

- 3-finger left and right only; up, down, tap and pinch do nothing.
- Swipes follow `stashAppWindows`, like the hotkeys.
- Windows' setting is the on/off switch; no tuck setting.
- Minimum distance 10 mm, horizontal within ±60°.
- 3 fingers must be down within 200 ms of the first; palms ignored.
- 250 ms without reports cancels rather than fires.
- With `stashAppWindows`, only the focused window is aimed.
- tuck's aim calibration as is; recalibrating comes later.
