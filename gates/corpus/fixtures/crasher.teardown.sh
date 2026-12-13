#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# removes the crasher, its crash reports and its dialog (killing
# UserNotificationCenter, only when our crasher crashed: setup refused to
# start over anyone else's alert)
pkill -9 -x dmgate-Crasher 2>/dev/null
ls "$HOME"/Library/Logs/DiagnosticReports/dmgate-Crasher_*.crash >/dev/null 2>&1 && killall UserNotificationCenter 2>/dev/null
rm -rf /tmp/dmgate/dmgate-Crasher.app /tmp/dmgate/crasher.m
rm -f "$HOME"/Library/Logs/DiagnosticReports/dmgate-Crasher_*.crash
exit 0
