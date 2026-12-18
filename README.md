# Beam

**Win + P for your Mac.** Switch your display layout in one keystroke: MacBook only, Duplicate, Extend, or
External only. Works with any external display, including several at once. Hand your big monitor to another computer
without unplugging anything.

![Switcher](docs/switcher-dark.png)

## Install

1. Download **`Beam-x.y.z.dmg`** from the [latest release](https://github.com/sevansup/beam/releases/latest).
2. Open it and drag **Beam** into **Applications**.
3. Open Beam. The first time, macOS will warn that it can't verify the developer, because Beam isn't notarized
   by Apple. To allow it:
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to Beam, *or*
   - run this once in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Beam.app
     ```

Beam needs **no permissions**: no Accessibility, no Screen Recording. Requires macOS 13 or later on a Mac laptop.

## Use it

| | |
|---|---|
| **Shortcut** | `⌃⌥P` by default. Change it in Settings. |
| **Cycle** | Hold the modifiers and tap **P** again to step through modes. Let go to apply, like ⌘-Tab. |
| **In the switcher** | `←/→` move · `↩` apply · `1–4` jump straight to a mode · `esc` close |
| **Menu bar / Dock** | Click the icon for the same four modes. Right-click the Dock icon for a quick menu. |

### The modes

1. **MacBook only.** Turns the external display(s) *off* (a soft disconnect, like unplugging it). Every window
   moves back to the laptop. If macOS won't allow the disconnect, Beam mirrors instead.
2. **Duplicate.** External displays mirror the MacBook.
3. **Extend.** All screens, restored to *your* saved arrangement and resolutions. Choose which display is main in
   Settings → Displays.
4. **External only.** Turns the laptop screen off.

> Sharing a monitor with a PC? Press **⌃⌥P → 1** before you switch the monitor's input, and **⌃⌥P → 3** when you
> come back.

### If a screen stays off

- Beam watches for "every screen is off" and turns the MacBook display back on by itself.
- Your shortcut keeps working even with no screen: press it, then **3** to Extend.
- A Beam disconnect only lasts until you log out. Restarting, or unplugging and replugging the display, always
  brings it back.

## Settings

![Settings](docs/settings-dark.png)

- **Open at login**, **Show in menu bar**, and **Show in Dock**. Turn both of the last two off to run Beam silently
  in the background. Open Beam again from Applications to get back to Settings.
- **Shortcut** recorder, plus optional PC key names (for PC keyboards with Ctrl and ⌘ swapped).
- **Displays**: which screen is main when extended, and whether "MacBook only" mirrors instead of disconnecting.
- **Updates**: Beam checks GitHub for new releases. It shows the version and release notes, and updates itself
  with one click.

## Automation

```bash
open beam://mac-only     # also: mirror, extend, extend-mac, external-only, switch, settings
/Applications/Beam.app/Contents/MacOS/Beam status
/Applications/Beam.app/Contents/MacOS/Beam selftest   # cycles every mode, then restores your layout
```

The `beam://` links work from Shortcuts, Raycast, Stream Deck, and similar tools.

## Build from source

Needs the Swift toolchain (Xcode Command Line Tools is enough).

```bash
./scripts/build.sh --install   # build and install to /Applications
./scripts/package.sh           # dist/Beam-x.y.z.dmg + .zip for a release
```

To publish a release, bump `VERSION`, run `package.sh`, then create a GitHub release tagged `vX.Y.Z` with the
`.dmg` and `.zip` attached. The built-in updater installs from the `.zip`.

## How it works

Arrangement, mirroring and resolution use the public CoreGraphics display-configuration API. The soft disconnect
uses the private `CGSConfigureDisplayEnabled` call, the same one BetterDisplay uses. It's loaded at runtime, so if
macOS ever removes it, Beam falls back to mirroring. The global hotkey uses Carbon `RegisterEventHotKey`, which is
why no Accessibility permission is needed.
