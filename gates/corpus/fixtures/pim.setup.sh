#!/bin/sh
# platform: macOS-only -- runs on the 10.9 VM, in its Aqua session
# dmgate- contacts and a dmgate-Calendar with events in the week of
# 10 March 2025: see pim.teardown.sh
exec sh "$(dirname "$0")/pim.teardown.sh" setup
