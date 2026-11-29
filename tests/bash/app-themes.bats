#!/usr/bin/env bats
# app-themes.sh: the Orvix palette in the editors, Alacritty, Firefox and
# the Omarchy apps that read the live theme snapshot. A throwaway HOME, so
# nothing here touches the real session.

load helpers

SCRIPT="$REPO/quickshell/.config/quickshell/scripts/app-themes.sh"

setup() {
    orvix_setup
    # Hermetic: do not call the real Omarchy renderer or browser policy.
    export ORVIX_THEME_RENDERER=""
    export ORVIX_ZED_GENERATOR=""
    export ORVIX_BROWSER_POLICY_CMD="$BATS_TEST_TMPDIR/policy"
    cat >"$ORVIX_BROWSER_POLICY_CMD" <<'EOF'
#!/bin/bash
echo "$@" >>"$STUB_LOG"
EOF
    chmod +x "$ORVIX_BROWSER_POLICY_CMD"

    mkdir -p "$HOME/.config/alacritty" \
        "$HOME/.config/Code/User" \
        "$HOME/.vscode/extensions" \
        "$HOME/.config/Cursor/User" \
        "$HOME/.cursor/extensions" \
        "$HOME/.config/zed" \
        "$HOME/.config/sublime-text" \
        "$HOME/.config/mozilla/firefox/abc.default" \
        "$HOME/.local/state/omarchy/current/theme"

    cat >"$HOME/.config/alacritty/alacritty.toml" <<'EOF'
[general]
import = ["~/.config/alacritty/themes/noctalia.toml"]

general.import = [ "~/.local/state/omarchy/current/theme/alacritty.toml" ]
EOF
    printf '{ "workbench.colorTheme": "Nord" }\n' >"$HOME/.config/Code/User/settings.json"
    printf '[]\n' >"$HOME/.vscode/extensions/extensions.json"
    printf '{ "workbench.colorTheme": "Nord" }\n' >"$HOME/.config/Cursor/User/settings.json"
    printf '[]\n' >"$HOME/.cursor/extensions/extensions.json"
    printf '{}\n' >"$HOME/.config/zed/settings.json"
    cat >"$HOME/.config/mozilla/firefox/profiles.ini" <<'EOF'
[Profile0]
Name=default
IsRelative=1
Path=abc.default
Default=1
EOF
    printf 'background = "#ffffff"\n' >"$HOME/.local/state/omarchy/current/theme/colors.toml"
}

# $1 scheme (dark|light), $2 syncOmarchy (true|false)
apply_theme() {
    local scheme="${1:-dark}" sync="${2:-true}"
    jq -n --arg scheme "$scheme" --argjson sync "$sync" \
        --slurpfile theme "$REPO/.data/themes/tokyonight.json" \
        '{palette: $theme[0].palette, terminal: $theme[0].terminal, scheme: $scheme, syncOmarchy: $sync}' \
        | bash "$SCRIPT"
}

@test "editors, alacritty, firefox and the omarchy snapshot follow the palette" {
    run apply_theme dark true
    assert_success

    run grep -c 'general.import' "$HOME/.config/alacritty/alacritty.toml"
    assert_output 1
    grep -q 'orvix/apps/alacritty.toml' "$HOME/.config/alacritty/alacritty.toml"
    grep -q 'background = "#1a1b26"' "$HOME/.cache/orvix/apps/alacritty.toml"

    grep -q '"workbench.colorTheme": "Orvix"' "$HOME/.config/Code/User/settings.json"
    grep -q '"workbench.colorTheme": "Orvix"' "$HOME/.config/Cursor/User/settings.json"
    jq -e '.type == "dark" and .colors["editor.background"] == "#1a1b26"' \
        "$HOME/.vscode/extensions/orvix-theme/themes/orvix-color-theme.json" >/dev/null
    jq -e '.contributes.themes[0].label == "Orvix"' \
        "$HOME/.vscode/extensions/orvix-theme/package.json" >/dev/null

    grep -q '"theme": "Orvix"' "$HOME/.config/zed/settings.json"
    jq -e '.themes[0].name == "Orvix" and .themes[0].style.background == "#1a1b26"' \
        "$HOME/.config/zed/themes/orvix.json" >/dev/null

    grep -q 'orvix.sublime-color-scheme' \
        "$HOME/.config/sublime-text/Packages/User/Preferences.sublime-settings"
    grep -q '#7aa2f7' "$HOME/.config/sublime-text/Packages/User/orvix.sublime-color-scheme"

    grep -qF '@import "orvix.css"; /* orvix */' \
        "$HOME/.config/mozilla/firefox/abc.default/chrome/userChrome.css"
    grep -q '#7aa2f7' "$HOME/.config/mozilla/firefox/abc.default/chrome/orvix.css"
    grep -q 'toolkit.legacyUserProfileCustomizations.stylesheets' \
        "$HOME/.config/mozilla/firefox/abc.default/user.js"

    grep -q 'accent = "#7aa2f7"' "$HOME/.local/state/omarchy/current/theme/colors.toml"
    grep -q '#ffffff' "$HOME/.local/state/omarchy/current/theme/colors.toml.orvix-bak"
    grep -q '1a1b26' "$STUB_LOG"
}

@test "a second apply does not duplicate the imports" {
    apply_theme
    apply_theme
    run grep -c 'orvix/apps/alacritty.toml' "$HOME/.config/alacritty/alacritty.toml"
    assert_output 1
    run grep -c 'orvix.css' "$HOME/.config/mozilla/firefox/abc.default/chrome/userChrome.css"
    assert_output 1
}

@test "following Omarchy leaves its live snapshot alone" {
    apply_theme dark false
    grep -q 'background = "#ffffff"' "$HOME/.local/state/omarchy/current/theme/colors.toml"
    [[ ! -e "$HOME/.local/state/omarchy/current/theme/colors.toml.orvix-bak" ]]
}

@test "the font family follows Orvix and the size stays" {
    cat >>"$HOME/.config/alacritty/alacritty.toml" <<'EOF'

[font]
normal = { family = "JetBrainsMono Nerd Font", style = "Regular" }
size = 9
EOF
    mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/qt6ct" "$HOME/.config/kitty"
    printf 'gtk-font-name=CaskaydiaCove Nerd Font 10\n' >"$HOME/.config/gtk-3.0/settings.ini"
    printf '[Fonts]\ngeneral="CaskaydiaCove Nerd Font,14,-1,5,400,0,0,0,0,0,0,0,0,0,0,1,Regular,0,0"\n' \
        >"$HOME/.config/qt6ct/qt6ct.conf"
    printf 'font_family CaskaydiaCove Nerd Font\n' >"$HOME/.config/kitty/kitty.conf"
    printf '# theme\n' >"$HOME/.config/kitty/current-theme.conf"
    printf '<?xml version="1.0"?>\n<fontconfig>\n  <match target="font"/>\n</fontconfig>\n' \
        >"$HOME/.config/fontconfig/fonts.conf" 2>/dev/null || {
        mkdir -p "$HOME/.config/fontconfig"
        printf '<?xml version="1.0"?>\n<fontconfig>\n  <match target="font"/>\n</fontconfig>\n' \
            >"$HOME/.config/fontconfig/fonts.conf"
    }

    jq -n --slurpfile theme "$REPO/.data/themes/tokyonight.json" \
        '{palette: $theme[0].palette, terminal: $theme[0].terminal, scheme: "dark", syncOmarchy: true, font: "BitstromWera Nerd Font"}' \
        | bash "$SCRIPT"

    grep -q 'family = "BitstromWera Nerd Font"' "$HOME/.config/alacritty/alacritty.toml"
    grep -q 'size = 9' "$HOME/.config/alacritty/alacritty.toml"
    grep -q '"editor.fontFamily": "BitstromWera Nerd Font"' "$HOME/.config/Code/User/settings.json"
    grep -q '"font_face": "BitstromWera Nerd Font"' \
        "$HOME/.config/sublime-text/Packages/User/Preferences.sublime-settings"
    grep -q '"ui_font_family": "BitstromWera Nerd Font"' "$HOME/.config/zed/settings.json"
    grep -q 'gtk-font-name=BitstromWera Nerd Font 10' "$HOME/.config/gtk-3.0/settings.ini"
    grep -q 'general="BitstromWera Nerd Font,14,' "$HOME/.config/qt6ct/qt6ct.conf"
    grep -q 'font_family BitstromWera Nerd Font' "$HOME/.config/kitty/kitty.conf"
    grep -q 'font_family BitstromWera Nerd Font' "$HOME/.config/kitty/current-theme.conf"
    grep -q 'BitstromWera Nerd Font' "$HOME/.config/fontconfig/fonts.conf"
    grep -q '<match target="font"/>' "$HOME/.config/fontconfig/fonts.conf"
    grep -q 'BitstromWera Nerd Font' "$HOME/.config/mozilla/firefox/abc.default/chrome/orvix.css"
}

@test "a light scheme is a light editor theme" {
    apply_theme light true
    jq -e '.type == "light"' "$HOME/.cache/orvix/apps/vscode-theme.json" >/dev/null
    jq -e '.themes[0].appearance == "light"' "$HOME/.cache/orvix/apps/zed.json" >/dev/null
}

@test "omarchy's renderer fills the apps it knows" {
    unset ORVIX_THEME_RENDERER
    command -v omarchy-theme-set-templates >/dev/null \
        || skip "omarchy templates are not installed"
    if command -v omazed-generator.sh >/dev/null; then
        unset ORVIX_ZED_GENERATOR
    fi
    run apply_theme
    assert_success
    grep -q 'background = "#1a1b26"' "$HOME/.cache/orvix/apps/alacritty.toml"
    [[ -s "$HOME/.local/state/omarchy/current/theme/qtengine.colors" ]]
    jq -e '.name == "Orvix"' "$HOME/.cache/orvix/apps/vscode-theme.json" >/dev/null
}
