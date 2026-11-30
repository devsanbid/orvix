# orvix sandbox - A disposable Linux desktop, fresh every time
#
#   orvix sandbox              what is running, and whether the base is ready
#   orvix sandbox start        start a new session (fresh overlay, then a VM)
#   orvix sandbox stop         end it: shut down, then destroy the overlay
#   orvix sandbox clean        remove overlays left by a crash
#   orvix sandbox base         where the base image is, and whether it is sound
#   orvix sandbox install-base <url>
#
# Every session boots a read-only base image through a brand-new qcow2
# overlay. Ending the session deletes the overlay, so nothing the guest did
# survives — not files, not installed packages, not settings. There is no
# persistent mode.
#
# The script does the work (scripts/sandbox.sh); this only reports its JSON
# the way a terminal wants it.

local subcmd="${1:-status}"
local script="${ORVIX_DIR:-$HOME/.orvix}/quickshell/.config/quickshell/scripts/sandbox.sh"

[[ -f "$script" ]] || {
    echo "orvix sandbox: $script is missing" >&2
    return 1
}

# The script's own JSON, indented for reading
_show_status() {
    local json
    json=$(bash "$script" status 2>/dev/null) || {
        echo "orvix sandbox: cannot read the sandbox state" >&2
        return 1
    }
    bash "$script" base >/dev/null 2>&1 || {
        echo "No base image yet:"
        echo "  $json" | jq -r '"  base: \(.base)"' 2>/dev/null
        echo "  orvix sandbox install-base <url>   (needs a qcow2, not an .iso)"
        return 0
    }
    if [[ "$(echo "$json" | jq -r '.running')" == "true" ]]; then
        echo "Sandbox running:"
        echo "$json" | jq -r '"  session:  \(.session | split("/") | last)", "  pid:      \(.pid)", "  overlay:  \(.overlay_bytes / 1048576 | floor) MB used"'
        echo
        echo "Everything in it is destroyed by: orvix sandbox stop"
    else
        echo "No sandbox running."
        echo "$json" | jq -r '"  base: \(.base)"'
    fi
}

case "$subcmd" in
status | "") _show_status ;;
start)
    shift
    bash "$script" start "$@"
    ;;
stop | end)
    shift
    # The confirmation is the UI's job; from a terminal the command is
    # explicit enough, and a script has no one to ask.
    bash "$script" stop "$@"
    ;;
clean) bash "$script" clean ;;
base) bash "$script" base ;;
install-base) shift && bash "$script" install-base "$@" ;;
-h | --help | help)
    echo "usage: orvix sandbox [start|stop|clean|base|install-base <url>]"
    echo
    echo "A disposable desktop: a fresh overlay on a read-only base image every"
    echo "time, destroyed when the session ends. Nothing persists."
    ;;
*)
    echo "orvix sandbox: unknown subcommand '$subcmd'" >&2
    echo "usage: orvix sandbox [start|stop|clean|base|install-base <url>]" >&2
    return 2
    ;;
esac
