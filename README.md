# darkmode

Dark Mode for Mac OS X 10.9 Mavericks, as later macOS has it: the menu bar,
the Dock and the apps darkmode has proven go dark, and a switch changes every
open window in place.

## Requirements

- Mac OS X 10.9.5.
- [MIP](https://mavericksforever.com/#mip), the Mac Injection Platform for
  Mavericks, from Mavericks Forever. darkmode is a MIP plugin.

## How to use

    darkmode dark | light | toggle | status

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
