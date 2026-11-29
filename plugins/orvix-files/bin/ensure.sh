#!/bin/sh
# Install Orvix Files where the session can find it: launcher, folder handler,
# file-chooser portal, and "show in folder". Safe to run more than once.
# Does not change which app is the default; bin/use-as-default.sh does that.
set -eu

SOURCE=$(readlink -f "$0")
ROOT=$(unset CDPATH; cd -- "$(dirname "$SOURCE")/.." && pwd)
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN="${HOME}/.local/bin"

mkdir -p "$BIN" \
    "$DATA/applications" \
    "$DATA/dbus-1/services" \
    "$DATA/xdg-desktop-portal/portals"

ln -sfn "$ROOT/bin/orvix-files" "$BIN/orvix-files"
ln -sfn "$ROOT/bin/orvix-files-portal" "$BIN/orvix-files-portal"
chmod +x "$ROOT/bin/orvix-files" "$ROOT/bin/orvix-files-portal" "$ROOT/bin/files-ops" "$ROOT/bin/ensure.sh" "$ROOT/bin/use-as-default.sh"

cat > "$DATA/applications/orvix-files.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Files
GenericName=File manager
Comment=Orvix files, from Pinax
Exec=orvix-files %U
Icon=system-file-manager
Terminal=false
StartupNotify=true
StartupWMClass=orvix-files
Categories=System;FileManager;
MimeType=inode/directory;
EOF

cat > "$DATA/dbus-1/services/org.freedesktop.impl.portal.desktop.orvix.service" <<EOF
[D-BUS Service]
Name=org.freedesktop.impl.portal.desktop.orvix
Exec=$BIN/orvix-files-portal
EOF

cat > "$DATA/dbus-1/services/org.freedesktop.FileManager1.service" <<EOF
[D-BUS Service]
Name=org.freedesktop.FileManager1
Exec=$BIN/orvix-files-portal
EOF

cat > "$DATA/xdg-desktop-portal/portals/orvix.portal" <<EOF
[portal]
DBusName=org.freedesktop.impl.portal.desktop.orvix
Interfaces=org.freedesktop.impl.portal.FileChooser;
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DATA/applications" >/dev/null 2>&1 || true
fi
