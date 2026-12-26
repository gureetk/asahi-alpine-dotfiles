#!/bin/sh
# Starts or stops the sound programs. Called by labwc's autostart and shutdown files.
#
# They run inside the labwc session, not as OpenRC user services, so that they share its D-Bus
# session bus and no extra supervisor processes stay in memory.

socket="$XDG_RUNTIME_DIR/pipewire-0"

stop() { for p in wireplumber pipewire-pulse pipewire; do pkill -x "$p"; done; }
stopped() { ! pidof pipewire; }

wait_for() {	# tenths of a second, then a command
	tries=$1; shift
	until "$@" >/dev/null 2>&1; do
		[ $((tries -= 1)) -gt 0 ] || return 1
		sleep 0.1
	done
}

case "${1:-}" in
start)
	# There may be something left over from an earlier login
	stop
	wait_for 20 stopped
	rm -f "$socket"

	pipewire &
	wait_for 50 test -S "$socket"	# the other two need it
	wireplumber &
	pipewire-pulse &
	# The speakers appear a few seconds later. The bar only looks when it is told to.
	wait_for 200 wpctl get-volume @DEFAULT_AUDIO_SINK@ && pkill -USR1 -x labbar ;;
stop) stop ;;
*) echo "usage: $0 start|stop" >&2; exit 1 ;;
esac
