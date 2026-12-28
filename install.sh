#!/bin/sh
# Sets up the labwc desktop on the encrypted Alpine Linux that alpine-m1.sh installed.
#
#   ./install.sh            everything: programs, system settings, dotfiles and labbar
#   ./install.sh update     after "git pull": the same, but keeps the labbar that you have
#   ./install.sh dotfiles   only copy the dotfiles again
#   ./install.sh labbar     only build and install the newest labbar
#   ./install.sh check      in the finished desktop: test that everything works
#                           ("check memory" and "check video" show more about those two)
#
# Run it as your own user. It asks for your password once. It is safe to run again: a file of yours
# that differs is kept beside the new one, as <name>.bak-<date>.

set -eu

LABBAR_REPO=${LABBAR_REPO:-https://github.com/gureetk/labbar}

# Everything the desktop needs. Services for OpenRC come along by themselves.
PACKAGES="
	dbus dbus-daemon-launch-helper eudev elogind polkit-elogind greetd greetd-tuigreet
	mesa-dri-gallium mesa-egl mesa-gbm mesa-gles xwayland
	labwc foot fuzzel mako swayidle swaylock wlopm wlr-randr
	libnotify grim slurp wl-clipboard playerctl
	font-awesome-free font-awesome-brands font-dejavu font-noto font-noto-emoji font-noto-cjk
	adwaita-icon-theme hicolor-icon-theme gsettings-desktop-schemas glib
	iwd openresolv nftables bluez pipewire-spa-bluez
	pipewire pipewire-pulse pipewire-alsa wireplumber rtkit
	asahi-audio triforce alsa-ucm-conf-asahi speakersafetyd
	earlyoom git
	pcmanfm gvfs udisks2 xarchiver zip unzip 7zip tar bzip2 xz zstd
	bash bash-completion mandoc mandoc-apropos man-pages less
	mpv ffmpeg avd-fw@testing libva-v4l2_request@testing"

# The desktop also works without these, so one that can't be installed is skipped with a message. In
# Alpine edge that happens for a day or two when something they share is new, such as Python.
APPS="yt-dlp yt-dlp-ejs-rt-quickjs librewolf chromium pipeline imv zathura zathura-pdf-mupdf nnn micro"

# Only needed to build labbar, and removed afterwards.
BUILD_PACKAGES="cargo rust build-base"

SERVICES="elogind polkit bluetooth speakersafetyd nftables earlyoom local greetd"

# The manual page of every installed program. Installed last, because otherwise the build tools would
# bring theirs too.
MANUALS="docs"

# These would change how the Mac starts, which the install guide does as a step of its own.
BOOT_PACKAGES="m1n1 u-boot-asahi grub grub-efi"

here=$(cd "$(dirname "$0")" && pwd)
ICONS=${ICONS:-/usr/share/icons/Adwaita}
stamp=$(date +%Y%m%d-%H%M%S)

say() { printf '\n==> %s\n' "$*"; }
die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

# --- as root ------------------------------------------------------------------------------------

# try-on-usb.sh runs this in a copy of the rescue system, and says itself what to do next.
in_trial() { [ "$(findmnt -nro FSROOT / 2>/dev/null)" = /@desktop ]; }

as_user() { su "$user" -s /bin/sh -c "'$here/install.sh' $1"; }

check_system() {
	[ -f /etc/alpine-release ] || die "this is not Alpine Linux."
	[ "$(uname -m)" = aarch64 ] || die "this is not an ARM machine."
	[ "$(findmnt -nro LABEL / 2>/dev/null)" != rescue ] || in_trial ||
		die "this is the rescue drive. To try the desktop on it, run ./try-on-usb.sh."
	grep -q '^@testing .*/edge/testing' /etc/apk/repositories ||
		die "/etc/apk/repositories has no line that starts with @testing."
}

install_packages() {
	say "Checking the packages"
	apk update -q || die "the package lists could not be downloaded. Is Wi-Fi connected?"
	wanted="$PACKAGES"
	# shellcheck disable=SC2086
	plan=$(apk add --simulate $wanted 2>&1) || die "these packages can't be installed together:
$plan"
	skipped=
	for p in $APPS; do
		# shellcheck disable=SC2086
		if new_plan=$(apk add --simulate $wanted "$p" 2>&1); then
			wanted="$wanted $p"
			plan=$new_plan
		else
			skipped="$skipped $p"
		fi
	done
	[ -z "$skipped" ] || echo "    Alpine can't install these at the moment, so they are skipped:$skipped"
	for p in $BOOT_PACKAGES; do
		! echo "$plan" | grep -q "Installing $p (" ||
			die "this would install $p, which changes how the Mac starts. Nothing was changed."
	done
	# The trial starts the rescue system's kernel, so its own must stay the same.
	! in_trial || ! echo "$plan" | grep -qE '(Installing|Upgrading|Replacing) linux-(asahi|lts) ' ||
		die "this would replace the kernel, which the trial can't do. Nothing was changed."

	say "Installing $(echo "$plan" | grep -c 'Installing') packages"
	# shellcheck disable=SC2086
	apk add $wanted
}

# Copies one file. Keeps a copy of a file that was there before and differs.
put() {	# from to
	if [ -e "$2" ]; then
		! cmp -s "$1" "$2" || return 0
		cp -p "$2" "$2.bak-$stamp"
		echo "    kept your old $2 as ${2##*/}.bak-$stamp"
	fi
	mkdir -p "${2%/*}"
	cp "$1" "$2"
	if [ -x "$1" ]; then chmod 755 "$2"; else chmod 644 "$2"; fi
}

configure_system() {
	say "Copying the system settings"
	(cd "$here/system" && find . -type f) | sed 's|^\./||' | while read -r f; do put "$here/system/$f" "/$f"; done
	/etc/apk/commit_hooks.d/50-video-formats

	# Where the login screen remembers your name
	mkdir -p /var/cache/tuigreet
	chown greetd:greetd /var/cache/tuigreet

	for g in video audio input netdev rtkit; do
		! grep -q "^$g:" /etc/group || addgroup "$user" "$g" >/dev/null 2>&1 || true
	done
	sed -i "s|^\($user:.*:\)/bin/a\{0,1\}sh\$|\1/bin/bash|" /etc/passwd

	say "Turning on the services"
	for s in $SERVICES; do
		[ -x "/etc/init.d/$s" ] || die "the service $s is missing."
		rc-update -q add "$s" default
	done
}

cmd_system() {
	user=${DOAS_USER:-}
	case "$user" in "" | root) die "run this as your own user, without doas." ;; esac
	check_system
	install_packages
	configure_system
	as_user dotfiles
	if [ "${1:-}" = update ]; then
		say "Everything is up to date. Restart to use all of it: doas reboot"
		say_skipped
		return
	fi
	say "Installing the tools to build labbar"
	# A group of its own, so that it can be removed again without touching anything else.
	# shellcheck disable=SC2086
	apk add --virtual .labbar-build $BUILD_PACKAGES
	as_user labbar || die "labbar could not be built. Everything else is ready, so just run this again."
	say "Removing the tools that were only needed to build labbar"
	apk del -q .labbar-build
	say "Installing the manual pages"
	apk add $MANUALS
	! in_trial || return 0

	cat <<-END

	==> The desktop is installed. Restart with: doas reboot

	Then log in on the new login screen. Command and Control are swapped, so Cmd+C and Cmd+V
	copy and paste. The first keys to know:

	  Ctrl+?        list of every shortcut
	  Ctrl+Space    app launcher
	  Ctrl+Enter    terminal

	In that terminal, run ./install.sh check in this folder to test the sound, video and the rest.

	If the login screen does not appear, hold fn and press Ctrl+Option+F2, log in, and run:
	  doas rc-update del greetd default && doas reboot
	END
	say_skipped
}

say_skipped() {
	[ -n "$skipped" ] || return 0
	echo
	echo "Still missing:$skipped. To try these again in a day or two, run: ./install.sh update"
}

# --- as the user --------------------------------------------------------------------------------

cmd_dotfiles() {
	say "Copying the dotfiles"
	config=${XDG_CONFIG_HOME:-$HOME/.config}
	(cd "$here/config" && find . -type f) | sed 's|^\./||' | while read -r f; do
		case "$f" in
		# The desktop changes these itself, so your choices win.
		glib-2.0/settings/keyfile | gtk-3.0/settings.ini | libfm/* | pcmanfm/* | mimeapps.list) [ ! -e "$config/$f" ] || continue ;;
		esac
		put "$here/config/$f" "$config/$f"
	done
	# LibreWolf still uses its older folder if there is one, for example from a backup.
	[ ! -d "$HOME/.librewolf" ] ||
		put "$here/config/librewolf/librewolf/librewolf.overrides.cfg" "$HOME/.librewolf/librewolf.overrides.cfg"
	mkdir -p "$HOME/Pictures/Screenshots"
	color_folders
	copy_pipeline_data
}

# Pipeline keeps its subscriptions in one file. A home folder from Fedora has it in the Flatpak's folder.
copy_pipeline_data() {
	from=$HOME/.var/app/de.schmidhuberj.tubefeeder/data/tubefeeder
	to=$HOME/.local/share/tubefeeder
	[ -e "$from/data.sqlite" ] && [ ! -e "$to/data.sqlite" ] || return 0
	mkdir -p "$to"
	cp -r "$from/." "$to/"
	echo "    copied your Pipeline subscriptions from the Flatpak"
}

# Apps look for icons in your home folder first, so these copies replace the standard blue folders.
color_folders() {
	icons=$HOME/.local/share/icons
	mkdir -p "$icons/Adwaita/scalable/places" "$icons/hicolor/scalable/apps" "$icons/hicolor/scalable/actions"
	for f in "$ICONS"/scalable/places/*.svg; do
		sed 's/#438de6/#e0604e/g; s/#62a0ea/#ff7f6b/g; s/#a4caee/#ffb3a6/g; s/#afd4ff/#ffc9c0/g; s/#c0d5ea/#ffd6cf/g' \
			"$f" > "$icons/Adwaita/scalable/places/${f##*/}"
	done
	cp "$icons/Adwaita/scalable/places/folder.svg" "$icons/hicolor/scalable/apps/system-file-manager.svg"
	# The file manager's button for a new tab has no icon of its own in the standard set.
	sed 's/#2e3436/#9a9996/g' "$ICONS/symbolic/actions/tab-new-symbolic.svg" > "$icons/hicolor/scalable/actions/tab-new.svg"
}

cmd_labbar() {
	command -v cargo >/dev/null || die "building labbar needs Rust. Install it with:
  doas apk add --virtual .labbar-build $BUILD_PACKAGES
Then run this again. Afterwards, doas apk del .labbar-build removes it."
	say "Building labbar. This takes a few minutes."
	build=${XDG_CACHE_HOME:-$HOME/.cache}/labbar-build
	rm -rf "$build"
	mkdir -p "$build"
	git clone -q --depth 1 "$LABBAR_REPO" "$build/src"
	(cd "$build/src" && CARGO_HOME="$build/cargo" cargo build --release --locked)
	mkdir -p "$HOME/.local/bin"
	# Replaced in one step, because a running program can't be written to.
	cp "$build/src/target/release/labbar" "$HOME/.local/bin/labbar.new"
	mv "$HOME/.local/bin/labbar.new" "$HOME/.local/bin/labbar"
	echo "    installed ~/.local/bin/labbar ($(git -C "$build/src" log -1 --format='%h, %cs'))"
	rm -rf "$build"
}

case "${1:-}" in
"" | update)
	[ "$(id -u)" != 0 ] || die "run this as your own user, without doas."
	exec doas "$here/install.sh" system "$@" ;;
system) cmd_system "${2:-}" ;;
dotfiles | labbar)
	[ "$(id -u)" != 0 ] || die "run this as your own user, without doas."
	"cmd_$1" ;;
check) shift; exec "$here/check.sh" "$@" ;;
*) sed -n '4,9s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
