#!/bin/sh
# Screen-off, lock and sleep timers, with separate settings for battery and plugged in.
#
#   idle.sh              run the timers (labwc's autostart does this)
#   idle.sh --status     print the settings in use right now
#   idle.sh --settings   print every setting as key=value
#
# It runs swayidle and then sleeps. A USR1 signal makes it look again: power-settings.sh sends one
# after a change, and /etc/udev/rules.d/90-power-source.rules when the charger changes.

cfg="${XDG_CONFIG_HOME:-$HOME/.config}/labwc"
scripts="$cfg/scripts"
supplies="${SYS_CLASS:-/sys/class}/power_supply"

read_settings() {
	# In minutes, 0 = never. power.conf overrides these.
	screen_off_on_battery=5
	sleep_on_battery=15
	screen_off_plugged_in=10
	sleep_plugged_in=0
	lock_screen=yes

	[ -f "$cfg/power.conf" ] || return 0
	while IFS='= ' read -r key value; do
		case "$key" in
		lock_screen)
			case "$value" in yes | no) lock_screen=$value ;; esac ;;
		screen_off_on_battery | sleep_on_battery | screen_off_plugged_in | sleep_plugged_in)
			case "$value" in "" | *[!0-9]*) ;; *) eval "$key=$value" ;; esac ;;
		esac
	done < "$cfg/power.conf"
}

# "battery" or "plugged_in". A Mac without a battery counts as plugged in.
power_source() {
	battery=
	for supply in "$supplies"/*; do
		case "$(cat "$supply/type" 2>/dev/null)" in
		Mains) [ "$(cat "$supply/online" 2>/dev/null)" != 1 ] || { echo plugged_in; return; } ;;
		Battery) battery=yes ;;
		esac
	done
	if [ -n "$battery" ]; then echo battery; else echo plugged_in; fi
}

# Sets $wanted to what should be running now: "<power source> <screen off> <sleep> <lock>".
look() {
	read_settings
	if [ "$(power_source)" = battery ]; then
		wanted="battery $screen_off_on_battery $sleep_on_battery $lock_screen"
	else
		wanted="plugged_in $screen_off_plugged_in $sleep_plugged_in $lock_screen"
	fi
}

start_swayidle() {	# power source, screen off, sleep, lock
	lock=
	[ "$4" = no ] || lock="$scripts/lock.sh"
	screen_off=$2 sleep=$3
	set -- -w after-resume "$scripts/on-resume.sh"
	[ -z "$lock" ] || set -- "$@" before-sleep "$lock"
	[ "$screen_off" = 0 ] || set -- "$@" timeout $((screen_off * 60)) \
		"${lock:+$lock; }wlopm --off '*'" resume "wlopm --on '*'"
	[ "$sleep" = 0 ] || set -- "$@" timeout $((sleep * 60)) "loginctl suspend"
	swayidle "$@" &
	idle_pid=$!
}

case "${1:-}" in
"") ;;
--settings)
	read_settings
	for key in screen_off_on_battery sleep_on_battery screen_off_plugged_in sleep_plugged_in lock_screen; do
		eval "echo $key=\$$key"
	done
	exit ;;
--status)
	look
	echo "$wanted" | {
		read -r source off sleep lock
		echo "Power: $source. Screen off: $off min. Sleep: $sleep min (0 = never). Lock: $lock."
	}
	exit ;;
*) sed -n '4,6s/^# \{0,1\}//p' "$0" >&2; exit 1 ;;
esac

running=
idle_pid=
# Stopping swayidle is what ends the wait below, so a signal can't get lost in between.
trap 'look; [ "$wanted" = "$running" ] || kill "$idle_pid"' USR1
trap 'kill "$idle_pid"; exit' TERM INT

while kill -0 "$LABWC_PID" 2>/dev/null; do
	look
	if [ "$wanted" = "$running" ]; then
		# swayidle stopped by itself, so don't restart it in a tight loop, or after labwc ended
		sleep 5
		kill -0 "$LABWC_PID" 2>/dev/null || exit 0
	else
		# The old timers may have turned the screen off, and the new ones don't know that.
		[ -z "$running" ] || wlopm --on '*'
	fi
	running=$wanted
	# shellcheck disable=SC2086
	start_swayidle $running
	while kill -0 "$idle_pid" 2>/dev/null; do wait "$idle_pid"; done
done
