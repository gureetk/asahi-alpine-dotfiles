#!/bin/sh
# Do Not Disturb on/off. Bound to Ctrl+N.

if makoctl mode | grep -qx do-not-disturb; then
	makoctl mode -r do-not-disturb >/dev/null
	notify-send -t 2000 "Notifications on"
else
	makoctl mode -a do-not-disturb >/dev/null
fi
pkill -USR1 -x labbar	# updates the bell in the bar
