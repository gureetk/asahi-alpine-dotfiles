#!/bin/sh
# Changes the volume or brightness and shows a pop-up with the new level. The pop-up is a mako
# notification, so nothing extra stays running. Used by the Mac keys and by labbar.
#
#   osd.sh volume [up|down|mute]
#   osd.sh brightness [up|down]
#   osd.sh keyboard [up|down]     keyboard backlight
#
# Without the second word it only shows the level, which is how labbar calls it.

sink=@DEFAULT_AUDIO_SINK@

popup() {	# icon text percent
	# The icon goes in the body, because mako only allows markup there.
	notify-send -a osd -u low -t 1500 -h string:x-canonical-private-synchronous:osd -h "int:value:$3" \
		"$2" "<span font_family='Font Awesome 7 Free,Font Awesome 6 Free' font_weight='900'>$1</span>"
}

# Font Awesome icons
icon_muted=$(printf '\357\232\251')
icon_silent=$(printf '\357\200\246')
icon_low=$(printf '\357\200\247')
icon_high=$(printf '\357\200\250')
icon_sun=$(printf '\357\206\205')
icon_keyboard=$(printf '\357\204\234')

# Changes a light through elogind, which allows it without root rights, and sets $percent.
light() {	# class name-pattern lowest-percent step-percent up|down|""
	for device in "${SYS_CLASS:-/sys/class}/$1"/*; do
		# shellcheck disable=SC2254
		case "${device##*/}" in $2) break ;; esac
		device=
	done
	[ -r "$device/brightness" ] || exit 0	# this Mac has no such light
	level=$(cat "$device/brightness")
	max=$(cat "$device/max_brightness")
	step=$(((max * $4 + 99) / 100))
	case "$5" in
	up) level=$((level + step)) ;;
	down) level=$((level - step)) ;;
	esac
	lowest=$(((max * $3 + 99) / 100))
	[ "$level" -ge "$lowest" ] || level=$lowest
	[ "$level" -le "$max" ] || level=$max
	if [ -n "$5" ]; then
		dbus-send --system --print-reply --dest=org.freedesktop.login1 \
			/org/freedesktop/login1/session/auto org.freedesktop.login1.Session.SetBrightness \
			"string:$1" "string:${device##*/}" "uint32:$level" >/dev/null || exit 1
	fi
	percent=$(((level * 100 + max / 2) / max))
}

case "${1:-}" in
volume)
	case "${2:-}" in
	up) wpctl set-mute "$sink" 0; wpctl set-volume -l 1.0 "$sink" 5%+ ;;
	down) wpctl set-mute "$sink" 0; wpctl set-volume "$sink" 5%- ;;
	mute) wpctl set-mute "$sink" toggle ;;
	esac
	volume=$(wpctl get-volume "$sink")	# "Volume: 0.45" or "Volume: 0.45 [MUTED]"
	percent=$(echo "$volume" | awk '{ printf "%d", $2 * 100 + 0.5 }')
	case "$volume" in
	"") exit 1 ;;
	*MUTED*) popup "$icon_muted" "Muted" 0 ;;
	*)
		icon=$icon_high
		[ "$percent" -ge 50 ] || icon=$icon_low
		[ "$percent" -gt 0 ] || icon=$icon_silent
		popup "$icon" "Volume $percent%" "$percent" ;;
	esac ;;
brightness)
	# Stops at 1%, because the screen may be black at 0
	light backlight '*' 1 5 "${2:-}"
	popup "$icon_sun" "Brightness $percent%" "$percent" ;;
keyboard)
	light leds '*kbd_backlight*' 0 10 "${2:-}"
	popup "$icon_keyboard" "Keyboard light $percent%" "$percent" ;;
*)
	sed -n '5,7s/^# \{0,1\}//p' "$0" >&2
	exit 1 ;;
esac

# Tells the bar about a change it didn't make itself
[ -z "${2:-}" ] || pkill -USR1 -x labbar
