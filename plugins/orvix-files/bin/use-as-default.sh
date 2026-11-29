#!/bin/sh
# Make Orvix Files the file manager and the upload dialog.
# Backs up a user file once, as <file>.orvix-bak, before the first edit.
set -eu

SOURCE=$(readlink -f "$0")
ROOT=$(unset CDPATH; cd -- "$(dirname "$SOURCE")/.." && pwd)
"$ROOT/bin/ensure.sh"

backup_once() {
    if [ -f "$1" ] && [ ! -e "$1.orvix-bak" ]; then
        cp -a "$1" "$1.orvix-bak"
    fi
}

# Folder opens (xdg-open) and the Apps key.
STATE="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/state.json"
if [ -f "$STATE" ]; then
    python3 - "$STATE" <<'PY'
import json, re, sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
data = json.loads(text)
current = ((data.get("apps") or {}).get("fileManager") or {}).get("command") or ""
if current not in ("", "folio", "dolphin", "org.kde.dolphin"):
    raise SystemExit(0)
block = '"fileManager": {\n      "command": "orvix-files",\n      "desktop": "orvix-files"\n    }'
updated, count = re.subn(r'"fileManager"\s*:\s*\{[^{}]*\}', block, text, count=1)
if count != 1:
    raise SystemExit("fileManager entry was not updated")
path.write_text(updated, encoding="utf-8")
PY
fi

APPS="$ROOT/../../quickshell/.config/quickshell/scripts/default-apps.sh"
if [ ! -x "$APPS" ]; then
    APPS="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/scripts/default-apps.sh"
fi
if [ -f "$APPS" ]; then
    bash "$APPS" apply fileManager orvix-files orvix-files
fi

# Upload / open / save dialogs. The last FileChooser line used to win (kde).
PORTALS="${XDG_CONFIG_HOME:-$HOME/.config}/xdg-desktop-portal/hyprland-portals.conf"
mkdir -p "$(dirname "$PORTALS")"
changed=0
chooser=""
if [ -f "$PORTALS" ]; then
    chooser=$(grep -E 'FileChooser' "$PORTALS" | sed 's/[[:space:]]//g' | paste -sd' ' -)
fi
if [ "$chooser" = "org.freedesktop.impl.portal.FileChooser=orvix" ]; then
    :
else
    if [ -f "$PORTALS" ]; then
        backup_once "$PORTALS"
    fi
    # Keep a default= line that is already there. Drop every FileChooser line
    # and write one, so a second FileChooser=kde cannot win.
    default_line="default=hyprland;gtk"
    if [ -f "$PORTALS" ]; then
        found=$(grep -E '^[[:space:]]*default[[:space:]]*=' "$PORTALS" | head -1 || true)
        if [ -n "$found" ]; then
            default_line=$(printf '%s' "$found" | sed 's/[[:space:]]//g')
        fi
    fi
    cat > "$PORTALS" <<EOF
[preferred]
$default_line
org.freedesktop.impl.portal.FileChooser=orvix
EOF
    changed=1
fi

# Qt's own dialogs were KDE's. GTK dialogs go through the portal, which is Files.
QT6="${XDG_CONFIG_HOME:-$HOME/.config}/qt6ct/qt6ct.conf"
if [ -f "$QT6" ]; then
    backup_once "$QT6"
    if grep -q '^standard_dialogs=' "$QT6"; then
        sed -i 's/^standard_dialogs=.*/standard_dialogs=gtk3/' "$QT6"
    else
        printf '\nstandard_dialogs=gtk3\n' >> "$QT6"
    fi
fi

# GTK file dialogs follow the portal. uwsm applies this at the next login;
# Hyprland's environment.lua applies it to new windows after a reload.
ENV_D="${XDG_CONFIG_HOME:-$HOME/.config}/uwsm/env.d"
mkdir -p "$ENV_D"
if [ ! -f "$ENV_D/orvix-files.sh" ]; then
    printf '%s\n' '#!/bin/sh' 'export GTK_USE_PORTAL=1' > "$ENV_D/orvix-files.sh"
fi

# Already-running portal keeps the previous chooser until it starts again.
if [ "$changed" = 1 ] && command -v systemctl >/dev/null 2>&1; then
    systemctl --user restart xdg-desktop-portal.service >/dev/null 2>&1 || true
fi
