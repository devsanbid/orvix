pragma ComponentBehavior: Bound
import QtQuick
import qs.Commons as Commons
import qs.config

// Omarchy's own shell is not touched. Inside Orvix, its widgets follow
// Orvix's type size and palette. A theme reload writes Style and Color
// back; this puts them back.
//
// The icon is smaller than the bar's text on purpose. Omarchy fits the
// glyph's ink to the pixel size, so a 20px icon paints bigger than an
// Orvix icon drawn at a 20px font.
Item {
    id: root

    visible: false
    width: 0
    height: 0

    property bool applying: false

    function hex(color): string {
        const c = Qt.color(color);
        const n = x => Math.round(x * 255).toString(16).padStart(2, "0");
        return ("#" + n(c.r) + n(c.g) + n(c.b)).toLowerCase();
    }

    function apply(): void {
        if (applying)
            return;
        const text = Math.max(1, Config.fontSizeSmall);
        const glyph = Math.max(12, Math.round(text * 0.8));
        const slot = Math.max(glyph + 6, Config.barButtonHeight);
        const family = String(Config.font || "");
        const overrides = Commons.Style.barOverrides || {};
        const surface = hex(Config.surface0Color);
        const sizeOk = Commons.Style.fontBaseSize === text && Commons.Style.barScaleWithFont === false && Number(overrides["icon-size"]) === glyph && Number(overrides["icon-slot"]) === slot && (family === "" || Commons.Style.fontFamily === family);
        const colorOk = hex(Commons.Color.foreground) === hex(Config.textColor) && hex(Commons.Color.accent) === hex(Config.accentColor) && hex(Commons.Color.popups.background) === surface && Commons.Style.styleOverrides["normal-color"] === "foreground";
        if (sizeOk && colorOk)
            return;
        applying = true;
        applyColors();
        applySize(text, glyph, slot, family);
        applying = false;
    }

    function applyColors(): void {
        const text = Config.textColor;
        const bg = Config.backgroundColor;
        const surface = Config.surface0Color;
        const surface1 = Config.surface1Color;
        const surface2 = Config.surface2Color;
        const accent = Config.accentColor;
        Commons.Color.foreground = text;
        Commons.Color.background = bg;
        Commons.Color.accent = accent;
        Commons.Color.urgent = Config.errorColor;
        Commons.Color.warning = Config.warningColor;
        Commons.Color.muted = Config.mutedColor;
        const next = Object.assign({}, Commons.Color.shellValues || {});
        const put = (key, color) => {
            next[key] = hex(color);
        };
        put("bar.background", surface);
        put("bar.text", text);
        put("bar.active", accent);
        put("popups.background", surface);
        put("popups.text", text);
        put("popups.border", surface2);
        put("tooltip.background", surface1);
        put("tooltip.text", text);
        put("tooltip.border", surface2);
        put("menu.background", surface);
        put("menu.text", text);
        put("menu.border", surface2);
        put("menu.selected-background", surface2);
        put("menu.selected-text", accent);
        put("notifications.background", surface);
        put("notifications.text", text);
        put("notifications.border", surface2);
        put("notifications.countdown", accent);
        put("hyprland.active-border", accent);
        put("hyprland.active-border-foreground", text);
        const alpha = String(Config.backgroundOpacity);
        next["popups.background-alpha"] = alpha;
        next["menu.background-alpha"] = alpha;
        next["tooltip.background-alpha"] = alpha;
        next["notifications.background-alpha"] = alpha;
        Commons.Color.shellValues = next;
        // Role names, so buttons follow the palette above instead of the
        // theme file's own hex.
        const style = Object.assign({}, Commons.Style.styleOverrides || {});
        style["normal-color"] = "foreground";
        style["normal-border"] = "muted";
        style["hover-cursor-color"] = "foreground";
        style["hover-cursor-border"] = "accent";
        style["focus-color"] = "foreground";
        style["focus-border"] = "accent";
        style["selected-color"] = "accent";
        style["selected-border"] = "accent";
        Commons.Style.styleOverrides = style;
    }

    function applySize(text, glyph, slot, family): void {
        Commons.Style.barScaleWithFont = false;
        Commons.Style.fontBaseSize = text;
        if (family !== "")
            Commons.Style.fontFamily = family;
        Commons.Style.barOverrides = {
            "icon-size": glyph,
            "icon-canvas": glyph,
            "icon-font": glyph,
            "icon-slot": slot,
            "size-horizontal": slot,
            "size-vertical": slot,
            "status-slot": slot
        };
    }

    Component.onCompleted: apply()

    Connections {
        target: Commons.Style

        function onFontBaseSizeChanged(): void {
            root.apply();
        }
        function onBarOverridesChanged(): void {
            root.apply();
        }
        function onStyleOverridesChanged(): void {
            root.apply();
        }
    }

    Connections {
        target: Commons.Color

        function onForegroundChanged(): void {
            root.apply();
        }
        function onShellValuesChanged(): void {
            root.apply();
        }
    }

    Connections {
        target: Config

        function onFontSizeSmallChanged(): void {
            root.apply();
        }
        function onBarButtonHeightChanged(): void {
            root.apply();
        }
        function onFontChanged(): void {
            root.apply();
        }
        function onTextColorChanged(): void {
            root.apply();
        }
        function onBackgroundColorChanged(): void {
            root.apply();
        }
        function onSurface0ColorChanged(): void {
            root.apply();
        }
        function onAccentColorChanged(): void {
            root.apply();
        }
        function onErrorColorChanged(): void {
            root.apply();
        }
        function onBackgroundOpacityChanged(): void {
            root.apply();
        }
    }
}
