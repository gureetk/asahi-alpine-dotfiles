#!/bin/sh
# Runs right after the Mac wakes from sleep (swayidle after-resume).

# So that the power button press that woke the Mac doesn't put it back to sleep (power-button.sh)
date +%s > "$XDG_RUNTIME_DIR/labwc-resumed-at"

# The idle timer may have turned the screen off
wlopm --on '*'
