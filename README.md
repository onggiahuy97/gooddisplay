# MonitorToggle

A macOS menu bar app that turns external displays on and off. That's all it does.

It's a minimal stand-in for the one BetterDisplay feature I actually use — the
per-display toggle — without the resolution, brightness, colour and HDR machinery.

## Build

Requires macOS 13+ and a Swift 5.9 toolchain (Xcode 15 or newer).

```sh
./build.sh
open build/MonitorToggle.app
```

`build.sh` compiles a release binary, assembles `build/MonitorToggle.app`, and
signs it ad-hoc. The bundle is gitignored, so build it after cloning.

## Use

A 🖥 icon appears in the menu bar. Clicking it lists your displays:

```
✓ Studio Display
✓ VG27AQ3A
  ─────────
  Quit
```

A checkmark means the display is on. Click a name to toggle it. There is no
window and no Dock icon.

- Windows do **not** return to their original positions when a display comes
  back. macOS rearranges them when a screen disappears and won't undo it.
- The last remaining active display can't be switched off.
- Quitting restores every display that was switched off.
- Displays don't stay off across a restart — a dark screen at login, before the
  app has launched, would be worse than the alternative.

### AirPods listening mode

When AirPods with noise cancellation are connected, the menu also lists
Off / Noise Cancellation / Transparency / Adaptive under the headphones' name.
The app uses the private `setListeningMode:` on `IOBluetoothDevice`
(1 Off, 2 Noise Cancellation, 3 Transparency, 4 Adaptive). macOS doesn't
report the current mode to a freshly launched process, so no mode is checked
until you pick one from this menu.

## How it works

The app calls `CGSConfigureDisplayEnabled`, a private CoreGraphics function, to
tell WindowServer to stop driving a display. The panel then drops to standby on
its own, because it's no longer receiving a signal. Nothing is sent to the
monitor over DDC and no power is switched, which is why this also works on an
Apple Studio Display.

Two details make it more than a one-line call:

**A disabled display vanishes.** `CGGetOnlineDisplayList` stops returning it the
moment it's off, so there's no supported way to find it again and switch it back
on. The app also reads the private `CGSGetDisplayList`, which keeps reporting it.

**That list contains ghosts.** It also reports displays that aren't physically
present, and they're identical, flag for flag, to one that was just disabled. So
the app doesn't guess: it records which displays *it* turned off and only offers
to restore those. The record is keyed by vendor/model/serial rather than display
ID, because display IDs change.

Display names are cached for the same reason — a disabled display has no
`NSScreen`, so there's nothing left to read a name from.

## Caveats

Private APIs carry the usual risk: they're undocumented and Apple can change or
remove them in any macOS release. Verified working on macOS 27.0.1 with an Apple
Studio Display and an ASUS VG27AQ3A.

The ad-hoc signature is fine on the machine that built it, but Gatekeeper will
object if you move the bundle to another Mac.
