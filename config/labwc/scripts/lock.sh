#!/bin/sh
# Locks the screen, unless it is locked already. The password ring is always visible, so it's
# obvious that the Mac is locked: type your password and press Enter.

for pid in $(pidof swaylock); do
	# A lock screen that already ended can still be listed for a moment, as a zombie.
	grep -q '^State:.*Z' "/proc/$pid/status" 2>/dev/null || exit 0
done
exec swaylock -f
