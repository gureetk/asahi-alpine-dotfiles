#!/bin/sh
# What a short press of the power button does: put the Mac to sleep. swayidle locks the screen
# first. (Holding the button still forces the Mac off; that's the Mac itself.)
#
# The press that wakes the Mac can arrive just after it wakes, so presses in the first seconds are
# ignored. Otherwise waking it with the button would send it straight back to sleep.

woke=$(cat "$XDG_RUNTIME_DIR/labwc-resumed-at" 2>/dev/null || echo 0)
[ $(($(date +%s) - woke)) -ge 5 ] || exit 0

loginctl suspend
