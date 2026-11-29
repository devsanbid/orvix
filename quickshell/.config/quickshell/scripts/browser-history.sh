#!/usr/bin/env bash
# browser-history.sh - Count and clear browsing history, per browser and by age
#
#   browser-history.sh list                       what exists, with counts
#   browser-history.sh count <engine> [days]      entries newer than N days
#   browser-history.sh clear <engine> [days]      delete them
#
# Both engines keep history in SQLite: Chromium in <profile>/History (`urls`
# and `visits`), Firefox/Zen in <profile>/places.sqlite (`moz_places` and
# `moz_historyvisits`). Both lock those files while the browser runs, so this
# refuses rather than guessing: a browser that is open keeps you from clearing
# what is still in its memory, and writing underneath it can corrupt the
# database.
#
# `days` is an age: 1 = today and yesterday's entries (the last 24 hours), 7 =
# this week, 30 = this month. No argument means everything.
#
# Nothing is deleted that the browser cannot lose: the counts come from the
# same rows that would go, so "0 to remove" is an answer rather than a message.

set -u

CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"

have() { command -v "$1" >/dev/null 2>&1; }

need_sqlite() {
    have sqlite3 && return 0
    echo "browser-history: sqlite3 is required" >&2
    return 1
}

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

chromium_history() { [[ -f "$1/History" ]] && printf '%s\n' "$1/History"; }
firefox_history() { [[ -f "$1/places.sqlite" ]] && printf '%s\n' "$1/places.sqlite"; }

# Is that engine running right now?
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

# The SQL that counts, and the SQL that deletes, for each engine.
# Chromium stores microsecond timestamps since 1601 ("Windows ticks").
chromium_since() {
    local days=$1
    [[ -z "$days" ]] && {
        echo "0"
        return
    }
    # now - days, in the same unit
    echo "$(( ( ( $(date +%s) + 11644473600 ) - days * 86400 ) * 1000000 ))"
}

chromium_count() {
    local db=$1 days=$2 since
    since=$(chromium_since "$days")
    sqlite3 "file:$db?mode=ro&immutable=1" \
        "select count(*) from urls where last_visit_time >= $since;" 2>/dev/null
}

chromium_clear() {
    local db=$1 days=$2 since
    since=$(chromium_since "$days")
    # A copy first: the browser may start between the check and the write, and
    # a half-written History is worse than an uncleared one
    local tmp
    tmp=$(mktemp) || return 1
    cp "$db" "$tmp" || {
        rm -f "$tmp"
        return 1
    }
    sqlite3 "$tmp" <<SQL
delete from visits where url in (select id from urls where last_visit_time >= $since);
delete from urls where last_visit_time >= $since;
SQL
    mv "$tmp" "$db"
}

firefox_count() {
    local db=$1 days=$2 since
    since=$(firefox_since "$days")
    sqlite3 "file:$db?mode=ro&immutable=1" \
        "select count(*) from moz_places where last_visit_date >= $since;" 2>/dev/null
}

# Firefox stores microseconds since the Unix epoch
firefox_since() {
    local days=$1
    [[ -z "$days" ]] && {
        echo "0"
        return
    }
    echo "$(( ( $(date +%s) - days * 86400 ) * 1000000 ))"
}

firefox_clear() {
    local db=$1 days=$2 since
    since=$(firefox_since "$days")
    local tmp
    tmp=$(mktemp) || return 1
    cp "$db" "$tmp" || {
        rm -f "$tmp"
        return 1
    }
    sqlite3 "$tmp" <<SQL
delete from moz_historyvisits where place_id in (select id from moz_places where last_visit_date >= $since);
delete from moz_places where last_visit_date >= $since;
SQL
    mv "$tmp" "$db"
}

cmd_list() {
    local name dir profile db count days
    printf '['
    local first=1
    while IFS=$'\t' read -r name dir; do
        for profile in "$dir"/Default "$dir"/Profile*; do
            db=$(chromium_history "$profile") || continue
            count=$(chromium_count "$db" "" 2>/dev/null)
            ((first)) || printf ','
            first=0
            printf '{"engine":"chromium","browser":"%s","path":"%s","entries":%s}' \
                "$name" "$profile" "${count:-0}"
        done
    done < <(chromium_roots)

    while IFS=$'\t' read -r name dir; do
        for profile in "$dir"/*/; do
            db=$(firefox_history "${profile%/}") || continue
            count=$(firefox_count "$db" "" 2>/dev/null)
            ((first)) || printf ','
            first=0
            printf '{"engine":"firefox","browser":"%s","path":"%s","entries":%s}' \
                "$name" "${profile%/}" "${count:-0}"
        done
    done < <(firefox_roots)
    printf ']\n'
}

cmd_count() {
    local engine=$1 days=${2:-} name dir profile db total=0 n
    need_sqlite || return 1
    case "$engine" in
    chromium)
        while IFS=$'\t' read -r name dir; do
            for profile in "$dir"/Default "$dir"/Profile*; do
                db=$(chromium_history "$profile") || continue
                n=$(chromium_count "$db" "$days")
                total=$((total + ${n:-0}))
            done
        done < <(chromium_roots)
        ;;
    firefox)
        while IFS=$'\t' read -r name dir; do
            for profile in "$dir"/*/; do
                db=$(firefox_history "${profile%/}") || continue
                n=$(firefox_count "$db" "$days")
                total=$((total + ${n:-0}))
            done
        done < <(firefox_roots)
        ;;
    *)
        echo "browser-history: '$engine' is not chromium or firefox" >&2
        return 2
        ;;
    esac
    echo "$total"
}

cmd_clear() {
    local engine=$1 days=${2:-} name dir profile db removed=0 before after n
    need_sqlite || return 1
    [[ -n "$days" ]] && ! [[ "$days" =~ ^[0-9]+$ ]] && {
        echo "browser-history: days must be a number, not '$days'" >&2
        return 2
    }

    if running_engine "$engine"; then
        echo "browser-history: $engine is running — close it first, or the history it still holds would be written back over the cleared file" >&2
        return 1
    fi

    case "$engine" in
    chromium)
        while IFS=$'\t' read -r name dir; do
            for profile in "$dir"/Default "$dir"/Profile*; do
                db=$(chromium_history "$profile") || continue
                before=$(chromium_count "$db" "$days")
                chromium_clear "$db" "$days" || continue
                after=$(chromium_count "$db" "$days")
                n=$(( ${before:-0} - ${after:-0} ))
                removed=$((removed + n))
            done
        done < <(chromium_roots)
        ;;
    firefox)
        while IFS=$'\t' read -r name dir; do
            for profile in "$dir"/*/; do
                db=$(firefox_history "${profile%/}") || continue
                before=$(firefox_count "$db" "$days")
                firefox_clear "$db" "$days" || continue
                after=$(firefox_count "$db" "$days")
                n=$(( ${before:-0} - ${after:-0} ))
                removed=$((removed + n))
            done
        done < <(firefox_roots)
        ;;
    *)
        echo "browser-history: '$engine' is not chromium or firefox" >&2
        return 2
        ;;
    esac

    if [[ -z "$days" ]]; then
        echo "$engine: cleared all history ($removed entries)"
    else
        echo "$engine: cleared $removed entries from the last $days day(s)"
    fi
}

case "${1:-list}" in
list) cmd_list ;;
count) cmd_count "${2:-}" "${3:-}" ;;
clear) cmd_clear "${2:-}" "${3:-}" ;;
*)
    echo "usage: $(basename "$0") list|count <engine> [days]|clear <engine> [days]" >&2
    exit 2
    ;;
esac
