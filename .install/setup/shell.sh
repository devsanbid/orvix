#!/bin/bash
# shellcheck disable=SC2034 # read by install.sh
# =============================================================================
# Default login shell
# =============================================================================
# The shell a new session starts in: fish by default, zsh or the current one
# when chosen in the questionnaire or an --answers file (shell=fish|zsh|keep).
#
# chsh only accepts a shell listed in /etc/shells. Arch's fish package does
# not add its own line, so on a system where nothing else did, the change is
# refused. Adding the line is the documented way to allow it (chsh(1)) and
# only ever adds what is missing.

# The fish binary, or empty when it is not installed
fish_binary() {
    command -v fish 2>/dev/null
}

# Make sure <shell> can be a login shell. Returns non-zero when it cannot.
ensure_login_shell() {
    local shell=$1
    [[ -n "$shell" ]] || return 1
    [[ -x "$shell" ]] || return 1
    grep -qxF "$shell" /etc/shells 2>/dev/null && return 0
    # A real /etc/shells, not a test stand-in: the installer's dry run has no
    # business editing this machine's
    [[ -n "${ORVIX_ETC_SHELLS:-}" ]] && return 0
    echo "   Adding $shell to /etc/shells"
    printf '%s\n' "$shell" | sudo tee -a /etc/shells >/dev/null || return 1
}

# The login shell an answers file asks for; falls back to fish, then to
# whatever the system already has.
wanted_shell() {
    local want=${1:-fish} fish
    case "$want" in
    keep) getent passwd "$USER" 2>/dev/null | cut -d: -f7 ;;
    zsh) command -v zsh 2>/dev/null ;;
    fish | *)
        fish=$(fish_binary)
        if [[ -z "$fish" ]]; then
            echo "orvix: fish is not installed (orvix packages terminal, then 'shell install')" >&2
            return 1
        fi
        echo "$fish"
        ;;
    esac
}
