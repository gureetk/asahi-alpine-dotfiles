#!/bin/sh
# Display scale: how big everything on the screen is. Opened from labbar's control center and the
# desktop menu. The choice is saved in ~/.config/labwc/scale.conf.
#
#   scale.sh             pick a size
#   scale.sh 1.75        set it directly (175% works too)
#   scale.sh --restore   apply the saved size (labwc's autostart does this)

conf="${XDG_CONFIG_HOME:-$HOME/.config}/labwc/scale.conf"
default=1.5
sizes="1 1.25 1.5 1.75 2"

percent() { awk -v s="$1" 'BEGIN { printf "%d%%", s * 100 + 0.5 }'; }

# "150%" or "1.5" -> 1.5. Fails if it isn't a sensible scale.
parse() {
	echo "$1" | awk '
		!/^[0-9]+(\.[0-9]+)?%?$/ { exit 1 }
		{ s = /%/ ? $0 / 100 : $0 + 0; if (s < 0.5 || s > 4) exit 1; print s }'
}

# Screens that are on: one "<name> <scale>" line each
outputs() {
	wlr-randr | awk '
		/^[^ ]/ { name = $1; on = 1 }
		/^ +Enabled: no/ { on = 0 }
		/^ +Scale:/ { if (on) printf "%s %g\n", name, $2 }'
}

apply() {	# scale
	scale=$1
	# shellcheck disable=SC2046
	set -- $(outputs | cut -d' ' -f1)
	[ $# -gt 0 ] || return 1
	for name; do
		set -- "$@" --output "$name" --scale "$scale"
		shift
	done
	wlr-randr "$@"
}

set_scale() {
	if ! apply "$1"; then
		notify-send "Display scale" "It could not be changed to $(percent "$1")."
		exit 1
	fi
	printf '# Display scale. 1 = smallest, 2 = everything twice as big. Set by scale.sh.\nscale=%s\n' "$1" > "$conf"
	notify-send -t 2000 "Display scale: $(percent "$1")"
}

case "${1:-}" in
--restore)
	apply "$(parse "$(sed -n 's/^scale=//p' "$conf" 2>/dev/null)" || echo "$default")" ;;
"")
	now=$(outputs | awk 'NR == 1 { print $2 }')
	choice=$(for s in $sizes; do
		label=$(percent "$s")
		[ "$s" != "$default" ] || label="$label  (default)"
		[ "$s" != "$now" ] || label="$label  ✓"
		echo "$label"
	done | fuzzel --dmenu --index --no-sort --prompt "Display scale ❯ " --width 34 --lines 5) || exit 0
	set_scale "$(echo "$sizes" | cut -d' ' -f$((choice + 1)))" ;;
*)
	if ! scale=$(parse "$1"); then sed -n '5,7s/^# \{0,1\}//p' "$0" >&2; exit 1; fi
	set_scale "$scale" ;;
esac
