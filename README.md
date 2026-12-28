# labwc desktop for Alpine Linux on the M1

A traditional desktop (windows, title bars, a top bar, workspaces) for an Apple Silicon Mac running
Alpine Linux `edge`, built to use as little memory as possible. The target is 300–400 MB in use
after login, on a Mac with 8 GB.

It is the Alpine version of [asahi-labwc-dotfiles](https://github.com/gureetk/asahi-labwc-dotfiles),
which stays as it was on Fedora. [labbar](https://github.com/gureetk/labbar) replaces Waybar and the
settings windows, and its coral (`#ff7f6b`) is the accent everywhere.

## Try it from the USB drive first

The rescue USB drive that `alpine-m1.sh usb` makes can run the whole desktop, so you can judge it and
its memory use before anything on the internal disk is erased. Start the Mac from the drive, choose
"Alpine Linux", log in as `root` with Wi-Fi connected, then:

```sh
apk add -U git
git clone https://github.com/gureetk/asahi-alpine-dotfiles.git
cd asahi-alpine-dotfiles
./try-on-usb.sh
```

It asks for a password for a new user called `trial`, and installs everything in a copy of the rescue
system. The drive needs 4 GB of free space. After `reboot`, the start menu picks "Desktop trial" by
itself. Two minutes after login, a message shows the memory in use.

"Alpine Linux" in the same menu is still the rescue system. To remove the trial, start that and run
`./try-on-usb.sh clean`. The trial has no swap, so it doesn't show how the Mac behaves when memory
runs out. Don't run `apk upgrade` in it, because its kernel has to stay the same as the drive's.

Don't let the Mac sleep in the trial: keep the lid open and the charger connected. Linux loses USB
drives when an M1 Mac sleeps ([a known problem](https://lr.eu.psf.lt/r/AsahiLinux/comments/1dvuvpu/linux_not_reading_external_ssd_after_suspend)),
and then programs stop starting until you restart. A system on the internal disk doesn't have this.

## Install

You need the encrypted Alpine that `alpine-m1.sh internal` installs, started from the internal disk
and connected to Wi-Fi. Log in as your own user, then:

```sh
doas apk add git
git clone https://github.com/gureetk/asahi-alpine-dotfiles.git
cd asahi-alpine-dotfiles
./install.sh
```

It asks for your password once, and stops before changing anything if a package is missing. It only
skips apps such as the browsers and `yt-dlp` (for YouTube) when Alpine can't install them that day, and
says so. `./install.sh update` tries them again. Building
labbar takes a few minutes. Then restart with `doas reboot`, log in, open a terminal with Ctrl+Enter
and run `./install.sh check` in the same folder. It tests the graphics, sound, video and services.

| Command | What it does |
| :--- | :--- |
| `./install.sh` | Everything: programs, system settings, dotfiles and labbar |
| `./install.sh update` | The same without building labbar, which is much faster |
| `./install.sh dotfiles` | Copies the dotfiles again |
| `./install.sh labbar` | Builds the newest labbar. Needs `doas apk add --virtual .labbar-build cargo rust build-base` first, and `doas apk del .labbar-build` afterwards |
| `./install.sh check` | Tests the finished desktop. Changes no settings |
| `./install.sh check memory` | Shows the memory in use and the biggest programs. Works on any Linux, to compare |
| `./install.sh check video` | Tests the graphics and video chips with real videos, in three or four minutes |

**To update,** run `git pull` and `./install.sh update`, then restart. A file you changed is kept beside the new one, as
`<name>.bak-<date>`. Your sleep timers, display scale, dark style, and file
manager settings are never replaced.

The script never installs `m1n1`, `u-boot-asahi` or GRUB, because those change how the Mac starts.

## Using it

**Command and Control are swapped.** Cmd+C and Cmd+V copy and paste, and Control is for the desktop.
Press **Ctrl+?** for a list of every shortcut. The first ones to know:

| Keys | Action |
| :--- | :--- |
| Ctrl+Space or Ctrl+D | App launcher |
| Ctrl+Enter | Terminal |
| Ctrl+E | Files |
| Ctrl+Shift+Q | Close window |
| Ctrl+1 … 4 | Go to a workspace |
| Ctrl+Shift+S | Screenshot of an area |
| Ctrl+Cmd+Q | Lock |
| Ctrl+Shift+E | Power menu |

- **Bar:** Wi-Fi, Bluetooth, sound, clipboard history, brightness, battery, calendar and power are in
  [labbar](https://github.com/gureetk/labbar#readme).
- **Right-click the desktop** for display scale, dark style, and power and sleep settings.
- **Files:** Ctrl+E opens PCManFM. Click a USB stick in its sidebar to open it, and click the arrow beside
  it before you unplug it. The internal disk's partitions are hidden, and nothing is mounted by itself.
- **Archives:** right-click files in PCManFM to pack them, or an archive to unpack it.
- **Terminal:** Bash, with Tab completion and a history of 10,000 commands. `man NAME` shows the manual.
- **Pipeline's subscriptions:** if your home folder has the data of Pipeline's Flatpak, from
  `~/.var/app/de.schmidhuberj.tubefeeder`, `./install.sh dotfiles` copies it. Do that before you open
  Pipeline for the first time.
- **Lid and power button:** both lock the screen and put the Mac to sleep.
- **YouTube:** Pipeline plays videos in `mpv`, which decodes them on the M1's video chip. To check,
  run `mpv -v 'VIDEO-URL' 2>&1 | grep -i 'hardware decoding'`. It should say `vaapi`.
- **Resuming:** `mpv` continues a file or YouTube video where you left off, also from Pipeline. It saves
  the position every 10 seconds, so a shutdown or a broken-off stream doesn't lose it. A video that
  played to the end starts from the beginning. The positions are in `~/.local/state/mpv/watch_later`.
- **Video on the processor:** `mpv` says so on screen when a video doesn't play on the video chip.
  That is normal for AV1, which the M1's chip can't play.
- **H.264 and HEVC:** Alpine leaves these out of the video chip's firmware because of their patents.
  `/etc/apk/commit_hooks.d/50-video-formats` turns them on, also after an update. To go back to
  Alpine's own firmware, remove it and restart:
  `doas rm /etc/apk/commit_hooks.d/50-video-formats /lib/firmware/updates/apple/avd-fw-v2-t0.bin`

## What runs in the background

| Program | For |
| :--- | :--- |
| `labwc` | Windows, title bars and menus |
| `labbar` | Bar, control center and clipboard |
| `mako` | Notifications, and the volume and brightness pop-ups |
| `swayidle`, started by `idle.sh` | Screen off, lock and sleep timers |
| `pipewire`, `wireplumber`, `pipewire-pulse` | Sound |

They all start in `~/.config/labwc/autostart`. PipeWire starts there and not as an OpenRC user
service, so that it shares the session's D-Bus and needs no supervisor processes. The system services
are `elogind`, `polkit`, `greetd`, `iwd`, `bluetooth`, `speakersafetyd`, `nftables` and `earlyoom`.
**Never remove `speakersafetyd`:** it protects the speakers.

`gvfs` and `udisks2` are for USB sticks and the trash. A small part of `gvfs`, about 2 MB, runs from the
start. The rest starts when you first open the file manager, and then stays. That adds about 13 MB.

## Changing things

| To change | Edit |
| :--- | :--- |
| Shortcuts, mouse, touchpad, workspaces | `~/.config/labwc/rc.xml` |
| Window and menu colors | `~/.config/labwc/themerc-override` |
| Bar colors | `~/.config/labbar/theme.toml` |
| Launcher, notifications, lock screen, terminal | `~/.config/{fuzzel/fuzzel.ini,mako/config,swaylock/config,foot/foot.ini}` |
| Which app opens which file | `~/.config/mimeapps.list` |
| Accents in apps | `~/.config/gtk-3.0/gtk.css` and `~/.config/gtk-4.0/gtk.css` |
| Login screen | `/usr/local/bin/labwc-greeter` |
| Command and Control swap | `~/.config/labwc/environment` |
| Memory settings | `/etc/local.d/memory.start` and `/etc/conf.d/earlyoom` |

For another accent, replace `ff7f6b` in all of these. Ctrl+Shift+C reloads labwc's own files. The
rest is read at the next login.

## If something goes wrong

- **No login screen:** hold fn and press Ctrl+Option+F2, log in, and run
  `doas rc-update del greetd default && doas reboot`.
- **The desktop closes again right after login:** the reason is in `~/.local/state/labwc.log`.
- **A package change broke it:** `doas m1-rollback list` shows the snapshots, and
  `doas m1-rollback restore NAME` goes back to one. Your home folder is not part of them.
- **Something else:** `./install.sh check` says which part fails.

## Layout

```
install.sh      the installer
check.sh        the tests behind "./install.sh check"
try-on-usb.sh   the trial on the rescue USB drive
config/         copied to ~/.config
system/         copied to /
tests/          installs everything in an Alpine container, and runs the USB trial in a virtual machine
```
