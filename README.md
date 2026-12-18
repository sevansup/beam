# Beam

**Win + P for your Mac.** A tiny menu-bar app that flips your display layout in one keystroke:
MacBook only, Duplicate, Extend, or monitor only. Built for a MacBook + ultrawide (Samsung Odyssey G9) setup
where you want to hand the big screen to another computer without unplugging anything.

![Switcher](docs/switcher-dark.png)

## Use it

| | |
|---|---|
| **Shortcut** | `⌃⌥P`. On a PC keyboard with Ctrl⇄Cmd swapped, that's **Win + Alt + P**. Change it in the menu. |
| **Cycle** | Hold the modifiers and tap **P** again to step through modes. Let go to apply, like ⌘-Tab. |
| **Keys in the switcher** | `←/→` move · `↩` apply · `1–4` jump straight to a mode · `esc` close |
| **Menu bar** | Click the ▭ icon for the same four modes, plus settings. |

### The modes

1. **MacBook only.** Turns the external display *off* (a soft disconnect, like unplugging it). Every window
   comes back to the laptop and the MacBook becomes main. If macOS refuses the disconnect, Beam falls back to
   Duplicate automatically. You can also force that fallback in Settings.
2. **Duplicate.** The external mirrors the MacBook.
3. **Extend.** Both screens, using *your* saved arrangement and resolutions. Pick which one is main
   (Odyssey or MacBook) in the menu.
4. **Monitor only.** Turns the laptop screen off.

> Typical flow: **Win+Alt+P → 1** before you switch the Odyssey's input to your PC. **Win+Alt+P → 3** when you come back.

Safety net: if every screen ever ends up off (for example, "Monitor only" and then the monitor drops out when you
switch its input), Beam turns the MacBook display back on by itself. A disconnect only lasts for your login
session: replugging or rebooting always brings the display back.

![Menu](docs/menu-dark.png)

## Automation

```bash
open beam://mac-only        # also: mirror, extend, extend-mac, external-only, switch, menu
/Applications/Beam.app/Contents/MacOS/Beam status
/Applications/Beam.app/Contents/MacOS/Beam selftest   # cycles every mode, then restores your layout
```

The `beam://` links work from Shortcuts, Raycast, Stream Deck, and similar tools.

## Build

Needs macOS 13+ and the Swift toolchain (Command Line Tools is enough).

```bash
./scripts/build.sh            # → build/Beam.app
./scripts/build.sh --install  # → /Applications/Beam.app, then launches it
```

## How it works

Arrangement, mirroring and resolution use the public CoreGraphics display-configuration API. The soft disconnect
uses the private `CGSConfigureDisplayEnabled` call, the same one BetterDisplay's "disconnect" uses. It's loaded
at runtime, so if a future macOS removes it, Beam falls back to mirroring. The global hotkey uses Carbon
`RegisterEventHotKey`, so **no Accessibility permission** is needed.
