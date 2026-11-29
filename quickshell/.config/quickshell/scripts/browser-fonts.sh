#!/usr/bin/env bash
# browser-fonts.sh - The page font of every Chromium and Firefox-based browser
#
#   browser-fonts.sh list                 the browsers and profiles found, as JSON
#   browser-fonts.sh get <family>         one engine's current settings
#   browser-fonts.sh set <family> <json>  apply {"size": N, "family": "..."}
#
# Two engines, two different places, and neither has a CLI for this:
#
#   Chromium (Chromium, Chrome, Brave, Edge, Vivaldi)
#     <profile>/Preferences, key webkit.webprefs.*:
#       default_font_size       the standard font's size in px
#       default_font_family     the "Times"-slot family name
#       fixed_font_family       the monospace slot
#     Chromium rewrites this file on exit, so a change lands when the browser
#     next starts; it is written atomically and the browser's own keys are
#     left alone.
#
#   Firefox (Firefox, Zen, Librewolf)
#     <profile>/user.js: it overrides prefs.js on every start, so a value set
#     here survives Firefox writing its own prefs.js back. The keys:
#       font.size.variable.x-western   the standard font's size
#       font.name.sans-serif.x-western the family
#     Firefox must be closed or it overwrites prefs.js from memory; user.js
#     wins at the next start either way.
#
# A browser that is running keeps its old size until it restarts; the script
# says so rather than pretending.

set -u

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"

have() { command -v "$1" >/dev/null 2>&1; }

json_escape() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    printf '%s' "$s"
}

# The Chromium-family browsers and the folder each keeps its profiles in.
# A browser only counts when that folder exists.
chromium_roots() {
    local name dir
    for name in chromium chrome brave brave-origin edge vivaldi; do
        case "$name" in
        chromium) dir="$CONFIG/chromium" ;;
        chrome) dir="$CONFIG/google-chrome" ;;
        brave) dir="$CONFIG/BraveSoftware/Brave-Browser" ;;
        brave-origin) dir="$CONFIG/BraveSoftware/Brave-Origin" ;;
        edge) dir="$CONFIG/microsoft-edge" ;;
        vivaldi) dir="$CONFIG/vivaldi" ;;
        esac
        [[ -d "$dir" ]] && printf '%s\t%s\n' "$name" "$dir"
    done
}

# The Firefox-family browsers. Zen keeps its profiles under ~/.config/zen,
# Firefox under ~/.config/mozilla/firefox, Librewolf under ~/.librewolf.
firefox_roots() {
    local name dir
    for name in firefox zen librewolf; do
        case "$name" in
        firefox) dir="$CONFIG/mozilla/firefox" ;;
        zen) dir="$CONFIG/zen" ;;
        librewolf) dir="${LIBREWOLF_DIR:-$HOME/.librewolf}" ;;
        esac
        [[ -d "$dir" ]] && printf '%s\t%s\n' "$name" "$dir"
    done
}

# The profile folders inside a root: those with a Preferences (Chromium) or a
# prefs.js (Firefox), the Default one first.
chromium_profiles() {
    local root=$1 p
    for p in "$root"/Default "$root"/Profile*; do
        [[ -f "$p/Preferences" ]] && printf '%s\n' "$p"
    done
}

firefox_profiles() {
    local root=$1 p
    for p in "$root"/*/; do
        [[ -f "${p}prefs.js" ]] && printf '%s\n' "${p%/}"
    done
}

# The family a profile currently uses, and its size, as "size<TAB>family".
#
# Chromium's `default_font_family` in webkit.webprefs is an enum (0 standard,
# 1 serif, 2 sans-serif, 3 monospace), not a family name — reading it as a
# name is what made the page show "2". The name Chromium actually uses for the
# standard slot is in `webkit.webprefs.fonts.standard.Zyyy` (its own script
# key), so that is what is read and written.
chromium_get() {
    local profile=$1 prefs="$1/Preferences"
    [[ -f "$prefs" ]] || return 0
    have jq || return 0
    jq -r '[
        (.webkit.webprefs.default_font_size // empty),
        (.webkit.webprefs.fonts.standard.Zyyy // .webkit.webprefs.fonts.sansserif.Zyyy // empty)
    ] | @tsv' "$prefs" 2>/dev/null
}

firefox_get() {
    local profile=$1 prefs="$1/prefs.js" userjs="$1/user.js" size="" family=""
    # user.js wins when it has the key, then prefs.js
    local f
    for f in "$userjs" "$prefs"; do
        [[ -f "$f" ]] || continue
        [[ -z "$size" ]] && size=$(sed -nE 's/^user_pref\("font\.size\.variable\.x-western", *([0-9]+)\);.*/\1/p' "$f" | tail -1)
        [[ -z "$family" ]] && family=$(sed -nE 's/^user_pref\("font\.name\.sans-serif\.x-western", *"([^"]*)"\);.*/\1/p' "$f" | tail -1)
    done
    printf '%s\t%s\n' "$size" "$family"
}

# One JSON array of everything found, for the Settings page
cmd_list() {
    local name dir profile size family
    printf '['
    local first=1
    while IFS=$'\t' read -r name dir; do
        while IFS= read -r profile; do
            [[ -n "$profile" ]] || continue
            IFS=$'\t' read -r size family < <(chromium_get "$profile")
            ((first)) || printf ','
            first=0
            printf '{"engine":"chromium","browser":"%s","path":"%s","size":%s,"family":"%s"}' \
                "$(json_escape "$name")" "$(json_escape "$profile")" "${size:-null}" "$(json_escape "$family")"
        done < <(chromium_profiles "$dir")
    done < <(chromium_roots)

    while IFS=$'\t' read -r name dir; do
        while IFS= read -r profile; do
            [[ -n "$profile" ]] || continue
            IFS=$'\t' read -r size family < <(firefox_get "$profile")
            ((first)) || printf ','
            first=0
            printf '{"engine":"firefox","browser":"%s","path":"%s","size":%s,"family":"%s"}' \
                "$(json_escape "$name")" "$(json_escape "$profile")" "${size:-null}" "$(json_escape "$family")"
        done < <(firefox_profiles "$dir")
    done < <(firefox_roots)
    printf ']\n'
}

# set a Chromium profile: size and family into webkit.webprefs
chromium_set() {
    local profile=$1 size=$2 family=$3 prefs="$1/Preferences" tmp
    [[ -f "$prefs" ]] || return 1
    have jq || return 1
    tmp=$(mktemp) || return 1
    jq --argjson size "$size" --arg family "$family" '
        .webkit = (.webkit // {})
        | .webkit.webprefs = (.webkit.webprefs // {})
        | .webkit.webprefs.default_font_size = $size
        | .webkit.webprefs.minimum_font_size = ([$size - 8, 6] | max)
        | if $family != "" then
            # fonts.standard/sansserif.[script] hold the family name; the
            # *_font_family keys are enums and must not be given a string
            .webkit.webprefs.fonts = (.webkit.webprefs.fonts // {})
            | .webkit.webprefs.fonts.standard = (.webkit.webprefs.fonts.standard // {})
            | .webkit.webprefs.fonts.sansserif = (.webkit.webprefs.fonts.sansserif // {})
            | .webkit.webprefs.fonts.standard.Zyyy = $family
            | .webkit.webprefs.fonts.sansserif.Zyyy = $family
          else . end
    ' "$prefs" >"$tmp" || {
        rm -f "$tmp"
        return 1
    }
    mv "$tmp" "$prefs"
}

# set a Firefox profile: user.js, which wins over prefs.js on every start
firefox_set() {
    local profile=$1 size=$2 family=$3 userjs="$1/user.js"
    local body=""
    [[ -n "$size" ]] && body+="user_pref(\"font.size.variable.x-western\", $size);"$'\n'
    [[ -n "$size" ]] && body+="user_pref(\"font.size.monospace.x-western\", $((size - 5)));"$'\n'
    [[ -n "$family" ]] && body+="user_pref(\"font.name.sans-serif.x-western\", \"$family\");"$'\n'
    [[ -n "$family" ]] && body+="user_pref(\"font.name.serif.x-western\", \"$family\");"$'\n'
    [[ -n "$body" ]] || return 0

    # Ours goes in one marked block, so the user's own lines are untouched and
    # a second run replaces only what this script wrote
    local begin="# >>> orvix browser font"
    local end="# <<< orvix browser font"
    local tmp
    tmp=$(mktemp) || return 1
    if [[ -f "$userjs" ]]; then
        sed "/^$begin\$/,/^$end\$/d" "$userjs" >"$tmp"
    else
        : >"$tmp"
    fi
    {
        printf '%s\n' "$begin"
        printf '%s' "$body"
        printf '%s\n' "$end"
    } >>"$tmp"
    mv "$tmp" "$userjs"
}

# The browsers whose process name matches, so a change can say "restart it"
running_engine() {
    case "$1" in
    chromium)
        pgrep -x chromium >/dev/null || pgrep -x google-chrome-stable >/dev/null ||
            pgrep -x brave >/dev/null || pgrep -x microsoft-edge-stable >/dev/null ||
            pgrep -x vivaldi-stable >/dev/null
        ;;
    firefox)
        pgrep -x firefox >/dev/null || pgrep -x zen-bin >/dev/null || pgrep -x zen >/dev/null || pgrep -x librewolf >/dev/null
        ;;
    esac
}

cmd_set() {
    local engine=$1 payload=$2 size family profile
    have jq || {
        echo "browser-fonts: jq is required" >&2
        return 1
    }
    size=$(printf '%s' "$payload" | jq -r '.size // empty' 2>/dev/null)
    family=$(printf '%s' "$payload" | jq -r '.family // empty' 2>/dev/null)
    if [[ -n "$size" ]] && ! [[ "$size" =~ ^[0-9]+$ ]] || [[ -n "$size" ]] && ((size < 6 || size > 48)); then
        echo "browser-fonts: size must be 6..48, not '$size'" >&2
        return 2
    fi

    local changed=0 name dir
    case "$engine" in
    chromium)
        while IFS=$'\t' read -r name dir; do
            while IFS= read -r profile; do
                [[ -n "$profile" ]] || continue
                chromium_set "$profile" "${size:-16}" "$family" && changed=$((changed + 1))
            done < <(chromium_profiles "$dir")
        done < <(chromium_roots)
        ;;
    firefox)
        while IFS=$'\t' read -r name dir; do
            while IFS= read -r profile; do
                [[ -n "$profile" ]] || continue
                firefox_set "$profile" "$size" "$family" && changed=$((changed + 1))
            done < <(firefox_profiles "$dir")
        done < <(firefox_roots)
        ;;
    *)
        echo "browser-fonts: '$engine' is not chromium or firefox" >&2
        return 2
        ;;
    esac

    if ((changed == 0)); then
        echo "browser-fonts: no $engine browser found" >&2
        return 1
    fi
    if running_engine "$engine"; then
        echo "$engine: $changed profile(s) updated; the browser is running, so it takes effect when it restarts"
    else
        echo "$engine: $changed profile(s) updated"
    fi
}

case "${1:-list}" in
list) cmd_list ;;
get)
    case "${2:-}" in
    chromium) chromium_get "${3:-$CONFIG/chromium/Default}" ;;
    firefox) firefox_get "${3:-}" ;;
    *) echo "usage: $(basename "$0") get chromium|firefox [profile]" >&2 ; exit 2 ;;
    esac
    ;;
set) cmd_set "${2:-}" "${3:-{\}}" ;;
*)
    echo "usage: $(basename "$0") list|get <engine> [profile]|set <engine> <json>" >&2
    exit 2
    ;;
esac
