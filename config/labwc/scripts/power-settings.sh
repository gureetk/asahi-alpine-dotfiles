#!/bin/sh
# Power & sleep settings: when the screen turns off and when the Mac goes to sleep, separately for
# battery and plugged in. Opened from the desktop menu. Changes apply right away and are saved in
# ~/.config/labwc/power.conf.

conf="${XDG_CONFIG_HOME:-$HOME/.config}/labwc/power.conf"
minutes="1 2 3 5 10 15 20 30 45 60 0"

label() {	# a stored value, as shown in the menu
	case "$1" in
	0) echo "Never" ;;
	1) echo "1 minute" ;;
	60) echo "1 hour" ;;
	yes) echo "Yes" ;;
	no) echo "No" ;;
	*) echo "$1 minutes" ;;
	esac
}

name() {
	case "$1" in
	screen_off_on_battery) echo "Screen off on battery" ;;
	sleep_on_battery) echo "Sleep on battery" ;;
	screen_off_plugged_in) echo "Screen off when plugged in" ;;
	sleep_plugged_in) echo "Sleep when plugged in" ;;
	lock_screen) echo "Lock when the screen turns off" ;;
	esac
}

pick() {	# prompt, then fuzzel options. Prints the number of the chosen line, from 1.
	prompt=$1; shift
	index=$(fuzzel --dmenu --index --no-sort --prompt "$prompt ❯ " "$@") || return 1
	echo $((index + 1))
}

while true; do
	settings=$("${0%/*}/idle.sh" --settings)

	line=$(echo "$settings" | while IFS='=' read -r key value; do
		printf '%-32s %s\n' "$(name "$key")" "$(label "$value")"
	done | pick "Power & sleep" --width 48 --lines 5 --font monospace:size=11) || exit 0
	key=$(echo "$settings" | sed -n "${line}s/=.*//p")

	choices=$minutes
	[ "$key" != lock_screen ] || choices="yes no"
	line=$(for c in $choices; do label "$c"; done |
		pick "$(name "$key")" --width 40 --lines "$(echo "$choices" | wc -w)") || continue
	value=$(echo "$choices" | cut -d' ' -f"$line")

	{
		echo "# Power & sleep settings, in minutes (0 = never). Change them in the desktop menu, or"
		echo "# here. Changes made here apply after: pkill -USR1 -x idle.sh"
		echo "$settings" | sed "s/^$key=.*/$key=$value/"
	} > "$conf"
	pkill -USR1 -x idle.sh
	notify-send -t 2000 "$(name "$key"): $(label "$value")"
done
