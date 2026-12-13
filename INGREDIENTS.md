# Build ingredients

| Ingredient | Source | Refresh |
| --- | --- | --- |
| darkmode's own source | This repository | darkmode is its own upstream |
| Packaging and Sparkle updater | Mavergreen/shipyard | Shipyard's install action supplies the shared tools |
| CoreFoundation, ApplicationServices, AppKit and the Objective-C runtime | Mac OS X 10.9.5 system frameworks | Supplied by the target OS |
| MIP's floor, the oldest MIP the package installs beside (MIP itself is not bundled) | Wowfunhappy/MIP, as Mavergreen/mavericksforever-mirror keeps it | `components/mip/version`: Renovate moves TAG, the pins bot fills SHA256, MIN is set by hand |

No upstream release notes: darkmode is its own upstream and records changes in its own release notes.

## Declared state

- upstream: UPSTREAM_VERSION
- mip: components/mip/version:MIN

## Versioning

- self-upstream-date

## Trust

- trust: none: darkmode makes no network connections

## Conformance deviations

- install-path:usr/share/mip/Bundles/DarkMode.bundle/*: MIP loads plugins only from /usr/share/mip/Bundles
