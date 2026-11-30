#!/usr/bin/env bash
# omarchy-qml-path.sh — let Orvix's shell load Omarchy's own plugins
#
# Omarchy's bar widgets and panels are QML. They import qs.Commons and qs.Ui,
# which live in Omarchy's shell tree, and Quickshell only registers a folder's
# sibling types (a clock's WallClock, a panel's pieces) when that folder sits
# inside the config it scanned. This prepares both, without copying Omarchy
# and without starting omarchy-shell:
#
#   ~/.local/share/orvix/qml/qs/Commons  ->  $OMARCHY_PATH/shell/Commons
#   ~/.local/share/orvix/qml/qs/Ui       ->  $OMARCHY_PATH/shell/Ui
#   <config>/omarchy-plugins             ->  $OMARCHY_PATH/shell/plugins
#   <config>/omarchy-user-plugins        ->  ~/.config/omarchy/plugins
#   <config>/omarchy-scan/Scan.qml       imports each plugin folder, so the
#                                         scanner registers its types
#
# --exports prints the two variables the shell has to see:
#   ORVIX_OMARCHY=1          shell.qml's //@ if keeps the import off machines
#                            that don't have Omarchy
#   QML_IMPORT_PATH=...      where qs.Commons and qs.Ui resolve
#
# With Omarchy absent this prints nothing and changes nothing. Orvix's shell
# still starts.

set -u

exports=0
if [[ "${1:-}" == "--exports" ]]; then
    exports=1
fi

omarchy="${OMARCHY_PATH:-/usr/share/omarchy}"
cfg="${ORVIX_SHELL_CONFIG:-$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)}"
home="${HOME:-}"

if [[ ! -d "$omarchy/shell/Commons" || ! -d "$omarchy/shell/Ui" || ! -d "$omarchy/shell/plugins" ]]; then
    exit 0
fi
if [[ ! -d "$cfg" ]]; then
    exit 0
fi

qml_root="${XDG_DATA_HOME:-$home/.local/share}/orvix/qml"
mkdir -p "$qml_root/qs"
ln -sfn "$omarchy/shell/Commons" "$qml_root/qs/Commons"
ln -sfn "$omarchy/shell/Ui" "$qml_root/qs/Ui"
ln -sfn "$omarchy/shell/plugins" "$cfg/omarchy-plugins"

user_plugins="${XDG_CONFIG_HOME:-$home/.config}/omarchy/plugins"
if [[ -d "$user_plugins" ]]; then
    ln -sfn "$user_plugins" "$cfg/omarchy-user-plugins"
else
    rm -f "$cfg/omarchy-user-plugins"
fi

# One import per folder that holds a bar widget or a panel entry. `as P0`
# keeps two plugins that both define Panel from colliding. The Item is never
# created; the import is what makes Quickshell scan the folder, which is how
# a clock's WallClock (not itself an Item) becomes a type.
#
# Folders that are not widgets (the bar itself, services, the lock screen)
# stay out: importing one that does not compile fails the whole shell.
scan_dir="$cfg/omarchy-scan"
mkdir -p "$scan_dir"
scan="$scan_dir/Scan.qml"
stamp="$scan_dir/ok"
skip_file="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/omarchy-qml-skip"

generated_skip="$scan_dir/skip"

# A plugin Omarchy replaced should be tried again. The skip list is only
# the folders that failed to compile last time.
if [[ -f "$generated_skip" ]]; then
    if find "$omarchy/shell/plugins" ${user_plugins:+"$user_plugins"} \
        \( -name manifest.json -o -name '*.manifest.json' \) -newer "$generated_skip" -print -quit | grep -q .; then
        rm -f "$generated_skip" "$stamp"
    fi
fi

list_imports() {
    python3 - "$omarchy/shell/plugins" "$user_plugins" "$skip_file" "$generated_skip" <<'PY'
import json, os, sys

system, user = sys.argv[1:3]
skip = set()
for skip_path in sys.argv[3:]:
    if not os.path.isfile(skip_path):
        continue
    with open(skip_path) as fh:
        for line in fh:
            line = line.split("#", 1)[0].strip()
            if line:
                skip.add(line)

def consider(root, prefix):
    if not root or not os.path.isdir(root):
        return
    for dirpath, _dirs, files in os.walk(root):
        manifests = [n for n in files if n == "manifest.json" or n.endswith(".manifest.json")]
        for name in manifests:
            path = os.path.join(dirpath, name)
            try:
                with open(path) as fh:
                    manifest = json.load(fh)
            except (OSError, json.JSONDecodeError):
                continue
            kinds = manifest.get("kinds") or []
            if "bar-widget" not in kinds and "panel" not in kinds:
                continue
            points = manifest.get("entryPoints") or {}
            entry = str(points.get("barWidget") or points.get("panel") or "").strip()
            if not entry:
                continue
            entry_abs = os.path.normpath(os.path.join(os.path.dirname(path), entry))
            if not os.path.isfile(entry_abs):
                continue
            rel = os.path.relpath(os.path.dirname(entry_abs), root)
            if rel.startswith(".."):
                continue
            spec = prefix if rel in ("", ".") else prefix + "/" + rel
            if spec in skip or rel in skip:
                continue
            found.add(spec)

found = set()
consider(system, "../omarchy-plugins")
consider(user, "../omarchy-user-plugins")
for spec in sorted(found):
    print(spec)
PY
}

write_scan() {
    # $1 is a newline-separated list of import paths. Empty is a valid scan:
    # the shell still starts, and no widget folder is pulled in.
    local list=$1 dest=$2 tmp n=0 line
    tmp=$(mktemp)
    {
        printf '%s\n' "import QtQuick"
        if [[ -n "$list" ]]; then
            while IFS= read -r line; do
                [[ -z "$line" ]] && continue
                printf 'import "%s" as P%s\n' "$line" "$n"
                n=$((n + 1))
            done <<<"$list"
        fi
        printf '%s\n' "Item { visible: false; width: 0; height: 0 }"
    } >"$tmp"
    if [[ -f "$dest" ]] && cmp -s "$tmp" "$dest"; then
        rm -f "$tmp"
    else
        mv "$tmp" "$dest"
    fi
}

# Compile Scan.qml in a throwaway config. Success is the sentinel: a QML
# error exits before it, and a hang is a timeout. No window is created.
probe_list() {
    local list=$1 dir log rc
    dir=$(mktemp -d)
    log=$(mktemp)
    ln -sfn "$omarchy/shell/plugins" "$dir/omarchy-plugins"
    if [[ -d "$user_plugins" ]]; then
        ln -sfn "$user_plugins" "$dir/omarchy-user-plugins"
    fi
    mkdir -p "$dir/omarchy-scan"
    write_scan "$list" "$dir/omarchy-scan/Scan.qml"
    cat >"$dir/shell.qml" <<'EOF'
//@ pragma Env QS_NO_RELOAD_POPUP=1
import QtQuick
import Quickshell
import "./omarchy-scan"
ShellRoot {
    Component.onCompleted: {
        console.log("ORVIX_SCAN_OK")
        Qt.quit()
    }
}
EOF
    # Quickshell ignores Qt.quit(), so the probe is killed once the sentinel
    # is printed (the imports compiled) or once it exits on its own.
    env \
        QML_IMPORT_PATH="${qml_root}${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}" \
        ORVIX_OMARCHY=1 \
        quickshell -p "$dir" >"$log" 2>&1 &
    local pid=$!
    local ticks=0
    rc=1
    while ((ticks < 125)); do
        if grep -q ORVIX_SCAN_OK "$log" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            rc=0
            break
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" 2>/dev/null || true
            rc=1
            break
        fi
        sleep 0.2
        ticks=$((ticks + 1))
    done
    if ((rc == 0)); then
        rm -rf "$dir"
        rm -f "$log"
        return 0
    fi
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    # Still running after 25s: not a broken folder, just too slow to judge.
    if ((ticks >= 125)); then
        echo "omarchy-qml-path: probe timed out" >&2
        rm -rf "$dir"
        rm -f "$log"
        return 2
    fi
    # Keep the tail for the one folder we actually drop
    if [[ "${2:-}" == "show" ]]; then
        tail -n 30 "$log" >&2
    fi
    rm -rf "$dir"
    rm -f "$log"
    return 1
}

# Drop folders that do not compile, one at a time. A folder that only fails
# together with another is dropped with its half; the alias on each import
# makes that rare. Prints the paths that still compile.
filter_good() {
    local list=$1 count mid left right
    [[ -z "$list" ]] && return 0
    probe_list "$list"
    local rc=$?
    if ((rc == 0)); then
        printf '%s\n' "$list"
        return 0
    fi
    if ((rc == 2)); then
        # Could not tell. Keep them: an empty scan is worse than a retry
        # next launch, and the shell import stays off until a probe passes.
        return 2
    fi
    count=$(printf '%s\n' "$list" | wc -l)
    if ((count <= 1)); then
        echo "omarchy-qml-path: leaving out $list" >&2
        probe_list "$list" show || true
        printf '%s\n' "$list" >>"$generated_skip"
        return 0
    fi
    mid=$((count / 2))
    left=$(printf '%s\n' "$list" | head -n "$mid")
    right=$(printf '%s\n' "$list" | tail -n +"$((mid + 1))")
    local left_good right_good left_rc right_rc
    left_good=$(filter_good "$left")
    left_rc=$?
    right_good=$(filter_good "$right")
    right_rc=$?
    if ((left_rc == 2 || right_rc == 2)); then
        return 2
    fi
    if [[ -n "$left_good" && -n "$right_good" ]]; then
        printf '%s\n%s\n' "$left_good" "$right_good"
    elif [[ -n "$left_good" ]]; then
        printf '%s\n' "$left_good"
    elif [[ -n "$right_good" ]]; then
        printf '%s\n' "$right_good"
    fi
    return 0
}

imports=""
if command -v python3 >/dev/null 2>&1; then
    imports=$(list_imports || true)
fi
write_scan "$imports" "$scan"

proven=0
if [[ -f "$stamp" ]] && cmp -s "$scan" "$stamp"; then
    proven=1
elif [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] && command -v quickshell >/dev/null 2>&1; then
    probe_list "$imports"
    probe_rc=$?
    if ((probe_rc == 0)); then
        cp -f "$scan" "$stamp"
        proven=1
    elif ((probe_rc == 1)); then
        good=$(filter_good "$imports")
        filter_rc=$?
        if ((filter_rc == 0)); then
            write_scan "$good" "$scan"
            if probe_list "$good"; then
                cp -f "$scan" "$stamp"
                proven=1
            fi
        fi
    fi
fi

# No proven scan: do not tell the shell to import it. Orvix still starts.
if ((exports && proven)); then
    printf 'export ORVIX_OMARCHY=1\n'
    # Prepend, so a path the user already set is still searched after ours
    if [[ -n "${QML_IMPORT_PATH:-}" ]]; then
        printf 'export QML_IMPORT_PATH=%q:%q\n' "$qml_root" "$QML_IMPORT_PATH"
    else
        printf 'export QML_IMPORT_PATH=%q\n' "$qml_root"
    fi
fi
