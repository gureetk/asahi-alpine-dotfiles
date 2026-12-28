#!/bin/sh
# Tests the finished desktop. Run it in the terminal of the desktop:
#
#   ./install.sh check          the programs, services, sound and settings
#   ./install.sh check memory   how much memory is in use, and by which programs
#   ./install.sh check video    the graphics and video chips, in three or four minutes
#
# It changes no settings. "check memory" works on any Linux, so you can compare.

failed=0

ok() { printf '  \033[32mOK\033[0m    %s\n' "$1"; }
bad() { printf '  \033[31mFAIL\033[0m  %s\n' "$1"; failed=$((failed + 1)); }
note() { printf '  \033[33mNOTE\033[0m  %s\n' "$1"; }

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

check_renderer() {	# who, and what it says it draws with
	case "$2" in
	*Apple*) ok "$1 uses the graphics chip ($2)" ;;
	*) bad "$1 does not use the graphics chip (${2:-it did not say what it uses})" ;;
	esac
}

# Records three seconds and throws them away. Even a quiet room is louder than complete silence.
check_microphone() {
	volume=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>/dev/null) || { bad "There is no microphone"; return; }
	case "$volume" in *MUTED*) note "The microphone is muted, so it was not tested"; return ;; esac
	loudest=$(ffmpeg -nostdin -f pulse -i default -t 3 -af volumedetect -f null - 2>&1 |
		sed -n 's/.*max_volume: \(.*\) dB$/\1/p')
	case "$loudest" in
	"") bad "The microphone could not record" ;;
	-9[0-9]*) bad "The microphone only records silence" ;;
	*) ok "The microphone works (the loudest sound was $loudest dB)" ;;
	esac
}

check_driver() { check "The video chip's driver is running" sh -c 'ls -d /sys/bus/platform/drivers/avd/*.video-codec'; }

# "In use" is everything that a new program can't get. That includes a reserve that Linux keeps free.
memory_in_use() {
	awk '{ mb[$1] = $2 / 1024 }
		END {
			in_use = mb["MemTotal:"] - mb["MemAvailable:"]
			used = mb["MemTotal:"] - mb["MemFree:"] - mb["Active(file):"] - mb["Inactive(file):"] - mb["KReclaimable:"]
			printf "%d MB in use: %d MB used and %d MB kept free by Linux\n", in_use, used, in_use - used
		}' /proc/meminfo
}

finish() {
	echo
	if [ "$failed" = 0 ]; then echo "Everything works."; else echo "$failed failed."; exit 1; fi
}

# --- check --------------------------------------------------------------------------------------

cmd_check() {
	echo "Desktop"
	check_renderer labwc "$(sed -n 's/.*GL renderer: //p' "$HOME/.local/state/labwc.log" | head -n 1)"
	for p in labbar mako swayidle; do check "$p is running" running "$p"; done
	check "The icon font is installed" sh -c 'fc-list | grep -q "Font Awesome"'
	for action in Suspend Reboot PowerOff; do check "labbar may use $action" allowed "Can$action"; done
	check "The power button is left to labwc" exists /etc/elogind/logind.conf.d/10-power-button.conf

	echo "Services"
	for s in iwd bluetooth nftables earlyoom speakersafetyd; do check "$s is started" started "$s"; done

	echo "Sound"
	for p in pipewire wireplumber pipewire-pulse; do check "$p is running" running "$p"; done
	check "Sound has priority over other programs" running rtkit-daemon
	check "There is a sound output" wpctl get-volume @DEFAULT_AUDIO_SINK@
	check_microphone

	echo "Video"
	check_driver
	check "Players know which driver to use (${LIBVA_DRIVER_NAME:-none})" [ -n "${LIBVA_DRIVER_NAME:-}" ]
	command -v yt-dlp >/dev/null ||
		note "yt-dlp is missing, so YouTube doesn't play. To try to install it again, run ./install.sh update"

	echo "Memory"
	if [ "$(findmnt -nro FSROOT /)" = /@desktop ]; then
		note "The USB drive has no swap. The installed system gets 12 GB, with compression."
	else
		check "Swap is on" file_has /proc/swaps /swap/swapfile
		check "Compression (zswap) is on" file_has /sys/module/zswap/parameters/enabled Y
	fi
	echo "        $(memory_in_use). The target is 400 MB, two minutes after login."
	finish
}

# --- check memory -------------------------------------------------------------------------------

# Leaves out memory that programs share, such as libraries, so that nothing is counted twice.
cmd_memory() {
	memory_in_use
	echo
	echo "The biggest programs, in MB:"
	cat /proc/[0-9]*/status 2>/dev/null | awk '
		/^Name:/ { name = substr($0, 7) }
		/^RssAnon:/ { used[name] += $2 }
		END { for (name in used) if (used[name] >= 1024) printf "%6d  %s\n", used[name] / 1024, name }' |
		sort -rn | head -n 15
	echo
	echo "What the used memory is, in MB:"
	awk '{ mb[$1] = $2 / 1024 }
		END {
			rest = mb["MemTotal:"] - mb["MemFree:"] - mb["Active(file):"] - mb["Inactive(file):"] - mb["KReclaimable:"]
			split("AnonPages Shmem SUnreclaim PageTables KernelStack", names, " ")
			split("programs,shared memory and pictures,kernel objects,page tables,kernel stacks", texts, ",")
			for (i = 1; i <= 5; i++) {
				value = mb[names[i] ":"]
				rest -= value
				printf "%6d  %s (%s)\n", value, texts[i], names[i]
			}
			printf "%6d  the rest: drivers and the kernel itself\n", rest
		}' /proc/meminfo
	echo "Linux keeps at least $(($(cat /proc/sys/vm/min_free_kbytes) / 1024)) MB free (vm.min_free_kbytes)."
}

# --- check video --------------------------------------------------------------------------------

make_clip() {	# file, then the encoder's options
	clip=$1; shift
	ffmpeg -nostdin -v error -y -f lavfi -i testsrc2=size=1920x1080:rate=60:duration=8 \
		-pix_fmt yuv420p "$@" "$dir/$clip"
}

frames() { grep -v '^#' | cut -d, -f6; }	# keeps only the checksum of each picture

# Decodes a clip on the video chip and on the processor, and compares every picture. hwdownload only
# takes pictures from the video chip, so this can't quietly use the processor.
#
# It leaves out the end of the clip, because ffmpeg closes the driver while it still copies the last
# pictures, and libva-v4l2_request 1.3 then crashes. Players don't copy pictures this way.
test_decoder() {	# name, file, then the encoder's options
	name=$1 file=$2; shift 2
	echo "        Testing $name ..."
	make_clip "$file" "$@" || { note "$name: the test video could not be made."; return; }
	# The outer brackets hide the shell's own message about a crash.
	(timeout 90 ffmpeg -nostdin -v verbose -hwaccel vaapi -hwaccel_device "$render" -hwaccel_output_format vaapi \
		-i "$dir/$file" -vf hwdownload,format=nv12 -frames:v 460 -f framemd5 - 2> "$dir/$file.log" |
		frames > "$dir/chip") 2>/dev/null
	ffmpeg -nostdin -v error -i "$dir/$file" -vf format=nv12 -frames:v 460 -f framemd5 - | frames > "$dir/processor"
	total=$(wc -l < "$dir/processor")
	wrong=$(paste "$dir/chip" "$dir/processor" | awk '$1 != $2 { n++ } END { print n + 0 }')
	if [ "$wrong" = 0 ]; then
		ok "$name: the video chip decoded all $total pictures correctly"
		formats="$formats $name:$file"
	elif [ -s "$dir/chip" ]; then
		bad "$name: the video chip got $wrong of $total pictures wrong"
	elif ! grep -q 'No support for codec' "$dir/$file.log"; then
		bad "$name: the video chip did not decode it. The reason is in $dir/$file.log"
	elif [ -e /lib/firmware/updates/apple/avd-fw-v2-t0.bin ]; then
		bad "$name: the video chip does not offer it. If you just installed this, restart first"
	else
		note "$name is turned off on the video chip (/etc/apk/commit_hooks.d/50-video-formats turns it on)"
	fi
}

# A video that sometimes doesn't start on the video chip would not show up in a single try.
test_starts() {
	echo "        Starting a short video 10 times ..."
	good=0
	for i in 1 2 3 4 5 6 7 8 9 10; do
		timeout 20 mpv --no-input-terminal --no-resume-playback --no-save-position-on-quit --length=1 \
			--log-file="$dir/start-$i.log" "$dir/vp9.webm" >/dev/null 2>&1
		! grep -q 'Using hardware decoding' "$dir/start-$i.log" ||
			grep -q 'Error while decoding' "$dir/start-$i.log" || { good=$((good + 1)); rm "$dir/start-$i.log"; }
	done
	if [ "$good" = 10 ]; then ok "A VP9 video started on the video chip 10 of 10 times"
	else bad "A VP9 video started on the video chip only $good of 10 times. The reasons are in $dir/start-*.log"; fi
}

# The M1's screen and its graphics chip are separate devices. Only the chip has a render node.
find_render_node() {
	for node in /sys/class/drm/renderD*; do
		[ "$(basename "$(readlink -f "$node/device/driver")")" != asahi ] || echo "/dev/dri/${node##*/}"
	done
}

play() {	# name, log, seconds before giving up, then what to play
	name=$1 log=$dir/$2 limit=$3; shift 3
	timeout "$limit" mpv --fullscreen --no-input-terminal --no-resume-playback --no-save-position-on-quit --log-file="$log" \
		--term-status-msg="dropped \${frame-drop-count}" "$@" > "$dir/mpv.txt" 2>&1 || return 1
	decoder=$(sed -n 's/.*Using hardware decoding (\(.*\)).*/\1/p' "$log" | tail -n 1)
	dropped=$(tr '\r' '\n' < "$dir/mpv.txt" | sed -n 's/.*dropped \([0-9][0-9]*\).*/\1/p' | tail -n 1)
	if [ -n "$decoder" ]; then ok "$name played with the video chip ($decoder, ${dropped:-?} pictures skipped)"
	else bad "$name played, but on the processor"; fi
}

kernel_errors() {	# what, and the words that its messages have
	grep -iE "$2" "$dir/kernel" | grep -iE 'fault|time(d )?out|error|fail|crash|halt' > "$dir/errors"
	if [ -s "$dir/errors" ]; then
		note "The kernel reported $(wc -l < "$dir/errors") $1 problems. The last one:"
		tail -n 1 "$dir/errors"
	else
		ok "The kernel reported no $1 problems"
	fi
}

cmd_video() {
	dir=${XDG_CACHE_HOME:-$HOME/.cache}/check-video
	mkdir -p "$dir"
	render=$(find_render_node)
	formats=

	echo "Video chip"
	check_driver
	if [ "$failed" != 0 ] && ! ls -d /proc/device-tree/soc*/video-codec@* >/dev/null 2>&1; then
		note "The Mac's boot.bin does not tell Linux about the video chip."
	fi
	if [ -n "$render" ] && [ "$failed" = 0 ]; then
		test_decoder VP9 vp9.webm -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -row-mt 1 -b:v 8M
		test_decoder H.264 h264.mp4 -c:v libx264 -preset veryfast
		test_decoder HEVC hevc.mp4 -c:v libx265 -preset ultrafast -x265-params log-level=error
	else
		make_clip vp9.webm -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -row-mt 1 -b:v 8M
	fi

	echo "Player"
	echo "        A test pattern plays for 8 seconds. It should be smooth, with clean colors."
	sleep 3
	play "The test pattern" pattern.log 60 "$dir/vp9.webm" ||
		bad "The player stopped early. The reason is in $dir/pattern.log"
	check_renderer mpv "$(sed -n "s/.*GL_RENDERER='\(.*\)'.*/\1/p" "$dir/pattern.log" | head -n 1)"
	for format in $formats; do
		[ "${format%:*}" = VP9 ] && continue	# the test pattern
		play "${format%:*}" "${format%:*}.log" 60 --length=3 "$dir/${format#*:}" || bad "The player stopped early at ${format%:*}"
	done
	case "$formats" in *VP9*) test_starts ;; esac
	echo "        20 seconds of a YouTube video, with sound ..."
	play "YouTube" youtube.log 90 --start=60 --length=20 'https://www.youtube.com/watch?v=aqz-KE-bpKQ' ||
		note "The YouTube video did not load. That says nothing about the video chip."

	if command -v glmark2-es2-wayland >/dev/null; then
		echo "3D"
		echo "        Drawing 3D scenes for 30 seconds ..."
		if timeout 120 glmark2-es2-wayland -b :duration=4 -b build -b shading:shading=phong -b bump -b shadow \
			-b refract -b terrain -b desktop > "$dir/3d.log" 2>&1; then
			ok "The 3D scenes ran to the end ($(sed -n 's/.*glmark2 Score: *\([0-9]*\).*/score \1/p' "$dir/3d.log"))"
		else
			bad "The 3D scenes stopped early. The reason is in $dir/3d.log"
		fi
	fi

	echo "Kernel"
	if dmesg > "$dir/kernel" 2>/dev/null || doas dmesg > "$dir/kernel"; then
		kernel_errors graphics 'asahi|agx|\.gpu'
		kernel_errors video 'avd|video-codec'
		kernel_errors memory 'page allocation'
	fi
	[ "$failed" != 0 ] || rm -r "$dir"
	finish
}

case "${1:-}" in
memory) cmd_memory; exit ;;
"" | video) ;;
*) sed -n '4,6s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
if [ -z "${WAYLAND_DISPLAY:-}" ]; then
	echo "Run this in the terminal of the desktop (Ctrl+Enter)." >&2
	exit 1
fi
"cmd_${1:-check}"
