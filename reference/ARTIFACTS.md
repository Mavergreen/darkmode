# Reference artifacts: made by our tools, never committed

What native Dark Mode looks like is measured, not copied: these files are
outputs of the tools beside them, run on a Mac with native Dark Mode. They
are not committed (they capture Apple's UI); `artifacts.list` names them,
and `.gitignore` keeps them out. When one is needed and missing, make it
again with its tool. Everything that reads one says `regenerate:` and the
command below when it is absent, and carries on without it.

| Artifact | Tool and command | Where it runs |
|---|---|---|
| `gates/reference/macos-<ver>.txt` | `sh gates/reference.sh` | macOS 10.14+ (Mojave is the oracle) |
| `reference/catalogues/macos-<ver>.dark` | `sh reference/dump/capture.sh` | macOS 10.14+ |
| `reference/mojave-10.14/controls/`, `bar/`, `apps/`, `apps-macos-<ver>.txt`, `settings.txt` | `sh gates/mojave/kit.sh`, then on the Mojave VM `sh run.sh` (catalogue, reference, bar, native) | a 10.14.6 VM |
| `gates/reference/apps-macos-<ver>.txt` | copy of `reference/mojave-10.14/apps-macos-<ver>.txt`, made by `gates/native.sh` | a 10.14.6 VM |
| `gates/reference/appearance-macos-<ver>.txt` (what each level answers about its appearance, light and dark, and the events of a switch) | the `regenerate:` lines in `docs/surveys/2026-12-appearance.md`: `gates/appearance-probe.m` compiled on that Mac with `/usr/bin/clang` and its own SDK (not a CMake target there), run with `--switch` | macOS 10.14+ |
| `docs/surveys/<survey>/*.png` (screenshots a survey describes; its text carries what they showed) | the survey's own `regenerate:` line | the VM the survey names |
| `gates/widgets/<widget>-normal.png` (the catalogue's pinned entries: 10.9's CoreUI artwork, as TextEdit's format bar draws it) | `OUT=<dir> sh gates/corpus.sh textedit` on the host, then copy `<dir>/textedit/widgets/<widget>-normal.png` into `gates/widgets/` | the 10.9 VM, driven from the host |

What reads them, and what it does without them:

- the catalogue's pinned entries (`it_catalogue`, `gates/harness.m`): skipped, each naming its artwork.
- `proof/records check` and `allow`: without the catalogue reference, catalogue entry names in
  `fixes.json` go unchecked; without the apps reference, a proven record fails (it has nothing to
  be held to).
- the `DarkMode.bundle` target, `tests/vm-check.sh` and `proof/check-records.sh`: run `records check` as above.
- `gates/check-reference.sh` (host): skipped.
- `it_appearance`'s `matches_mojave` (`gates/reference/appearance-macos-<ver>.txt`): skipped, saying
  `regenerate:` with the probe's command.

The bars a proven record is held to (`margin`, `noise`, `ceiling`) are decisions, not
measurements: they live in `proof/apps-bars.txt`, committed.
