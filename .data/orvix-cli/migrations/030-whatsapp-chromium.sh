# 030-whatsapp-chromium.sh - WhatsApp special workspace opens WhatsApp Web in Chromium
#
# The WhatsApp special workspace (SUPER+W) now opens WhatsApp Web as a
# Chromium app with its own profile (~/.local/share/orvix/whatsapp), lighter
# than ZapZap. A special still opening ZapZap moves to it; ZapZap stays
# installed and can be picked again in Settings › Hyprland › Specials.

if command -v pacman &>/dev/null; then
    if pacman -Q chromium &>/dev/null; then
        echo "   chromium already installed, skipping"
    else
        echo "   Installing chromium..."
        sudo pacman -S --needed --noconfirm chromium
    fi
elif ! command -v chromium &>/dev/null; then
    echo "   chromium not found. Please install it manually."
fi

local state="$HOME/.config/quickshell/state.json"
# The command and class of the WhatsApp special as this migration wrote it.
# Not read from defaults.json: the shipped defaults no longer have that
# special, and a later release must not change what this migration converts.
local command="orvix whatsapp"
local class='^(chrome-web\.whatsapp\.com__-Default)$'

if [[ -f "$state" ]] && command -v jq &>/dev/null \
    && jq -e '(.specials.list | type) == "array" and any(.specials.list[]; .command == "zapzap")' "$state" &>/dev/null; then
    local tmp
    tmp="$(mktemp)"
    if jq --arg command "$command" --arg class "$class" '
        .specials.list |= map(
            if .command == "zapzap" then .command = $command | .class = $class else . end)' "$state" >"$tmp"; then
        orvix_state_replace <"$tmp"
        echo "   WhatsApp special workspace now opens WhatsApp Web (scan the QR code once)"
        if pgrep -x zapzap &>/dev/null || pgrep -f '^/usr/bin/python /usr/bin/zapzap' &>/dev/null; then
            echo "   ZapZap is still running: close it, then press SUPER+W"
        fi
    fi
    rm -f "$tmp"
fi
