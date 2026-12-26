#!/bin/sh
# Recent notifications, newest first. Opened by right-clicking the clock.
# The first entry brings a dismissed notification back on screen.

# `makoctl history` prints "Notification <id>: <summary>" and then "  App name: <app>".
# Newer notifications have higher ids.
recent=$(makoctl history | awk '
	/^Notification [0-9]+:/ {
		if (id) print id "\t" line
		id = $2 + 0
		sub(/^Notification [0-9]+: ?/, "")
		line = $0
	}
	/^  App name: / {
		app = substr($0, 13)
		if (app != "" && app != "notify-send") line = app "  —  " line
	}
	END { if (id) print id "\t" line }' | sort -rn | cut -f2-)

if [ -z "$recent" ]; then
	notify-send -t 2000 "No recent notifications"
	exit
fi

choice=$(printf '%s\n' "↺  Bring back a dismissed notification" "$recent" |
	fuzzel --dmenu --index --no-sort --prompt "Notifications ❯ " --width 50 --lines 12) || exit 0
[ "$choice" != 0 ] || makoctl restore
