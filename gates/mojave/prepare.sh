#!/bin/sh
# platform: macOS-only -- runs on Mojave 10.14, the design oracle
# gates/mojave/prepare.sh — the part of a Mojave measuring run that needs a
# person: run it in Terminal, answer what it asks (a few minutes), then leave
# the Mac to gates/mojave/run.sh. It checks or sets up, in order:
#   1. the Command Line Tools (clang): Apple's installer, if missing
#   2. Accessibility for Terminal (System Preferences, Security & Privacy)
#   3. Terminal may script System Events, Finder and each corpus app (one
#      "OK" each, asked by macOS as each is first scripted)
#   4. the Contacts and Calendars test data's helper may use them (two "OK"s)
# Safe to run again: what is already granted is not asked again.
set -u
H=$(cd "$(dirname "$0")/.." && pwd)
K=$(cd "$H/../.." && pwd)   # the kit (or the tree's top)
say() { printf '\n==> %s\n' "$*"; }
ok() { printf '    ok: %s\n' "$*"; }
case $(uname -r) in 1[0-7].*) echo "This needs macOS 10.14 or later." >&2; exit 2 ;; esac

say "1. Command Line Tools"
if xcode-select -p >/dev/null 2>&1 && /usr/bin/clang --version >/dev/null 2>&1; then
    ok "$(/usr/bin/clang --version | head -1)"
else
    echo "    Apple's installer will open: click Install, agree, and wait for it to finish."
    xcode-select --install >/dev/null 2>&1
    until xcode-select -p >/dev/null 2>&1 && /usr/bin/clang --version >/dev/null 2>&1; do sleep 10; done
    ok "$(/usr/bin/clang --version | head -1)"
fi

say "2. Accessibility for Terminal"
ax() { osascript -e 'tell application "System Events" to tell process "Finder" to get name of menu bar 1' >/dev/null 2>&1; }
if ax; then ok "granted"; else
    echo "    macOS may first ask whether Terminal may control System Events: click OK."
    echo "    Then, in the Security & Privacy pane that opens: click the lock, and tick Terminal"
    echo "    under Accessibility (add it with + from Applications > Utilities if it is not listed)."
    osascript -e 'tell application "System Events" to get name of first process' >/dev/null 2>&1
    open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    until ax; do sleep 3; done
    ok "granted"
fi

say "3. Scripting the apps: click OK each time macOS asks whether Terminal may control an app"
osascript -e 'tell application "Finder" to get name of startup disk' >/dev/null 2>&1 && ok Finder
# Only the apps the corpus scripts need a grant (its "osa" steps); a grant
# comes only from an event that asks for one: activate and quit pass without asking
sed -n 's/^ *osa tell application "\([^"]*\)".*/\1/p' "$H"/corpus/*.corpus | sort -u |
while IFS= read -r app; do
    case $app in Finder|"System Events") continue ;; esac   # Finder above, System Events below
    if osascript -e "tell application \"$app\" to count windows" >/dev/null 2>&1; then ok "$app"
    else echo "    not scriptable yet: $app (answer its question, then run this again)"; fi
    osascript -e "tell application \"$app\" to quit" >/dev/null 2>&1
done
osascript -e 'tell application "System Events" to tell appearance preferences to get dark mode' >/dev/null 2>&1 && ok "appearance (System Events)"

say "4. Contacts and Calendars test data: click OK for each, twice"
mkdir -p "$HOME/Library/Application Support/dmgate" /tmp/dmgate
export PIM_APP="$HOME/Library/Application Support/dmgate/dmgate-PIM.app" PIM_WAIT=600
if sh "$H/corpus/fixtures/pim.setup.sh" && sh "$H/corpus/fixtures/pim.teardown.sh"; then ok "dmgate-PIM may use Contacts and Calendars"
else echo "    the helper could not use Contacts or Calendars: tick dmgate-PIM in Security & Privacy > Privacy > Contacts and Calendars, then run this again"; exit 1; fi

say "5. A last check: Dark Mode on and off"
sh "$H/vm/native-dm.sh" dark >/dev/null && sleep 2 && sh "$H/vm/native-dm.sh" light >/dev/null && ok "switches"
date -u +%Y-%m-%dT%H:%M:%SZ > "$K/prepared.ok"
say "Prepared. Now paste the prompt into Claude Code and leave the Mac alone (it must stay logged in)."
