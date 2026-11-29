# refdump — native Dark Mode reference capture

Dumps macOS's *resolved* Dark Mode (`NSAppearanceNameDarkAqua`) semantic + system
colors, plus best-effort effective material colors, as a catalogue file.

## Easiest: capture.sh (on a modern Mac — 10.14+)

    cd work/darkmode/reference/dump && ./capture.sh

Compiles `refdump.m`, runs it, and writes `../catalogues/macos-<version>.dark`
(named by this Mac's OS version). Over the NFS-shared repo the file appears on the
10.9 box automatically. Run it on each Dark-Mode Mac you have:
- **Tahoe (26)** → `macos-26.x.dark` (modern comparison)
- **Mojave (10.14, earliest Dark Mode — our fidelity target)** → `macos-10.14.x.dark`
  (a VM or old machine works; if none is available, bootstrap from a published
  dark-appearance NSColor table and refine later.)

## Manual alternative

    clang -framework Cocoa -o refdump refdump.m
    ./refdump > macos-<version>.dark   # then move into ../catalogues/

## Notes
- Materials are approximate: 10.9 cannot reproduce vibrancy, so we record the
  effective flat color sampled from an `NSVisualEffectView`. If a material line is
  missing, `refdump` printed an "unsampled" warning to stderr — acceptable.
- The color set matches what the 10.9 loader (`ds_reference`) and report tool
  (`covreport`) consume.

## ribbon.swift — controls, not just colours

`refdump` records colours; a format bar (TextEdit's ruler, Mail's, Pages-style
ribbons) needs the controls themselves. `swift ribbon.swift /tmp/rib` rebuilds
10.9 TextEdit's format bar from the same AppKit controls and draws it in Aqua and
DarkAqua. macOS 26.5.2, device RGB: bar 0.118; popup and segmented faces 0.188;
combo field 0.086 with a light outline; selected segment 0.290; titles and glyphs
light; colour wells keep their swatch colour (black stays black, with a light ring).
