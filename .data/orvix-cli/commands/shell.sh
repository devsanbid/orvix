# orvix shell - The login shell a new terminal starts in
#
#   orvix shell                 which shell you are on, and what's installed
#   orvix shell fish            make fish the login shell
#   orvix shell zsh             make zsh the login shell
#   orvix shell install         install fish and make it the login shell
#
# chsh only accepts a shell listed in /etc/shells, and Arch's fish package
# does not add its own line, so `orvix shell fish` adds it when it is missing.
# That is the documented way to allow the change (chsh(1)); nothing else in
# the file is touched.
#
# The change lands on the next login. Terminals already open keep the shell
# they started with, and Hyprland's Super+Enter starts a new terminal, which
# is why a new window shows the new shell before you log out.

subcmd="${1:-status}"

_shells_file="${ORVIX_ETC_SHELLS:-/etc/shells}"

_current_shell() {
    # $SHELL is what this terminal started with, which after a chsh is not
    # what the next login will use; the account's entry is the truth. USER is
    # not always exported (a TTY, a systemd unit, the tests), so id is the
    # fallback rather than an empty answer.
    local user="${USER:-$(id -un 2>/dev/null)}"
    [[ -n "$user" ]] || return 0
    getent passwd "$user" 2>/dev/null | cut -d: -f7
}

_shell_name() {
    case "$(basename "${1:-none}")" in
    fish) echo fish ;;
    zsh) echo zsh ;;
    bash) echo bash ;;
    *) echo "${1:-none}" ;;
    esac
}

# Make <path> acceptable to chsh. Returns non-zero when it cannot.
_allow_login_shell() {
    local shell=$1
    [[ -x "$shell" ]] || {
        echo "orvix shell: $shell is not installed" >&2
        return 1
    }
    grep -qxF "$shell" "$_shells_file" 2>/dev/null && return 0
    echo "   Adding $shell to $_shells_file"
    printf '%s\n' "$shell" | sudo tee -a "$_shells_file" >/dev/null || return 1
}

_set_shell() {
    local want=$1 shell current
    case "$want" in
    fish | zsh) ;;
    *)
        echo "orvix shell: takes fish, zsh or install, not '$want'" >&2
        return 2
        ;;
    esac

    shell="${ORVIX_SHELL_BIN:-$(command -v "$want" 2>/dev/null)}"
    if [[ -z "$shell" ]]; then
        echo "orvix shell: $want is not installed (orvix shell install)" >&2
        return 1
    fi

    current="$(_current_shell)"
    if [[ "$current" == "$shell" ]]; then
        echo "$want is already the login shell (log out and in if this terminal still runs $(_shell_name "$SHELL"))"
        return 0
    fi

    _allow_login_shell "$shell" || {
        echo "orvix shell: could not add $shell to $_shells_file" >&2
        return 1
    }
    sudo chsh -s "$shell" "$USER" || {
        echo "orvix shell: chsh failed; run: chsh -s $shell" >&2
        return 1
    }
    echo "Login shell changed to $shell. Log out and in to apply."
}

_install_fish() {
    command -v fish >/dev/null 2>&1 && {
        echo "fish is already installed"
        return 0
    }
    echo "Installing fish..."
    sudo pacman -S --needed --noconfirm fish || {
        echo "orvix shell: pacman could not install fish" >&2
        return 1
    }
}

cmd_status() {
    local current shell found=() json=""
    current="$(_current_shell)"
    for shell in fish zsh; do
        command -v "$shell" >/dev/null 2>&1 && found+=("$shell")
    done
    for shell in "${found[@]}"; do
        json+="${json:+,}\"$shell\""
    done
    if command -v jq >/dev/null 2>&1; then
        printf '{"login": "%s", "installed": [%s]}\n' "$current" "$json"
        return 0
    fi
    echo "login shell: ${current:-unknown}"
    if ((${#found[@]})); then
        echo "installed:   ${found[*]}"
    else
        echo "installed:   none"
    fi
}

case "$subcmd" in
status | "") cmd_status ;;
install)
    _install_fish || return 1
    _set_shell fish
    ;;
fish | zsh | bash | sh | nu) _set_shell "$subcmd" ;;
*)
    echo "usage: orvix shell [fish|zsh|install|status]" >&2
    return 2
    ;;
esac
