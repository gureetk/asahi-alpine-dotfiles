#!/bin/sh
# Tests the finished desktop. Run it in the terminal of the desktop, as ./install.sh check.
# It changes nothing.

failed=0

ok() { printf '  \033[32mOK\033[0m    %s\n' "$1"; }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; failed=$((failed + 1)); }

check() {	# text, then a command that succeeds when all is well
	text=$1; shift
	if "$@" >/dev/null 2>&1; then ok "$text"; else bad "$text"; fi
}

running() { pidof "$1"; }
started() { rc-service "$1" status; }
exists() { [ -e "$1" ]; }
file_has() { grep -q "$2" "$1"; }

# Asks elogind if this user may do something without a password
allowed() {
	dbus-send --system --print-reply --dest=org.freedesktop.login1 \
		/org/freedesktop/login1 "org.freedesktop.login1.Manager.$1" | grep -q '"yes"'
}

if [ -z "${WAYLAND_DISPLAY:-}" ]; then
	echo "Run this in the terminal of the desktop (Ctrl+Enter)." >&2
	exit 1
fi

echo "Desktop"
renderer=$(sed -n 's/.*GL renderer: //p' "$HOME/.local/state/labwc.log" | head -n 1)
case "$renderer" in
*Apple*) ok "labwc uses the graphics chip ($renderer)" ;;
*) bad "labwc does not use the graphics chip (${renderer:-it did not say what it uses})" ;;
esac
for p in labbar mako swayidle; do check "$p is running" running "$p"; done
check "The icon font is installed" sh -c 'fc-list | grep -q "Font Awesome"'
for action in Suspend Reboot PowerOff; do check "labbar may use $action" allowed "Can$action"; done
check "The power button is left to labwc" exists /etc/elogind/logind.conf.d/10-power-button.conf

echo "Services"
for s in iwd bluetooth nftables earlyoom speakersafetyd; do check "$s is started" started "$s"; done

echo "Sound"
for p in pipewire wireplumber pipewire-pulse; do check "$p is running" running "$p"; done
check "There is a sound output" wpctl get-volume @DEFAULT_AUDIO_SINK@

echo "Video"
check "The video chip's driver is running" sh -c 'ls -d /sys/bus/platform/drivers/avd/*.video-codec'
check "Players know which driver to use (${LIBVA_DRIVER_NAME:-none})" [ -n "${LIBVA_DRIVER_NAME:-}" ]

echo "Memory"
check "Swap is on" file_has /proc/swaps /swap/swapfile
check "Compression (zswap) is on" file_has /sys/module/zswap/parameters/enabled Y
awk '/^MemTotal/ { total = $2 } /^MemAvailable/ { free = $2 }
	END { printf "        %d MB in use. The target is 400 MB, two minutes after login.\n", (total - free) / 1024 }' /proc/meminfo

echo
if [ "$failed" = 0 ]; then echo "Everything works."; else echo "$failed failed."; exit 1; fi
