# darkmode

Dark Mode for Mac OS X 10.9 Mavericks, as later macOS has it: the menu bar,
the Dock and the apps darkmode has proven go dark, and a switch changes every
open window in place.

## Requirements

- Mac OS X 10.9.5.
- [MIP](https://mavericksforever.com/#mip), the Mac Injection Platform for
  Mavericks, from Mavericks Forever. darkmode is a MIP plugin.

## How to build

    shipyard-cmake --preset x86_64 -B build-x86_64 -DDARKMODE_VERSION=0 && shipyard-cmake --build build-x86_64

on any host, with [shipyard](https://github.com/Mavergreen/shipyard). On 10.9,
`sh tests/vm-check.sh` builds and runs every test (MIP switched off); on a modern Mac,
`sh tests/host-test.sh` runs the host's.

## How to use

System Preferences ▸ General gains a Dark Mode row under Appearance: Light,
Dark or Auto, and "Show Dark Mode in menu bar", for a menu-bar item that
offers the same three. In a shell, as yourself (not with sudo):

    darkmode dark | light | auto | toggle | status

`auto` switches at sunset and sunrise (Dark Mode.app, started at login, does it).
Choosing light or dark by hand turns Auto off. Dark Mode asks for your location
when you turn Auto on; until you allow it, or without Location Services, it uses
the city chosen in Date & Time, else your time zone's. If you turn Auto on while
Location Services is off, and have not answered before, Dark Mode asks when
Location Services comes back on, as long as Auto stays on and you stay logged
in. If Auto was already on before Dark Mode.app first ran, it does not ask at
login: turn Auto off and on again to be asked.

## Apps that follow the system's appearance

An app written for later macOS can follow the system's Light or Dark by
itself. darkmode answers it as Mojave would, so it follows darkmode too: it
draws itself dark when you choose Dark, and switches as you do, open windows
included. darkmode leaves such an app's own look alone. Today that is
[Mavericks Paseo](https://github.com/Mavergreen/paseo) (which needs AquaWebKit:
see its own install notes) with its appearance set to System; others join as
their records in `proof/apps/` name it.

For developers trying an app darkmode has not proven yet:

    darkmode unproven on | off | status

With it on, every app you open afterwards gets both the answer and darkmode's
own painting, except that an app whose record says it paints itself (as
Paseo's does) gets the answer only. The menu bar, the Dock and Notification
Center keep darkmode's system look only, and sandboxed apps (TextEdit,
Preview, ...) do not see the setting.

## AppleScript

On 10.9, write:

    tell application "Dark Mode" to set dark mode to true

`get dark mode` and `set dark mode to not dark mode` work too, and
`set automatic to true` turns Auto on, which Mojave's own syntax cannot say.
Setting `dark mode` is a choice by hand: Auto turns off.

Mojave's own line, `tell application "System Events" to tell appearance
preferences to set dark mode to true`, runs on 10.9 only as a script compiled
on Mojave: darkmode answers it in System Events (MIP on, System
Events started after darkmode was installed). 10.9's AppleScript cannot
compile it from text, because it reads System Events' terms from a file that
says nothing of Dark Mode; written on 10.9, the same property is
`«property thme» of appearance preferences`.

## How to remove

    sudo mavergreen uninstall darkmode

turns everyone logged in back to Light first. Each user's own settings stay
behind, read by nothing once darkmode is gone (a third-party app written for
Yosemite's dark menu bar might still read the first); to remove them, as that
user:

    defaults delete -g AppleInterfaceStyle
    defaults delete -g AppleInterfaceStyleSwitchesAutomatically
    defaults delete dev.mavergreen.darkmode

## How it is proven

Each fix the payload makes is a named unit (`proof/fixes.json`, held to
`proof/CONTRACT.md`), and each app darkmode darkens has a record of the fixes
it needs (`proof/apps/`). The fixes are proved against a catalogue of controls
drawn in a harness (`gates/`), and the apps against a corpus driven on a 10.9
VM and scored by an analyzer, with native Dark Mode on Mojave as the oracle.

Mojave's own measurements are made by the tools in `gates/mojave/`,
`gates/reference.sh` and `reference/dump/`, and are not committed:
`reference/ARTIFACTS.md` says how to make each one.

## License

Public domain (CC0), with the WTFPL where that is not possible: see `LICENSE`.
