#!/bin/sh
# Runs the whole installation in a throwaway Alpine edge container on ARM, then starts the desktop
# without a screen. .github/workflows/ci.yml has the docker command.
#
# A container has no M1 hardware and no running services, so this can't test those. It finds
# packages that were renamed or no longer fit together, and settings that a new version rejects.

set -eu

step() { printf '\n######## %s\n' "$*"; }
failed=0
fail() { echo "FAILED: $*"; failed=$((failed + 1)); }	# goes on, to show every problem at once

step "Preparing a system like the one alpine-m1.sh installs"
mirror=https://dl-cdn.alpinelinux.org/alpine/edge
printf '%s\n' "$mirror/main" "$mirror/community" "@testing $mirror/testing" > /etc/apk/repositories
apk add -q -U alpine-base eudev dbus iwd openresolv findmnt doas linux-firmware-none
echo 'permit nopass :wheel' > /etc/doas.d/20-wheel.conf
adduser -D tester
for g in wheel video audio input netdev; do addgroup tester $g; done
cp -r /repo /home/tester/dotfiles
chown -R tester:tester /home/tester/dotfiles
as_tester() { su tester -s /bin/sh -c "cd ~/dotfiles && $1"; }

step "Installing"
as_tester ./install.sh

step "Checking what was installed"
# shellcheck disable=SC2013
for p in $(sed -n 's/^APPS="\(.*\)"/\1/p' /repo/install.sh); do
	apk info -qe "$p" || { echo "$p was skipped, because of this:"; apk add --simulate "$p" || true; }
done
for p in m1n1 u-boot-asahi grub cargo rust; do
	! apk info -qe $p || fail "$p is installed."
done
for s in elogind polkit bluetooth speakersafetyd nftables earlyoom local greetd; do
	[ -e /etc/runlevels/default/$s ] || fail "$s is not turned on."
done
apk info -qR swayidle | grep -i logind || fail "swayidle can't lock the screen before sleeping."
grep base-session /usr/lib/pam.d/greetd || fail "greetd doesn't start a session."
grep pam_elogind /usr/lib/pam.d/base-session || fail "logging in doesn't start an elogind session."
grep 'hook input.*policy drop' /etc/nftables.nft || fail "the firewall lets everything in."
# It needs a terminal even to print its help.
apk add -q python3
python3 -c 'import pty; pty.spawn(["tuigreet", "--help"])' > /tmp/tuigreet.txt
# shellcheck disable=SC2013
for option in $(grep -o -- '--[a-z-]*' /usr/local/bin/labwc-greeter); do
	grep -q -- "$option " /tmp/tuigreet.txt || fail "tuigreet has no $option."
done
[ -e /usr/share/icons/Adwaita/cursors/default ] || fail "the mouse pointer theme is missing."
echo tester:secret | chpasswd 2>/dev/null
printf 'secret\0' | as_tester 'unix_chkpwd tester nullok' || fail "the lock screen can't check a password."
! printf 'wrong\0' | as_tester 'unix_chkpwd tester nullok' || fail "the lock screen takes a wrong password."
ls /usr/lib/dri/*_drv_video.so || fail "there is no video driver."
# Without its plugins, asahi-audio starts no speakers or no microphone.
grep -rhoE '"(https?|urn):[^"]*"' /usr/share/asahi-audio | tr -d '"' | sort -u > /tmp/plugins
grep triforce /tmp/plugins || fail "asahi-audio doesn't use the microphone plugin any more."
apk add -q lilv
lv2ls > /tmp/installed-plugins
while read -r plugin; do
	grep -qxF "$plugin" /tmp/installed-plugins || fail "the sound plugin $plugin is missing."
done < /tmp/plugins
apk del -q lilv
as_tester 'foot --check-config' || fail "foot rejects its settings."
as_tester 'mpv --no-config --include=config/mpv/mpv.conf --vo=null --frames=1 av://lavfi:color' > /tmp/mpv.log ||
	{ cat /tmp/mpv.log; fail "mpv rejects its settings."; }
# shellcheck disable=SC2013
for app in $(sed -n 's/.*=\(.*\.desktop\)$/\1/p' /repo/config/mimeapps.list | sort -u); do
	[ -e "/usr/share/applications/$app" ] || fail "mimeapps.list names $app, which isn't installed."
done
firmware=/lib/firmware/apple/avd-fw-v2-t0.bin
changed=/lib/firmware/updates/apple/avd-fw-v2-t0.bin
cmp -l $firmware $changed | grep -E '^ *1029 +14 +17$' || fail "H.264 and HEVC are not turned on."
rm $changed
apk add -q tree
[ -e $changed ] || fail "apk doesn't turn H.264 and HEVC on again after a change."
apk del -q tree
as_tester 'ffmpeg -v error -f lavfi -i testsrc2=duration=1 -c:v libx264 /tmp/clip.mp4'
as_tester 'mpv --vo=null --ao=null /tmp/clip.mp4' | tee /tmp/mpv.log | grep 'H264 video: playing on the processor' ||
	{ cat /tmp/mpv.log; fail "mpv doesn't say that it plays on the processor."; }
positions=/home/tester/.local/state/mpv/watch_later
as_tester 'ffmpeg -v error -f lavfi -i testsrc2=duration=60:size=160x90:rate=10 -c:v libx264 /tmp/long.mp4'
as_tester 'timeout -s KILL 15 mpv --vo=null --ao=null --start=20 /tmp/long.mp4' > /dev/null || true
as_tester 'timeout -s KILL 5 mpv --vo=null --ao=null /tmp/long.mp4' > /dev/null || true
grep -rE '^start=(2[5-9]|3)' $positions || fail "mpv forgets the position when it is stopped suddenly."
as_tester 'mpv --vo=null --ao=null --start=58 /tmp/long.mp4' > /dev/null
! grep -r '^start=' $positions || fail "mpv doesn't start again from the beginning after the end."
ffmpeg -v quiet -devices | grep pulse || fail "check.sh can't record with ffmpeg."
as_tester './install.sh update'
[ -x /home/tester/.local/bin/labbar ] || fail "the update removed labbar."
! apk info -qe cargo || fail "the update installed cargo."
! find /home/tester -name '*.bak-*' | grep . || fail "copying the same dotfiles again made backups."

step "Checking Bash, the manual, the fonts and Pipeline's subscriptions"
grep '^tester:.*:/bin/bash$' /etc/passwd || fail "Bash is not the login shell."
cat > /tmp/bash-test <<-'END'
	echo first
	complete -p doas
	declare -F _comp_load || declare -F _completion_loader
	shopt histappend
	echo "size $HISTSIZE"
END
su -l tester -c 'bash -i' < /tmp/bash-test > /tmp/bash-test.log 2>&1 || true
cat /tmp/bash-test.log
grep -q '_comp' /tmp/bash-test.log || fail "Bash has no Tab completion."
grep -q 'size 10000' /tmp/bash-test.log || fail "Bash doesn't use its history settings."
grep 'echo first' /home/tester/.bash_history || fail "Bash doesn't save the history."
for page in labwc foot doas mpv xarchiver; do man -w $page || fail "there is no manual page for $page."; done
man labwc | head -n 5
for pair in "en Noto Sans" "ja Noto Sans CJK JP" "ko Noto Sans CJK KR" "zh-cn Noto Sans CJK SC" "zh-tw Noto Sans CJK TC"; do
	font=$(fc-match "sans-serif:lang=${pair%% *}" family)
	[ "$font" = "${pair#* }" ] || fail "text in ${pair%% *} uses the font $font."
done
for font in sans-serif monospace; do
	fc-match "$font:lang=en:charset=9aa8" family | grep 'CJK JP' || fail "$font text without a language is not Japanese."
done
fc-match monospace:lang=en family | grep -v CJK || fail "the terminal uses a Japanese font for English."
old=/home/tester/.var/app/de.schmidhuberj.tubefeeder/data/tubefeeder
as_tester "mkdir -p $old && echo subscriptions > $old/data.sqlite && ./install.sh dotfiles"
grep subscriptions /home/tester/.local/share/tubefeeder/data.sqlite || fail "Pipeline's subscriptions were not copied."
as_tester "echo newer > ~/.local/share/tubefeeder/data.sqlite && ./install.sh dotfiles"
grep newer /home/tester/.local/share/tubefeeder/data.sqlite || fail "Pipeline's own subscriptions were replaced."

step "Starting earlyoom"
mkdir -p /run/openrc
touch /run/openrc/softlevel
rc-service earlyoom start
sleep 1
tr '\0' ' ' < "/proc/$(pidof earlyoom)/cmdline" | grep -F -- '-m 5 -s 50 --avoid ^(labwc|' ||
	fail "earlyoom doesn't use its settings."
as_tester 'rc-service earlyoom status' || fail "check.sh can't see if a service is started."

step "Starting the desktop without a screen"
mkdir -p /run/dbus /tmp/runtime
dbus-uuidgen --ensure
dbus-daemon --system
chown tester /tmp/runtime
chmod 700 /tmp/runtime
cat > /home/tester/session-test.sh <<-'END'
	sleep 15
	for p in labbar mako swayidle pipewire wireplumber pipewire-pulse; do
		if pidof $p >/dev/null; then echo "$p is running"; else echo "MISSING $p"; fi
	done
	wlr-randr | grep Scale
	wpctl status | sed -n '/^Audio/,/Sources/p'
	~/.config/labwc/scripts/osd.sh volume && echo "volume pop-up shown"
	~/.config/labwc/scripts/appearance.sh toggle && ~/.config/labwc/scripts/appearance.sh --status
	# Only this part of check.sh, because the rest waits for services that a container doesn't have
	{ sed -n '/^ok()/,/^note()/p; /^check_microphone()/,/^}/p' ~/dotfiles/check.sh; echo check_microphone; } > ~/mic.sh
	timeout 15 sh ~/mic.sh
	# A pretend microphone, which records silence
	pactl load-module module-null-sink media.class=Audio/Source/Virtual sink_name=mic channel_map=mono
	sleep 2
	timeout 15 sh ~/mic.sh
	wpctl get-volume @DEFAULT_AUDIO_SOURCE@
	timeout 8 ffmpeg -nostdin -f pulse -i default -t 2 -af volumedetect -f null - 2>&1 | tail -n 12
	labwc --exit
END
echo 'sh ~/session-test.sh > ~/session-test.log 2>&1 &' >> /home/tester/.config/labwc/autostart
as_tester 'XDG_RUNTIME_DIR=/tmp/runtime WLR_BACKENDS=headless WLR_RENDERER=pixman timeout 100 start-labwc' ||
	fail "labwc did not run."
cat /home/tester/.local/state/labwc.log
step "Results of the session"
cat /home/tester/session-test.log
! grep MISSING /home/tester/session-test.log || fail "a program did not start."
grep -q 'only records silence' /home/tester/session-test.log || fail "check.sh can't record the microphone."
grep -q '^light$' /home/tester/session-test.log || fail "the dark style could not be switched."

[ "$failed" = 0 ] || { step "$failed failed"; exit 1; }
step "Everything passed"
