#!/bin/sh
# Power menu. Bound to Ctrl+Shift+E.

choice=$(printf '%s\n' "Lock" "Suspend" "Log out" "Reboot" "Shut down" |
	fuzzel --dmenu --prompt "Power ❯ " --lines 5 --width 18) || exit 0

case "$choice" in
"Lock") exec "${0%/*}/lock.sh" ;;
"Suspend") loginctl suspend ;;	# swayidle locks before sleeping
"Log out") labwc --exit ;;
"Reboot") loginctl reboot ;;
"Shut down") loginctl poweroff ;;
esac
