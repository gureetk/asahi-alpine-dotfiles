#!/bin/sh
# Dark or light style for apps. Used by "Dark style on/off" in the desktop menu.
#
#   appearance.sh dark|light
#   appearance.sh toggle     switch to the other one
#   appearance.sh --status   print dark or light
#
# Newer apps follow straight away. GTK 3 apps, LibreWolf among them, follow once they are started
# again. The desktop itself (bar, menus, title bars, notifications) stays dark.

# Keeps settings in ~/.config/glib-2.0/settings/keyfile, so the dconf service isn't needed.
export GSETTINGS_BACKEND=keyfile
schema=org.gnome.desktop.interface
gtk3="${XDG_CONFIG_HOME:-$HOME/.config}/gtk-3.0/settings.ini"

current() {
	case "$(gsettings get "$schema" color-scheme)" in
	*prefer-dark*) echo dark ;;
	*) echo light ;;
	esac
}

apply() {	# dark|light
	case "$1" in dark) prefer_dark=1 ;; light) prefer_dark=0 ;; esac
	if ! gsettings set "$schema" color-scheme "prefer-$1"; then
		notify-send "Dark or light style" "The setting could not be saved."
		exit 1
	fi
	sed -i "s/^gtk-application-prefer-dark-theme=.*/gtk-application-prefer-dark-theme=$prefer_dark/" "$gtk3"
	notify-send -t 2000 "Now using the $1 style"
}

case "${1:-}" in
dark | light) apply "$1" ;;
toggle) if [ "$(current)" = dark ]; then apply light; else apply dark; fi ;;
--status) current ;;
*) sed -n '4,6s/^# \{0,1\}//p' "$0" >&2; exit 1 ;;
esac
