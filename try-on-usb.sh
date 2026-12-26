#!/bin/sh
# Tries the whole desktop on the rescue USB drive that alpine-m1.sh made, before anything on the
# internal disk is erased.
#
#   ./try-on-usb.sh         set up the desktop on the USB drive, as an extra entry in its start menu
#   ./try-on-usb.sh clean   remove it again
#
# Run it as root on the rescue drive, with Wi-Fi connected. The desktop goes into a copy of the
# rescue system, so the rescue system stays as it is. The internal disk is never used.

set -eu

NAME=trial			# the user to log in as
TITLE="Desktop trial"		# the entry in the start menu
COPY=@desktop			# the Btrfs subvolume with the copy. install.sh knows this name too.
MARK="# Written by try-on-usb.sh"

# Do all mounting in a private view of the file system, which disappears when the script ends.
[ "$(id -u)" != 0 ] || [ -n "${TRIAL_PRIVATE:-}" ] || TRIAL_PRIVATE=yes exec unshare -m sh "$0" "$@"

here=$(cd "$(dirname "$0")" && pwd)
drive=/run/try-on-usb/drive	# the whole USB drive
copy=/run/try-on-usb/copy
boot=/run/try-on-usb/boot
menu=$boot/grub/custom.cfg

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

in_copy() {
	chroot "$copy" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root TERM="${TERM:-linux}" "$@"
}

mount_drive() {
	[ "$(id -u)" = 0 ] || die "run this as root."
	[ "$(findmnt -nro LABEL /)" = rescue ] || die "start the Mac from the rescue USB drive first."
	mkdir -p "$drive" "$copy" "$boot"
	mount -o noatime,compress=zstd:1,subvolid=5 "$(findmnt -nvro SOURCE /)" "$drive"
	mount LABEL=rescue-boot "$boot"
	[ ! -e "$menu" ] || grep -q "^$MARK" "$menu" || die "/boot/grub/custom.cfg is from something else."
}

make_copy() {
	if [ ! -d "$drive/$COPY" ]; then
		[ "$(df -Pk / | awk 'NR == 2 { print $4 }')" -ge 4000000 ] || die "the USB drive needs 4 GB of free space."
		say "Copying the rescue system"
		btrfs -q subvolume snapshot "$drive/@" "$drive/$COPY"
	fi
	mount -o "noatime,compress=zstd:1,subvol=$COPY" "$(findmnt -nvro SOURCE /)" "$copy"
	for d in proc sys dev; do mount --rbind /$d "$copy/$d"; done
	# Without the other entries, its home folders, logs and kernels stay inside the copy.
	awk '$2 == "/"' /etc/fstab > "$copy/etc/fstab"
	# The file manager shows other USB sticks, but not the partitions of this one.
	mkdir -p "$copy/etc/udev/rules.d"
	echo 'SUBSYSTEM=="block", ENV{ID_FS_LABEL}=="RESCUE|rescue*", ENV{UDISKS_IGNORE}="1"' \
		> "$copy/etc/udev/rules.d/92-hide-rescue-drive.rules"
}

make_user() {
	grep -q "^$NAME:" "$copy/etc/passwd" || in_copy adduser -D -g '' "$NAME"
	for g in wheel video audio input netdev; do in_copy addgroup "$NAME" $g; done
	say "Choose a password for the user \"$NAME\". You log in to the desktop with it."
	in_copy passwd "$NAME" || in_copy passwd "$NAME" || die "no password was set."
}

install_desktop() {
	home=$copy/home/$NAME
	rm -rf "$home/asahi-alpine-dotfiles"
	cp -r "$here" "$home/asahi-alpine-dotfiles"
	# Building labbar in memory is much faster than on a USB drive.
	mkdir -p "$home/.cache"
	mount -t tmpfs tmpfs "$home/.cache"
	in_copy chown -R "$NAME:$NAME" "/home/$NAME"
	in_copy env DOAS_USER="$NAME" "/home/$NAME/asahi-alpine-dotfiles/install.sh" system
	umount "$home/.cache"
	in_copy chown "$NAME:$NAME" "/home/$NAME/.cache"
	# For the 3D test in "check video", which is skipped without it
	in_copy apk add -q glmark2@testing || true
	# The start menu starts the rescue system's kernel, so the copy has to keep the same modules.
	[ "$(ls "$copy/lib/modules")" = "$(ls /lib/modules)" ] || die "the installation replaced the kernel."

	cat >> "$home/.config/labwc/autostart" <<-'END'

	# Only in this trial: shows the memory in use, two minutes after login
	(
		sleep 120
		~/asahi-alpine-dotfiles/check.sh memory > ~/memory.txt
		notify-send -t 0 "$(head -n 1 ~/memory.txt)" "The details are in memory.txt."
	) &
	END
}

# The same entry as the rescue system's, except for the name and the subvolume
write_menu() {
	entry=$(sed -n '/^menuentry "Alpine Linux"/,/^}/p' "$boot/grub/grub.cfg" |
		sed "s/\"Alpine Linux\"/\"$TITLE\"/; s/ rootflags=subvol=@\$/ rootflags=subvol=$COPY/")
	echo "$entry" | grep -q " rootflags=subvol=$COPY\$" || die "the start menu has no entry to copy."
	printf '%s\n' "$MARK. Starts the desktop unless you choose the rescue system." \
		'set timeout=10' "set default=\"$TITLE\"" "$entry" > "$menu"
}

cmd_try() {
	mount_drive
	! in_trial || die "this is the trial already."
	make_copy
	make_user
	install_desktop
	write_menu
	sync
	cat <<-END

	==> The desktop is ready on the USB drive. Restart with: reboot

	The start menu now starts "$TITLE" after 10 seconds. "Alpine Linux" is the rescue system.
	Type the passphrase of the USB drive, then log in as "$NAME".

	Two minutes after login, a message shows how much memory is in use. Wait for it before you
	open anything. Then press Ctrl+Enter for a terminal, and run:

	  cd asahi-alpine-dotfiles
	  ./install.sh check
	  ./install.sh check video
	END
}

in_trial() { [ "$(findmnt -nro FSROOT /)" = "/$COPY" ]; }

cmd_clean() {
	mount_drive
	rm -f "$menu"
	if in_trial; then
		say "The next start is the rescue system again. Run this once more there, to free the space."
	elif [ -d "$drive/$COPY" ]; then
		btrfs -q subvolume delete "$drive/$COPY"
		say "The trial is gone. The rescue system is the only entry in the start menu."
	else
		say "There is no trial on this drive."
	fi
	sync
}

case "${1:-}" in
"") cmd_try ;;
clean) cmd_clean ;;
*) sed -n '5,6s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
