#!/bin/sh
# Usage: screenshot.sh [area|full]
# Saves to ~/Pictures/Screenshots, copies to the clipboard and shows a notification.

dir="$HOME/Pictures/Screenshots"
file="$dir/$(date +%Y-%m-%d_%H-%M-%S).png"
mkdir -p "$dir"

case "${1:-area}" in
area)
	geometry=$(slurp) || exit 0	# Esc cancels
	grim -g "$geometry" "$file" || exit 1 ;;
full) grim "$file" || exit 1 ;;
*) echo "usage: $0 [area|full]" >&2; exit 1 ;;
esac

wl-copy --type image/png < "$file"
notify-send -t 3000 -i "$file" "Screenshot saved" "Copied to the clipboard"
