# orvix reload - Restart QuickShell detached from the terminal

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    echo "Usage: orvix reload"
    echo ""
    echo "Kill and restart QuickShell detached from the terminal."
    return 0
fi

quickshell kill
# Wait for it to exit. A shell that Quickshell's crash handler relaunched in
# place doesn't: on kill it aborts and relaunches itself again (Quickshell
# 0.3.2), which left two shells running. SIGKILL skips the crash handler
for _ in {1..10}; do
    pgrep -x quickshell >/dev/null || break
    sleep 0.1
done
pkill -KILL -x quickshell 2>/dev/null
# The config this quickshell will load. A test home has none: skip, so a
# bats run neither writes symlinks nor prints. ORVIX_DIR is the repo, which
# is where the script lives when ~/.config/quickshell is not this tree.
_cfg="${XDG_CONFIG_HOME:-$HOME/.config}/quickshell"
_prep="${ORVIX_DIR:-$HOME/.orvix}/quickshell/.config/quickshell/scripts/omarchy-qml-path.sh"
if [[ -d "$_cfg" && -f "$_prep" ]]; then
    eval "$(ORVIX_SHELL_CONFIG="$_cfg" "$_prep" --exports)"
fi
# Same 2 jemalloc arenas as the autostart in conf/autostart.lua (less RSS)
MALLOC_CONF=narenas:2 setsid quickshell >/dev/null 2>&1 &
disown
