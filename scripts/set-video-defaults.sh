#!/bin/bash
# Open every video type in mpv instead of Omaview: each video type mpv declares,
# plus each one Omarchy hands to Omaview. xdg-mime writes them to
# ~/.config/mimeapps.list, which Folio and xdg-open read. That file isn't stowed:
# xdg-mime rewrites it in place, which would replace a link with a plain file.
set -euo pipefail

desktop=/usr/share/applications/mpv.desktop
if [[ ! -f $desktop ]]; then
  echo "mpv isn't installed; video stays with Omaview"
  exit 0
fi

mapfile -t types < <(
  {
    grep '^MimeType=' "$desktop" | cut -d= -f2 | tr ';' '\n'
    grep -o '^video/[^=]*' /usr/share/applications/mimeapps.list 2>/dev/null || true
  } | grep '^video/' | sort -u
)

xdg-mime default mpv.desktop "${types[@]}"
echo "mpv opens ${#types[@]} video types"
