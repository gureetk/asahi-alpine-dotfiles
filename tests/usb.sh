#!/bin/sh
# Makes a drive like the rescue USB drive that alpine-m1.sh makes, runs try-on-usb.sh on it, and
# starts the result in a virtual ARM machine. .github/workflows/usb.yml has the packages it needs.
#
# Usage: sudo tests/usb.sh DIRECTORY. The drive and the screenshots are left in that directory.

set -eu

# Mounts in private, because other programs would get copies and keep the encrypted drive open.
[ -n "${USB_TEST_PRIVATE:-}" ] || USB_TEST_PRIVATE=yes exec unshare -m "$0" "$@"

here=$(cd "$(dirname "$0")/.." && pwd)
out=$1
root=$out/root
drive=$out/drive.img
passphrase=drivesecret

step() { printf '\n######## %s\n' "$*"; }
rescue() { chroot "$root" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"; }

open_drive() {
	loop=$(losetup -fP --show "$drive")
	printf %s "$passphrase" | cryptsetup open --key-file - "${loop}p3" rescue
	mkdir -p "$root"
	mount -o noatime,compress=zstd:1,subvol=@ /dev/mapper/rescue "$root"
}

close_drive() {
	umount -R "$root"
	cryptsetup close rescue || {
		echo "These programs still use it:"
		grep -ls ' /dev/mapper/rescue ' /proc/[0-9]*/mountinfo | cut -d/ -f3 |
			while read -r p; do ps -o pid=,args= "$p"; done
		exit 1
	}
	losetup -d "$loop"
}

step "Making the rescue drive"
mkdir -p "$out"
truncate -s 8G "$drive"
sgdisk -n 1:0:+512M -t 1:ef00 -n 2:0:+1G -t 2:8300 -n 3:0:0 -t 3:8309 "$drive" >/dev/null
loop=$(losetup -fP --show "$drive")
mkfs.vfat -F 32 -n RESCUE "${loop}p1" >/dev/null
mkfs.ext4 -q -L rescue-boot -O '^metadata_csum_seed,^orphan_file' "${loop}p2"
# A quick key, because the virtual machine is slow
printf %s "$passphrase" | cryptsetup luksFormat -q --type luks2 --label rescue-luks --pbkdf pbkdf2 --pbkdf-force-iterations 1000 \
	--key-file - "${loop}p3"
luks=$(blkid -s UUID -o value "${loop}p3")
printf %s "$passphrase" | cryptsetup open --key-file - "${loop}p3" rescue
mkfs.btrfs -q -L rescue /dev/mapper/rescue
mkdir -p "$root"
mount /dev/mapper/rescue "$root"
for s in @ @home @snapshots @var_log @swap; do btrfs -q subvolume create "$root/$s"; done
umount "$root"
cryptsetup close rescue
losetup -d "$loop"

open_drive
for s in home snapshots:.snapshots var_log:var/log swap; do
	mkdir -p "$root/${s#*:}"
	mount -o "noatime,subvol=@${s%:*}" /dev/mapper/rescue "$root/${s#*:}"
done
mkdir -p "$root/boot"
mount "${loop}p2" "$root/boot"
mkdir -p "$root/boot/efi"
mount "${loop}p1" "$root/boot/efi"

container=$(docker create alpine:edge)
# With .dockerenv, OpenRC would think that it runs in a container, and skip devices and the host name.
docker export "$container" | tar -x -C "$root" --exclude=.dockerenv
docker rm "$container" >/dev/null
for d in proc sys dev; do mount --rbind /$d "$root/$d"; mount --make-rslave "$root/$d"; done
cat /etc/resolv.conf > "$root/etc/resolv.conf"
fs=$(blkid -s UUID -o value /dev/mapper/rescue)
boot=$(blkid -s UUID -o value "${loop}p2")
cat > "$root/etc/fstab" <<END
UUID=$fs	/	btrfs	noatime,compress=zstd:1	0 0
UUID=$fs	/home	btrfs	noatime,compress=zstd:1,subvol=@home	0 0
UUID=$fs	/.snapshots	btrfs	noatime,compress=zstd:1,subvol=@snapshots	0 0
UUID=$fs	/var/log	btrfs	noatime,compress=zstd:1,subvol=@var_log	0 0
UUID=$fs	/swap	btrfs	noatime,subvol=@swap	0 0
UUID=$boot	/boot	ext4	noatime	0 2
END
mirror=https://dl-cdn.alpinelinux.org/alpine/edge
printf '%s\n' "$mirror/main" "$mirror/community" "@testing $mirror/testing" > "$root/etc/apk/repositories"
rescue apk upgrade -q -U --available
rescue apk add -q alpine-base mkinitfs cryptsetup btrfs-progs e2fsprogs dosfstools eudev udev-init-scripts \
	udev-init-scripts-openrc dbus iwd openresolv tzdata blkid lsblk findmnt font-terminus doas linux-firmware-none
sed -i 's/^features="\(.*\)"/features="\1 btrfs cryptsetup"/' "$root/etc/mkinitfs/mkinitfs.conf"
rescue apk add -q linux-lts
echo rescue > "$root/etc/hostname"
echo 'permit persist :wheel' > "$root/etc/doas.d/20-wheel.conf"
for s in devfs dmesg udev udev-trigger udev-settle cgroups; do rescue rc-update -q add $s sysinit; done
for s in modules sysctl hostname bootmisc syslog seedrng hwclock swap loopback consolefont; do
	rescue rc-update -q add $s boot
done
for s in dbus iwd ntpd crond; do rescue rc-update -q add $s default; done
for s in killprocs mount-ro savecache; do rescue rc-update -q add $s shutdown; done
# Only for the test: a root terminal on the serial port, to look inside while it runs
echo 'ttyAMA0::respawn:/bin/login -f root' >> "$root/etc/inittab"
echo ttyAMA0 >> "$root/etc/securetty"

grub-install --target=arm64-efi --efi-directory="$root/boot/efi" --boot-directory="$root/boot" --removable --no-nvram \
	--no-uefi-secure-boot
cat > "$root/boot/grub/grub.cfg" <<END
set timeout=3
insmod all_video

menuentry "Alpine Linux" {
	insmod gzio
	search --no-floppy --fs-uuid --set=root $boot
	linux /vmlinuz-lts root=/dev/mapper/rescue rootfstype=btrfs cryptroot=UUID=$luks cryptdm=rescue console=ttyAMA0 console=tty1 rootflags=subvol=@
	initrd /initramfs-lts
}

if [ -f \$prefix/custom.cfg ]; then
	source \$prefix/custom.cfg
fi
END

step "Running try-on-usb.sh"
cp -r "$here" "$root/root/asahi-alpine-dotfiles"
list_files() { (cd "$root" && find bin boot etc home lib root sbin usr var -xdev -type f -exec sha256sum {} + ; ls -R boot home); }
list_files > "$out/before"
printf 'usersecret\nusersecret\n' | rescue /root/asahi-alpine-dotfiles/try-on-usb.sh
list_files > "$out/after"
step "What changed in the rescue system"
diff "$out/before" "$out/after" || true
cat "$root/boot/grub/custom.cfg"
btrfs subvolume list "$root"
df -h "$root"
rm -r "$root/root/asahi-alpine-dotfiles/.git"
# The virtual machine has no graphics chip, and labwc only draws on the processor when it is told to.
mkdir "$out/copy"
mount -o subvol=@desktop /dev/mapper/rescue "$out/copy"
echo WLR_RENDERER=pixman >> "$out/copy/home/trial/.config/labwc/environment"
umount "$out/copy"
close_drive

step "Making a USB stick, and a disk like the Mac's internal one"
truncate -s 64M "$out/stick.img"
mkfs.vfat -n STICK "$out/stick.img" >/dev/null
truncate -s 128M "$out/internal.img"
sgdisk -n 1:0:+48M -t 1:ef00 -n 2:0:0 -t 2:8300 "$out/internal.img" >/dev/null
loop=$(losetup -fP --show "$out/internal.img")
mkfs.vfat -n INTERNAL-1 "${loop}p1" >/dev/null
mkfs.ext4 -q -L INTERNAL-2 "${loop}p2"
losetup -d "$loop"

step "Starting it in a virtual machine"
python3 "$here/tests/vm.py" "$drive" "$out"
