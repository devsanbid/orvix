#!/usr/bin/env bash
# app-themes.sh - The Orvix theme in every app that can take one
#
#   app-themes.sh            read a palette JSON on stdin, render and apply
#   app-themes.sh --render   only render into ~/.cache/orvix/apps
#
# stdin is the shell's current theme:
#
#   { "palette": {...}, "terminal": {...}, "scheme": "dark",
#     "syncOmarchy": true }
#
# Rendering reuses Omarchy's themed templates in a throwaway HOME, so every
# app Omarchy ships a template for (alacritty, btop, chromium, claude, fcitx5,
# foot, helix, herdr, hermes, obsidian, pi, t3code, vscode, ...) gets the
# Orvix palette in its own format. Zed comes from Omarchy's omazed generator.
# Sublime, Firefox, and the fallbacks for when Omarchy is not installed come
# from the templates in .data/apps.
#
# Folio, Omacut, Omaview, Omawrite, Omacalc, Omasnap, Hype, Monologue and
# Signed read the live snapshot at
# ~/.local/state/omarchy/current/theme/colors.toml. While Orvix is driving
# the colors (syncOmarchy is not false), that snapshot's colors.toml and
# qtengine.colors are updated. Packaged themes and a theme you wrote are
# not touched. Set syncOmarchy false when Orvix is following Omarchy.
#
# Applying only touches apps that are installed, and each file is reached
# through a marked import or a generated file, so the user's own config is
# kept (and backed up once as <file>.orvix-bak).

set -uo pipefail

SELF="$(realpath "${BASH_SOURCE[0]}")"
DOTS_DIR="$(cd "$(dirname "$SELF")/../../../.." && pwd)"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/orvix/apps"
OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
OMARCHY_BIN="$OMARCHY_PATH/bin"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"

# palette key -> colour, filled by build_colors
declare -A COLORS=()

die() {
    echo "app-themes: $*" >&2
    exit 1
}

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# One key from a JSON object, with a fallback for a missing or empty value
jget() {
    jq -r --arg k "$2" --arg d "$3" 'if (.[$k] // "") == "" then $d else .[$k] end' <<<"$1" 2>/dev/null || printf '%s' "$3"
}

hex_to_rgb() {
    local h=${1#\#}
    printf '%d %d %d' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"
}

mix() {
    local a=${1#\#} b=${2#\#} pct=${3%\%}
    local ar ag ab br bg bb
    read -r ar ag ab <<<"$(hex_to_rgb "$a")"
    read -r br bg bb <<<"$(hex_to_rgb "$b")"
    printf '#%02x%02x%02x' \
        $(((ar * (100 - pct) + br * pct) / 100)) \
        $(((ag * (100 - pct) + bg * pct) / 100)) \
        $(((ab * (100 - pct) + bb * pct) / 100))
}

# A path with $HOME shortened to ~ (for config files that expand it)
tilde_path() {
    if [[ "$1" == "$HOME"/* ]]; then
        printf '~%s' "${1#"$HOME"}"
    else
        printf '%s' "$1"
    fi
}

# Back up a user file once, before Orvix first edits it
backup_once() {
    [[ -f "$1" && ! -e "$1.orvix-bak" ]] && cp -p "$1" "$1.orvix-bak"
    return 0
}

# Bats sets BATS_TEST_FILENAME. Signalling or retinting then would hit the
# user's real session, whose HOME this script is not using.
live_session() {
    [[ -z ${BATS_TEST_FILENAME:-} ]]
}

# key = "value" (btop, helix)
set_conf_kv() {
    local file="$1" key="$2" value="$3"
    mkdir -p "$(dirname "$file")" 2>/dev/null || return 1
    [[ -f "$file" ]] || : >"$file"
    if grep -qE "^[[:space:]]*${key}[[:space:]]*=" "$file"; then
        sed -i -E "s|^[[:space:]]*${key}[[:space:]]*=.*|${key} = ${value}|" "$file"
    else
        printf '%s = %s\n' "$key" "$value" >>"$file"
    fi
}

# Key=value (fcitx5)
set_ini_kv() {
    local file="$1" key="$2" value="$3"
    mkdir -p "$(dirname "$file")" 2>/dev/null || return 1
    [[ -f "$file" ]] || : >"$file"
    if grep -qE "^[[:space:]]*${key}[[:space:]]*=" "$file"; then
        sed -i -E "s|^[[:space:]]*${key}[[:space:]]*=.*|${key}=${value}|" "$file"
    else
        printf '%s=%s\n' "$key" "$value" >>"$file"
    fi
}

# A JSON string value in a JSONC file (VS Code, Zed, Sublime settings):
# comments and trailing commas stay, so jq cannot be used there. `value` is
# the bare string; it is quoted and escaped here.
set_jsonc_string() {
    local file="$1" key="$2" value="$3"
    mkdir -p "$(dirname "$file")" 2>/dev/null || return 1
    [[ -f "$file" ]] || printf '{\n}\n' >"$file"
    local json
    json=$(printf '%s' "$value" | sed 's/\\/\\\\/g; s/"/\\"/g')
    json=${json//&/\\&}
    json=${json//|/\\|}
    if grep -qE "\"$key\"[[:space:]]*:" "$file"; then
        sed -i --follow-symlinks -E \
            "s|(\"$key\"[[:space:]]*:[[:space:]]*\")[^\"]*(\")|\1$json\2|" "$file"
    else
        # `|` so a value with slashes (a Sublime scheme path) stays intact
        sed -i --follow-symlinks -E "0,/\{/{s|\{|{\n  \"$key\": \"$json\",|}" "$file"
    fi
}

# A JSON value in a strict JSON file (Obsidian, Claude, Pi)
json_set() {
    local file="$1" filter="$2"
    mkdir -p "$(dirname "$file")" 2>/dev/null || return 1
    [[ -f "$file" ]] || printf '{\n}\n' >"$file"
    local tmp
    tmp=$(mktemp "$file.XXXXXX") || return 1
    if jq "$filter" "$file" >"$tmp" 2>/dev/null; then
        mv "$tmp" "$file"
    else
        rm -f "$tmp"
        return 1
    fi
}

# {{key}} substitution for the small templates in .data/apps
render_simple() {
    local tpl="$1" out="$2" line key
    [[ -f "$tpl" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        for key in "${!COLORS[@]}"; do
            line=${line//"{{$key}}"/${COLORS[$key]}}
        done
        printf '%s\n' "$line"
    done <"$tpl" >"$out"
}

# ---------------------------------------------------------------------------
# Palette -> Omarchy colors.toml
# ---------------------------------------------------------------------------

build_colors() {
    local pal="$1" term="$2" scheme="$3"

    local bg fg accent surface0 surface1 surface2 surface3 muted subtext success warning error
    bg=$(jget "$pal" background "#1a1b26")
    fg=$(jget "$pal" text "#c0caf5")
    accent=$(jget "$pal" accent "#7aa2f7")
    surface0=$(jget "$pal" surface0 "#24283b")
    surface1=$(jget "$pal" surface1 "#292e42")
    surface2=$(jget "$pal" surface2 "#414868")
    surface3=$(jget "$pal" surface3 "#565f89")
    muted=$(jget "$pal" muted "#545c7e")
    subtext=$(jget "$pal" subtext "#a9b1d6")
    success=$(jget "$pal" success "#9ece6a")
    warning=$(jget "$pal" warning "#e0af68")
    error=$(jget "$pal" error "#f7768e")

    local t_bg t_fg t_cursor t_sel_bg t_sel_fg
    t_bg=$(jget "$term" background "$bg")
    t_fg=$(jget "$term" foreground "$fg")
    t_cursor=$(jget "$term" cursor "$accent")
    t_sel_bg=$(jget "$term" selectionBackground "$surface2")
    t_sel_fg=$(jget "$term" selectionForeground "$t_fg")

    # The ANSI palette the theme already carries. The fallbacks step through
    # the shell palette rather than inventing colours.
    local c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 c10 c11 c12 c13 c14 c15 c16 c17
    c0=$(jget "$term" color0 "$surface0")
    c1=$(jget "$term" color1 "$error")
    c2=$(jget "$term" color2 "$success")
    c3=$(jget "$term" color3 "$warning")
    c4=$(jget "$term" color4 "$accent")
    c5=$(jget "$term" color5 "$muted")
    c6=$(jget "$term" color6 "$surface3")
    c7=$(jget "$term" color7 "$subtext")
    c8=$(jget "$term" color8 "$surface3")
    c9=$(jget "$term" color9 "$c1")
    c10=$(jget "$term" color10 "$c2")
    c11=$(jget "$term" color11 "$c3")
    c12=$(jget "$term" color12 "$c4")
    c13=$(jget "$term" color13 "$c5")
    c14=$(jget "$term" color14 "$c6")
    c15=$(jget "$term" color15 "$t_fg")
    c16=$(jget "$term" color16 "$c3")
    c17=$(jget "$term" color17 "$muted")

    local orange brown
    orange=$c16
    brown=$c17

    COLORS=()
    COLORS[mode]="$scheme"
    COLORS[theme_type]="$scheme"
    COLORS[accent]="$accent"
    COLORS[selection]="$t_sel_bg"
    COLORS[selection_background]="$t_sel_bg"
    COLORS[selection_foreground]="$t_sel_fg"
    COLORS[muted]="$muted"
    COLORS[background]="$t_bg"
    COLORS[dark_background]="$(mix "$t_bg" "#000000" 15)"
    COLORS[darker_background]="$(mix "$t_bg" "#000000" 30)"
    COLORS[lighter_background]="$surface0"
    COLORS[foreground]="$t_fg"
    COLORS[dark_foreground]="$c8"
    COLORS[light_foreground]="$subtext"
    COLORS[bright_foreground]="$c15"
    COLORS[cursor]="$t_cursor"
    COLORS[red]="$c1"
    COLORS[yellow]="$c3"
    COLORS[orange]="$orange"
    COLORS[green]="$c2"
    COLORS[cyan]="$c6"
    COLORS[blue]="$c4"
    COLORS[magenta]="$c5"
    COLORS[brown]="$brown"
    COLORS[bright_red]="$c9"
    COLORS[bright_yellow]="$c11"
    COLORS[bright_green]="$c10"
    COLORS[bright_cyan]="$c14"
    COLORS[bright_blue]="$c12"
    COLORS[bright_magenta]="$c13"

    # The small templates use the shell palette's own names
    # ANSI black and white. The app templates use background and foreground
    # for those slots; these stay for a template that asks by number.
    COLORS[color0]="$c0"
    COLORS[color7]="$c7"
    COLORS[surface0]="$surface0"
    COLORS[surface1]="$surface1"
    COLORS[surface2]="$surface2"
    COLORS[surface3]="$surface3"
    COLORS[text]="$fg"
    COLORS[subtext]="$subtext"
    COLORS[success]="$success"
    COLORS[warning]="$warning"
    COLORS[error]="$error"
}

write_colors_toml() {
    cat >"$CACHE/colors.toml" <<EOF
mode = "${COLORS[mode]}"

accent = "${COLORS[accent]}"
selection = "${COLORS[selection]}"
muted = "${COLORS[muted]}"

background = "${COLORS[background]}"
dark_background = "${COLORS[dark_background]}"
darker_background = "${COLORS[darker_background]}"
lighter_background = "${COLORS[lighter_background]}"

foreground = "${COLORS[foreground]}"
dark_foreground = "${COLORS[dark_foreground]}"
light_foreground = "${COLORS[light_foreground]}"
bright_foreground = "${COLORS[bright_foreground]}"

red = "${COLORS[red]}"
yellow = "${COLORS[yellow]}"
orange = "${COLORS[orange]}"
green = "${COLORS[green]}"
cyan = "${COLORS[cyan]}"
blue = "${COLORS[blue]}"
magenta = "${COLORS[magenta]}"
brown = "${COLORS[brown]}"

bright_red = "${COLORS[bright_red]}"
bright_yellow = "${COLORS[bright_yellow]}"
bright_green = "${COLORS[bright_green]}"
bright_cyan = "${COLORS[bright_cyan]}"
bright_blue = "${COLORS[bright_blue]}"
bright_magenta = "${COLORS[bright_magenta]}"
EOF
}

# ---------------------------------------------------------------------------
# Rendering
# ---------------------------------------------------------------------------

# Omarchy's own renderer, in a throwaway HOME so the live Omarchy theme
# directory is never touched. If Omarchy is not installed, the apps whose
# files come from its templates are simply left alone.
render_omarchy() {
    local renderer=""
    # An empty ORVIX_THEME_RENDERER skips Omarchy, so the fallbacks run.
    if [[ -n ${ORVIX_THEME_RENDERER+x} ]]; then
        renderer=$ORVIX_THEME_RENDERER
    elif command -v omarchy-theme-set-templates >/dev/null 2>&1; then
        renderer=$(command -v omarchy-theme-set-templates)
    elif [[ -x "$OMARCHY_BIN/omarchy-theme-set-templates" ]]; then
        renderer="$OMARCHY_BIN/omarchy-theme-set-templates"
    fi
    [[ -n "$renderer" && -x "$renderer" ]] || return 0

    local home theme_dir file
    home=$(mktemp -d) || return 1
    theme_dir="$home/.local/state/omarchy/current/next-theme"
    mkdir -p "$theme_dir" || {
        rm -rf "$home"
        return 1
    }
    cp "$CACHE/colors.toml" "$theme_dir/colors.toml" || {
        rm -rf "$home"
        return 1
    }

    PATH="$OMARCHY_BIN:$PATH" HOME="$home" OMARCHY_PATH="$OMARCHY_PATH" \
        "$renderer" >/dev/null 2>&1 || true

    for file in "$theme_dir"/*; do
        [[ -f "$file" ]] || continue
        [[ "$(basename "$file")" == "colors.toml" ]] && continue
        cp -f "$file" "$CACHE/"
    done
    rm -rf "$home"
}

# Zed's generator takes an Omarchy colors.toml. Its theme is renamed Orvix.
# $1 is light or dark; it is not visible from main's local variables.
render_zed() {
    local scheme="${1:-dark}"
    local generator="" template=""
    if [[ -n ${ORVIX_ZED_GENERATOR+x} ]]; then
        generator=$ORVIX_ZED_GENERATOR
    elif command -v omazed-generator.sh >/dev/null 2>&1; then
        generator=$(command -v omazed-generator.sh)
    elif [[ -x /usr/bin/omazed-generator.sh ]]; then
        generator=/usr/bin/omazed-generator.sh
    fi
    [[ -n "$generator" && -x "$generator" ]] || return 0

    template="$(dirname "$generator")/omazed-theme.tpl"
    [[ -f "$template" ]] || template=/usr/bin/omazed-theme.tpl
    [[ -f "$template" ]] || return 0

    local out
    out=$(mktemp -d) || return 1
    if "$generator" "$CACHE/colors.toml" "$out" "$template" "$scheme" opaque >/dev/null 2>&1 &&
        [[ -f "$out/omazed.json" ]]; then
        sed 's/"Omazed"/"Orvix"/g' "$out/omazed.json" >"$CACHE/zed.json"
    fi
    rm -rf "$out"
}

# Display names in the generated files, without touching colours
rename_generated() {
    [[ -f "$CACHE/vscode-theme.json" ]] && sed -i 's/"name": "Omarchy"/"name": "Orvix"/' "$CACHE/vscode-theme.json"
    [[ -f "$CACHE/claude.json" ]] && sed -i 's/"name": "Omarchy"/"name": "Orvix"/' "$CACHE/claude.json"
    [[ -f "$CACHE/t3code.json" ]] && sed -i 's/"name": "Omarchy"/"name": "Orvix"/' "$CACHE/t3code.json"
    [[ -f "$CACHE/pi.json" ]] && sed -i 's/"name": "omarchy-system"/"name": "orvix-system"/' "$CACHE/pi.json"
    [[ -f "$CACHE/fcitx5-theme.conf" ]] && sed -i 's/^Name=Omarchy/Name=Orvix/; s/Omarchy theme/Orvix theme/' "$CACHE/fcitx5-theme.conf"
    [[ -f "$CACHE/hermes.yaml" ]] && sed -i 's/^name: omarchy/name: orvix/; s/^description: Omarchy system theme/description: Orvix system theme/' "$CACHE/hermes.yaml"
    [[ -f "$CACHE/obsidian.css" ]] && sed -i 's/Omarchy Theme for Obsidian/Orvix Theme for Obsidian/' "$CACHE/obsidian.css"
}

# Used when Omarchy (or omazed) is not installed, and for Sublime and Firefox
# always. A file the renderer already wrote is left as it is.
write_fallbacks() {
    [[ -f "$CACHE/alacritty.toml" ]] || render_simple "$DOTS_DIR/.data/apps/alacritty.toml" "$CACHE/alacritty.toml" || true
    [[ -f "$CACHE/vscode-theme.json" ]] || render_simple "$DOTS_DIR/.data/apps/vscode-theme.json" "$CACHE/vscode-theme.json" || true
    [[ -f "$CACHE/zed.json" ]] || render_simple "$DOTS_DIR/.data/apps/zed.json" "$CACHE/zed.json" || true
    if [[ ! -f "$CACHE/chromium.theme" ]]; then
        local r g b
        read -r r g b <<<"$(hex_to_rgb "${COLORS[background]}")"
        printf '%s,%s,%s\n' "$r" "$g" "$b" >"$CACHE/chromium.theme"
    fi
}

# ---------------------------------------------------------------------------
# Applying
# ---------------------------------------------------------------------------

apply_alacritty() {
    local conf="$CONFIG/alacritty/alacritty.toml"
    [[ -f "$CACHE/alacritty.toml" ]] || return 0
    local import
    import=$(tilde_path "$CACHE/alacritty.toml")
    if [[ ! -f "$conf" ]]; then
        { command -v alacritty >/dev/null 2>&1 || [[ -d "$CONFIG/alacritty" ]]; } || return 0
        mkdir -p "$(dirname "$conf")"
        printf '[general]\nimport = [ "%s" ]\n' "$import" >"$conf"
    elif grep -qF "orvix/apps/alacritty.toml" "$conf"; then
        :
    elif grep -qF "omarchy/current/theme/alacritty.toml" "$conf"; then
        # A second general.import key is invalid TOML, so the Omarchy path
        # is swapped for Orvix. Later imports still override earlier ones.
        backup_once "$conf"
        sed -i --follow-symlinks \
            -e "s|~/.local/state/omarchy/current/theme/alacritty.toml|${import}|g" \
            -e "s|${HOME}/.local/state/omarchy/current/theme/alacritty.toml|${import}|g" \
            "$conf"
    elif grep -qE '^[[:space:]]*(general\.)?import[[:space:]]*=' "$conf"; then
        backup_once "$conf"
        sed -i --follow-symlinks -E \
            "s|^([[:space:]]*(general\\.)?import[[:space:]]*=[[:space:]]*\\[[^]]*)\\]|\\1, \"${import}\"]|" \
            "$conf"
    else
        backup_once "$conf"
        printf '\n# Orvix theme (managed)\ngeneral.import = [ "%s" ]\n' "$import" >>"$conf"
    fi
    # Alacritty reloads its config on SIGUSR1
    live_session && pkill -USR1 -x alacritty 2>/dev/null || true
}

apply_btop() {
    local dir="$CONFIG/btop"
    [[ -d "$dir" && -f "$CACHE/btop.theme" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/btop.theme" "$dir/themes/orvix.theme"
    set_conf_kv "$dir/btop.conf" "color_theme" '"orvix"'
    live_session && pkill -USR2 -x btop 2>/dev/null || true
}

apply_foot() {
    local dir="$CONFIG/foot"
    [[ -d "$dir" && -f "$CACHE/foot.ini" ]] || return 0
    cp -f "$CACHE/foot.ini" "$dir/orvix-theme.ini"
    local conf="$dir/foot.ini"
    [[ -f "$conf" ]] || return 0
    if ! grep -qF "orvix-theme.ini" "$conf"; then
        backup_once "$conf"
        printf '\n# Orvix theme (managed)\ninclude=%s/orvix-theme.ini\n' "$(tilde_path "$dir")" >>"$conf"
    fi
    # foot only reads its config at launch; retint open windows with OSC
    live_session || return 0
    local osc
    command -v omarchy-theme-osc >/dev/null 2>&1 || return 0
    osc=$(omarchy-theme-osc "$CACHE/colors.toml" 2>/dev/null) || return 0
    [[ -n "$osc" ]] || return 0
    local pid children child tty
    for pid in $(pgrep -x foot 2>/dev/null); do
        children=$(cat "/proc/$pid/task/$pid/children" 2>/dev/null || pgrep -P "$pid" 2>/dev/null)
        for child in $children; do
            tty=$(readlink "/proc/$child/fd/1" 2>/dev/null)
            [[ "$tty" == /dev/pts/* ]] && printf '%s' "$osc" >"$tty" 2>/dev/null || true
        done
    done
}

apply_helix() {
    local dir="$CONFIG/helix"
    [[ -d "$dir" && -f "$CACHE/helix.toml" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/helix.toml" "$dir/themes/orvix.toml"
    set_conf_kv "$dir/config.toml" "theme" '"orvix"'
    live_session && pkill -USR1 -x helix 2>/dev/null || true
}

apply_obsidian() {
    local json="$CONFIG/obsidian/obsidian.json"
    [[ -f "$json" && -f "$CACHE/obsidian.css" ]] || return 0
    local vault
    while IFS= read -r vault; do
        [[ -n "$vault" && -d "$vault/.obsidian" ]] || continue
        local dir="$vault/.obsidian/themes/Orvix"
        mkdir -p "$dir"
        cp -f "$CACHE/obsidian.css" "$dir/theme.css"
        if [[ ! -f "$dir/manifest.json" ]]; then
            cat >"$dir/manifest.json" <<'EOF'
{
  "name": "Orvix",
  "version": "1.0.0",
  "minAppVersion": "0.16.0",
  "description": "Follows the Orvix desktop theme",
  "author": "Orvix"
}
EOF
        fi
        json_set "$vault/.obsidian/appearance.json" '.cssTheme = "Orvix"'
    done < <(jq -r '.vaults | values[].path' "$json" 2>/dev/null)
}

apply_fcitx5() {
    [[ -d "$CONFIG/fcitx5" && -f "$CACHE/fcitx5-theme.conf" ]] || return 0
    local dir="$DATA/fcitx5/themes/orvix"
    mkdir -p "$dir"
    cp -f "$CACHE/fcitx5-theme.conf" "$dir/theme.conf"
    local glyph
    for glyph in /usr/share/fcitx5/themes/default/*.svg; do
        [[ -e "$glyph" ]] && ln -sfn "$glyph" "$dir/${glyph##*/}"
    done
    local conf="$CONFIG/fcitx5/conf/classicui.conf"
    if [[ -f "$conf" ]]; then
        local current
        current=$(sed -n 's/^Theme=//p' "$conf" | tail -1)
        if [[ -z "$current" || "$current" == "default" || "$current" == "omarchy" || "$current" == "orvix" ]]; then
            set_ini_kv "$conf" "Theme" "orvix"
            set_ini_kv "$conf" "DarkTheme" "orvix"
        fi
    fi
    live_session && busctl --user --auto-start=no call org.fcitx.Fcitx5 /controller org.fcitx.Fcitx.Controller1 \
        ReloadAddonConfig s classicui >/dev/null 2>&1 || true
}

apply_claude() {
    local dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    [[ -d "$dir" && -f "$CACHE/claude.json" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/claude.json" "$dir/themes/orvix.json"
    local settings="$dir/settings.json" current=""
    [[ -f "$settings" ]] && current=$(jq -r '.theme // empty' "$settings" 2>/dev/null)
    if [[ -z "$current" || "$current" == "custom:omarchy" || "$current" == "custom:orvix" ]]; then
        json_set "$settings" '.theme = "custom:orvix"'
    fi
}

apply_pi() {
    local dir="$HOME/.pi/agent"
    [[ -d "$dir" && -f "$CACHE/pi.json" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/pi.json" "$dir/themes/orvix-system.json"
    local settings="$dir/settings.json" current=""
    [[ -f "$settings" ]] && current=$(jq -r '.theme // empty' "$settings" 2>/dev/null)
    if [[ -z "$current" || "$current" == "omarchy-system" || "$current" == "orvix-system" ]]; then
        json_set "$settings" '.theme = "orvix-system"'
    fi
}

apply_t3code() {
    local dir="$HOME/.t3/userdata"
    [[ -d "$dir" && -f "$CACHE/t3code.json" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/t3code.json" "$dir/themes/orvix.json"
}

apply_hermes() {
    local home="${HERMES_HOME:-$HOME/.hermes}"
    [[ -d "$home" && -f "$CACHE/hermes.yaml" ]] || return 0
    mkdir -p "$home/skins"
    cp -f "$CACHE/hermes.yaml" "$home/skins/orvix.yaml"
    local profile
    for profile in "$home"/profiles/*/; do
        [[ -d "$profile" ]] || continue
        mkdir -p "${profile}skins"
        cp -f "$CACHE/hermes.yaml" "${profile}skins/orvix.yaml"
    done
}

apply_herdr() {
    local dir="${HERDR_APP_HOME:-$CONFIG/herdr-app}"
    [[ -d "$dir" && -f "$CACHE/herdr-app.json" ]] || return 0
    mkdir -p "$dir/themes"
    cp -f "$CACHE/herdr-app.json" "$dir/themes/orvix.json"
}

# VS Code, VSCodium, Cursor: a local extension, as Omarchy does it, because
# VS Code only discovers local colour themes through one.
_vscode_register() {
    local extbase="$1" extdir="$2" version="$3"
    local extfile="$extbase/extensions.json"
    [[ -f "$extfile" ]] || printf '[]\n' >"$extfile"
    local tmp
    tmp=$(mktemp) || return 1
    if jq --arg id "local.orvix-theme" --arg version "$version" \
        --arg fs_path "$extdir" --arg external "file://$extdir" \
        --arg relative "$(basename "$extdir")" '
        map(select(.identifier.id != $id)) + [{
          identifier: { id: $id },
          version: $version,
          location: {
            "$mid": 1,
            fsPath: $fs_path,
            external: $external,
            path: $fs_path,
            scheme: "file"
          },
          relativeLocation: $relative
        }]' "$extfile" >"$tmp" 2>/dev/null; then
        mv "$tmp" "$extfile"
    else
        rm -f "$tmp"
        return 1
    fi
}

apply_vscode() {
    local settings="$1" extbase="$2"
    local confdir
    confdir=$(dirname "$(dirname "$settings")")
    [[ -d "$confdir" || -d "$extbase" ]] || return 0
    [[ -f "$CACHE/vscode-theme.json" ]] || return 0

    local extdir="$extbase/orvix-theme"
    local version
    version="1.0.$(cksum "$CACHE/vscode-theme.json" | cut -d' ' -f1)"
    mkdir -p "$extdir/themes" || return 1
    cp -f "$CACHE/vscode-theme.json" "$extdir/themes/orvix-color-theme.json"

    local ui="vs-dark"
    [[ "$(jq -r '.type // "dark"' "$CACHE/vscode-theme.json" 2>/dev/null)" == "light" ]] && ui="vs"
    cat >"$extdir/package.json" <<EOF
{
  "name": "orvix-theme",
  "displayName": "Orvix",
  "description": "Orvix color theme",
  "publisher": "local",
  "version": "$version",
  "engines": { "vscode": "^1.70.0" },
  "categories": ["Themes"],
  "contributes": {
    "themes": [{
      "label": "Orvix",
      "uiTheme": "$ui",
      "path": "./themes/orvix-color-theme.json",
      "_watch": true
    }]
  }
}
EOF
    _vscode_register "$extbase" "$extdir" "$version"
    set_jsonc_string "$settings" "workbench.colorTheme" "Orvix"
    if [[ -n ${FONT:-} ]]; then
        set_jsonc_string "$settings" "editor.fontFamily" "$FONT"
        set_jsonc_string "$settings" "terminal.integrated.fontFamily" "$FONT"
    fi
}

apply_zed() {
    [[ -d "$CONFIG/zed" && -f "$CACHE/zed.json" ]] || return 0
    mkdir -p "$CONFIG/zed/themes"
    cp -f "$CACHE/zed.json" "$CONFIG/zed/themes/orvix.json"
    set_jsonc_string "$CONFIG/zed/settings.json" "theme" "Orvix"
    if [[ -n ${FONT:-} ]]; then
        set_jsonc_string "$CONFIG/zed/settings.json" "buffer_font_family" "$FONT"
        set_jsonc_string "$CONFIG/zed/settings.json" "ui_font_family" "$FONT"
    fi
}

apply_sublime() {
    [[ -f "$CACHE/orvix.sublime-color-scheme" ]] || return 0
    local dir="$CONFIG/sublime-text"
    # A first launch has no config yet. Create it when Sublime is installed.
    if [[ ! -d "$dir" ]]; then
        command -v subl >/dev/null 2>&1 || command -v sublime_text >/dev/null 2>&1 || return 0
    fi
    mkdir -p "$dir/Packages/User"
    cp -f "$CACHE/orvix.sublime-color-scheme" "$dir/Packages/User/orvix.sublime-color-scheme"
    set_jsonc_string "$dir/Packages/User/Preferences.sublime-settings" \
        "color_scheme" "Packages/User/orvix.sublime-color-scheme"
    if [[ -n ${FONT:-} ]]; then
        set_jsonc_string "$dir/Packages/User/Preferences.sublime-settings" "font_face" "$FONT"
    fi
}

# Chromium, Chrome, Edge and Brave take their toolbar colour from a managed
# policy. Omarchy owns the privileged writer, so Orvix only hands it the
# colour. ORVIX_BROWSER_POLICY_CMD replaces that writer (tests). A bats run
# with no replacement does not touch the real policy directories.
apply_chromium() {
    [[ -f "$CACHE/chromium.theme" ]] || return 0
    local policy=""
    if [[ -n ${ORVIX_BROWSER_POLICY_CMD+x} ]]; then
        policy=$ORVIX_BROWSER_POLICY_CMD
    elif [[ -n ${BATS_TEST_FILENAME:-} ]]; then
        return 0
    elif command -v omarchy-theme-set-browser-policy >/dev/null 2>&1; then
        policy=$(command -v omarchy-theme-set-browser-policy)
    elif [[ -x "$OMARCHY_BIN/omarchy-theme-set-browser-policy" ]]; then
        policy="$OMARCHY_BIN/omarchy-theme-set-browser-policy"
    fi
    [[ -n "$policy" && -x "$policy" ]] || return 0

    local rgb r g b hex
    rgb=$(cat "$CACHE/chromium.theme" 2>/dev/null) || return 0
    IFS=',' read -r r g b <<<"$rgb"
    r=${r//[[:space:]]/}
    g=${g//[[:space:]]/}
    b=${b//[[:space:]]/}
    [[ "$r$g$b" =~ ^[0-9]+$ ]] || return 0
    ((10#$r <= 255 && 10#$g <= 255 && 10#$b <= 255)) || return 0
    # The sudoers rule accepts six lowercase hex digits and nothing else.
    hex=$(printf '%02x%02x%02x' "$((10#$r))" "$((10#$g))" "$((10#$b))")
    "$policy" "$hex" >/dev/null 2>&1 || return 0
    refresh_chromium
}

# Ask a running Chromium-family browser to reread its policy. The process
# name is the short comm (chrome, chromium, msedge, brave), not the package.
refresh_chromium() {
    live_session || return 0
    local name pair cmd
    local -A running_names=()
    while read -r name _; do
        [[ -n "$name" ]] && running_names[$name]=1
    done < <(ps -eo comm=,args= 2>/dev/null)
    for pair in chromium:chromium chrome:google-chrome-stable chrome:google-chrome msedge:microsoft-edge-stable msedge:microsoft-edge brave:brave; do
        name=${pair%%:*}
        cmd=${pair#*:}
        [[ -n ${running_names[$name]:-} ]] || continue
        command -v "$cmd" >/dev/null 2>&1 || continue
        "$cmd" --refresh-platform-policy --no-startup-window >/dev/null 2>&1 &
    done
    wait || true
}

# Firefox keeps userChrome.css per profile, like Zen. It is read at startup.
_firefox_profiles() {
    local roots=() root
    # Firefox on this desktop keeps profiles under the XDG config dir.
    [[ -d "$CONFIG/mozilla/firefox" ]] && roots+=("$CONFIG/mozilla/firefox")
    [[ -d "$HOME/.mozilla/firefox" ]] && roots+=("$HOME/.mozilla/firefox")
    [[ -d "$HOME/snap/firefox/common/.mozilla/firefox" ]] && roots+=("$HOME/snap/firefox/common/.mozilla/firefox")
    [[ -d "$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox" ]] && roots+=("$HOME/.var/app/org.mozilla.firefox/.mozilla/firefox")
    for root in "${roots[@]}"; do
        [[ -f "$root/profiles.ini" ]] || continue
        awk -F= -v root="$root" '
            function flush() {
                if (path != "") {
                    dir = rel ? root "/" path : path
                    if (name != "") print name "\t" dir
                }
                name = ""; path = ""; rel = 1
            }
            /^\[/ { flush(); inprof = ($0 ~ /^\[Profile[0-9]+\]/); next }
            !inprof { next }
            $1 == "Name" { name = substr($0, 6) }
            $1 == "Path" { path = substr($0, 6) }
            $1 == "IsRelative" { rel = ($2 == "1") }
            END { flush() }
        ' "$root/profiles.ini"
    done
}

_firefox_import() {
    local file="$1" css="$2" tmp
    mkdir -p "$(dirname "$file")"
    [[ -f "$file" ]] || : >"$file"
    grep -qF '/* orvix */' "$file" && return 0
    backup_once "$file"
    tmp=$(mktemp "$file.XXXXXX") || return 1
    {
        printf '@import "%s"; /* orvix */\n' "$css"
        cat "$file"
    } >"$tmp" && mv "$tmp" "$file"
}

_firefox_userjs() {
    local file="$1" tmp
    local begin='// orvix: begin (managed by orvix app-themes.sh)'
    local end='// orvix: end'
    [[ -f "$file" ]] || : >"$file"
    grep -qF "$begin" "$file" && return 0
    backup_once "$file"
    tmp=$(mktemp "$file.XXXXXX") || return 1
    {
        printf '%s\n' "$begin"
        printf '%s\n' 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'
        printf '%s\n' "$end"
        cat "$file"
    } >"$tmp" && mv "$tmp" "$file"
}

apply_firefox() {
    [[ -f "$CACHE/firefox-userChrome.css" ]] || return 0
    local name dir
    while IFS=$'\t' read -r name dir; do
        [[ -d "$dir" ]] || continue
        mkdir -p "$dir/chrome"
        cp -f "$CACHE/firefox-userChrome.css" "$dir/chrome/orvix.css"
        cp -f "$CACHE/firefox-userContent.css" "$dir/chrome/orvix-content.css"
        _firefox_import "$dir/chrome/userChrome.css" "orvix.css"
        _firefox_import "$dir/chrome/userContent.css" "orvix-content.css"
        _firefox_userjs "$dir/user.js"
    done < <(_firefox_profiles)
}

# The built Omarchy apps (Folio, Omacut, Omaview, Omawrite, Omacalc,
# Omasnap, Hype, Monologue, Signed) read colors.toml from the live theme
# snapshot. qtengine reads qtengine.colors from the same directory. Both
# are generated files, replaced wholesale by `omarchy theme set`. A symlink
# is left alone so this cannot follow one into a packaged theme.
apply_omarchy_apps() {
    [[ "${SYNC_OMARCHY:-1}" == "1" ]] || return 0
    local state_root theme_dir real root src dest
    state_root="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy"
    theme_dir="$state_root/current/theme"
    [[ -d "$theme_dir" && ! -L "$theme_dir" ]] || return 0
    real=$(realpath "$theme_dir") || return 0
    root=$(realpath "$state_root") || return 0
    [[ "$real" == "$root/"* ]] || return 0
    for src in colors.toml qtengine.colors; do
        [[ -f "$CACHE/$src" ]] || continue
        dest="$theme_dir/$src"
        [[ -L "$dest" ]] && continue
        if [[ -f "$dest" ]] && cmp -s "$CACHE/$src" "$dest"; then
            continue
        fi
        backup_once "$dest"
        cp -f "$CACHE/$src" "$dest"
    done
}

# The family follows Settings › Typography. Sizes already chosen in each app
# stay as they are. Kitty and Ghostty take the family from the theme file
# ThemeService writes; a font_family left in kitty.conf would override it, so
# that line is updated too.
apply_font_alacritty() {
    [[ -n ${FONT:-} ]] || return 0
    local conf="$CONFIG/alacritty/alacritty.toml"
    [[ -f "$conf" ]] || return 0
    backup_once "$conf"
    local tmp
    tmp=$(mktemp) || return 1
    if ! awk -v font="$FONT" '
        function toml(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return s }
        BEGIN { escaped = toml(font); in_font = 0; found = 0 }
        /^\[/ { in_font = ($0 ~ /^\[font\][[:space:]]*$/) }
        {
            if (in_font && $0 ~ /family[[:space:]]*=[[:space:]]*"/) {
                gsub(/family[[:space:]]*=[[:space:]]*"[^"]*"/, "family = \"" escaped "\"")
                found = 1
            }
            print
        }
        END {
            if (!found) {
                print ""
                print "[font]"
                print "normal = { family = \"" escaped "\", style = \"Regular\" }"
                print "bold = { family = \"" escaped "\", style = \"Bold\" }"
                print "italic = { family = \"" escaped "\", style = \"Italic\" }"
            }
        }
    ' "$conf" >"$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv "$tmp" "$conf"
    live_session && pkill -USR1 -x alacritty 2>/dev/null || true
}

apply_font_kitty() {
    [[ -n ${FONT:-} ]] || return 0
    local theme="$CONFIG/kitty/current-theme.conf" conf="$CONFIG/kitty/kitty.conf" esc
    esc=${FONT//\\/\\\\}
    esc=${esc//&/\\&}
    if [[ -f "$theme" ]]; then
        if grep -qE '^[[:space:]]*font_family[[:space:]]+' "$theme"; then
            sed -i -E "s|^[[:space:]]*font_family[[:space:]]+.*|font_family ${esc}|" "$theme"
        else
            printf '\nfont_family %s\n' "$FONT" >>"$theme"
        fi
    fi
    if [[ -f "$conf" ]] && grep -qE '^[[:space:]]*font_family[[:space:]]+' "$conf"; then
        backup_once "$conf"
        sed -i --follow-symlinks -E "s|^[[:space:]]*font_family[[:space:]]+.*|font_family ${esc}|" "$conf"
    fi
    live_session || return 0
    local pid sock runtime="${XDG_RUNTIME_DIR:-/tmp}"
    for pid in $(pgrep -x kitty 2>/dev/null); do
        sock="$runtime/orvix-kitty-$pid"
        [[ -S "$sock" ]] && kitty @ --to "unix:$sock" load-config >/dev/null 2>&1 || true
    done
}

# GTK's font string is "Family 19". The size at the end is kept. gsettings is
# what running apps read; settings.ini is what the rest read. A bats run does
# not talk to the session bus, so it leaves the real desktop font alone.
apply_font_gtk() {
    [[ -n ${FONT:-} ]] || return 0
    local ini current size name key
    if live_session && command -v gsettings >/dev/null 2>&1; then
        for key in font-name monospace-font-name; do
            current=$(gsettings get org.gnome.desktop.interface "$key" 2>/dev/null) || continue
            current=${current#\'}
            current=${current%\'}
            size=""
            if [[ "$current" =~ [[:space:]]([0-9]+([.][0-9]+)?)$ ]]; then
                size=${BASH_REMATCH[1]}
            fi
            if [[ -n "$size" ]]; then
                name="$FONT $size"
            else
                name="$FONT"
            fi
            [[ "$current" == "$name" ]] && continue
            gsettings set org.gnome.desktop.interface "$key" "$name" || true
        done
    fi
    for ini in "$CONFIG/gtk-3.0/settings.ini" "$CONFIG/gtk-4.0/settings.ini"; do
        [[ -f "$ini" ]] || continue
        current=$(sed -n 's/^gtk-font-name=//p' "$ini" | head -1)
        [[ -n "$current" ]] || continue
        size=""
        if [[ "$current" =~ [[:space:]]([0-9]+([.][0-9]+)?)$ ]]; then
            size=${BASH_REMATCH[1]}
        fi
        if [[ -n "$size" ]]; then
            name="$FONT $size"
        else
            name="$FONT"
        fi
        [[ "$current" == "$name" ]] && continue
        backup_once "$ini"
        local written=${name//&/\\&}
        sed -i --follow-symlinks -E "s|^gtk-font-name=.*|gtk-font-name=${written}|" "$ini"
    done
}

# qt6ct stores a QFont as "Family,size,<flags>". Only the family changes.
apply_font_qt() {
    [[ -n ${FONT:-} ]] || return 0
    local conf line
    for conf in "$CONFIG/qt6ct/qt6ct.conf" "$CONFIG/qt5ct/qt5ct.conf"; do
        [[ -f "$conf" ]] || continue
        grep -qE '^(fixed|general)="' "$conf" || continue
        backup_once "$conf"
        local tmp
        tmp=$(mktemp) || return 1
        if ! awk -v font="$FONT" '
            /^(fixed|general)="/ {
                split($0, parts, "\"")
                body = parts[2]
                comma = index(body, ",")
                if (comma > 0) {
                    print parts[1] "\"" font substr(body, comma) "\""
                    next
                }
            }
            { print }
        ' "$conf" >"$tmp"; then
            rm -f "$tmp"
            return 1
        fi
        mv "$tmp" "$conf"
    done
}

# Omarchy's apps and anything that asks fontconfig for "monospace" read this.
# An existing fonts.conf (hinting, rgba) is kept; only the Orvix match is
# replaced.
apply_font_fontconfig() {
    [[ -n ${FONT:-} ]] || return 0
    command -v python3 >/dev/null 2>&1 || return 0
    local file="$CONFIG/fontconfig/fonts.conf"
    [[ -f "$file" ]] && backup_once "$file"
    FONT="$FONT" CONFIG="$CONFIG" python3 - <<'PY'
import html
import os
from pathlib import Path

font = os.environ["FONT"]
path = Path(os.environ["CONFIG"]) / "fontconfig" / "fonts.conf"
escaped = html.escape(font, quote=True)
block = f"""  <!-- orvix monospace -->
  <match target="pattern">
    <test name="family" qual="any">
      <string>monospace</string>
    </test>
    <edit name="family" mode="prepend_first" binding="strong">
      <string>{escaped}</string>
    </edit>
  </match>
"""
path.parent.mkdir(parents=True, exist_ok=True)
if path.exists():
    text = path.read_text()
    start = text.find("<!-- orvix monospace -->")
    if start != -1:
        end = text.find("</match>", start)
        text = text[:start] + block + (text[end + len("</match>"):] if end != -1 else "")
    elif "</fontconfig>" in text:
        text = text.replace("</fontconfig>", block + "</fontconfig>", 1)
    else:
        text += "\n" + block
    path.write_text(text)
else:
    path.write_text(
        '<?xml version="1.0"?>\n'
        '<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">\n'
        "<fontconfig>\n" + block + "</fontconfig>\n"
    )
PY
}

apply_fonts() {
    apply_font_alacritty || true
    apply_font_kitty || true
    apply_font_gtk || true
    apply_font_qt || true
    apply_font_fontconfig || true
}

apply_all() {
    apply_alacritty || true
    apply_btop || true
    apply_foot || true
    apply_helix || true
    apply_obsidian || true
    apply_fcitx5 || true
    apply_claude || true
    apply_pi || true
    apply_t3code || true
    apply_hermes || true
    apply_herdr || true
    apply_vscode "$CONFIG/Code/User/settings.json" "$HOME/.vscode/extensions" || true
    apply_vscode "$CONFIG/Code - Insiders/User/settings.json" "$HOME/.vscode-insiders/extensions" || true
    apply_vscode "$CONFIG/VSCodium/User/settings.json" "$HOME/.vscode-oss/extensions" || true
    apply_vscode "$CONFIG/Cursor/User/settings.json" "$HOME/.cursor/extensions" || true
    apply_zed || true
    apply_sublime || true
    apply_chromium || true
    apply_firefox || true
    apply_omarchy_apps || true
    apply_fonts || true
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
    local input palette terminal scheme render_only=false
    [[ "${1:-}" == "--render" ]] && render_only=true
    input=$(cat)
    [[ -n "$input" ]] || die "no palette on stdin"
    palette=$(jq -c '.palette // empty' <<<"$input" 2>/dev/null) || die "invalid JSON"
    [[ -n "$palette" && "$palette" != "null" ]] || die "no palette"
    terminal=$(jq -c '.terminal // {}' <<<"$input" 2>/dev/null)
    scheme=$(jq -r '.scheme // "dark"' <<<"$input" 2>/dev/null)
    [[ "$scheme" == "light" ]] || scheme="dark"
    # Not local: the apply functions cannot see main's locals. False only
    # while Orvix is following Omarchy's theme.
    SYNC_OMARCHY=$(jq -r 'if .syncOmarchy == false then "0" else "1" end' <<<"$input" 2>/dev/null || printf '1')
    [[ "$SYNC_OMARCHY" == "0" ]] || SYNC_OMARCHY=1
    # One line, no CSS delimiters. Empty means the apps keep their own family.
    FONT=$(jq -r '.font // empty' <<<"$input" 2>/dev/null || true)
    FONT=${FONT//$'\n'/ }
    FONT=${FONT//$'\r'/}
    FONT=${FONT//\{/}
    FONT=${FONT//\}/}

    mkdir -p "$CACHE" || die "cannot create $CACHE"

    build_colors "$palette" "$terminal" "$scheme"
    if [[ -n $FONT ]]; then
        local css=${FONT//\\/\\\\}
        css=${css//\"/\\\"}
        COLORS[font_css]="\"${css}\", sans-serif"
    else
        COLORS[font_css]="sans-serif"
    fi
    write_colors_toml
    render_omarchy
    render_simple "$DOTS_DIR/.data/apps/sublime-color-scheme.json" "$CACHE/orvix.sublime-color-scheme"
    render_simple "$DOTS_DIR/.data/apps/firefox-userChrome.css" "$CACHE/firefox-userChrome.css"
    render_simple "$DOTS_DIR/.data/apps/firefox-userContent.css" "$CACHE/firefox-userContent.css"
    render_zed "$scheme"
    write_fallbacks
    rename_generated

    $render_only || apply_all
}

main "$@"
