pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.config
import qs.services

// Omarchy's own bar widgets, on Orvix's bar. Each one is the plugin's QML.
// The switch in Settings › Bar › Plugins decides which ids are here.
RowLayout {
    id: root

    // One per monitor would register the same IPC target twice. The first
    // screen draws them; the others keep the row out.
    property bool active: true

    visible: active && OmarchyBarWidgets.shownIds.length > 0
    // Tighter than the row's own spacing. Each Omarchy widget already pads
    // itself by its theme's control-padding-x (10px a side by default), so the
    // host's 6 stacked on top made a ~32px hole between icons where Orvix's
    // own buttons sit ~8 apart. 1 leaves the padding to the widgets, which is
    // what Omarchy's bar does.
    spacing: 1

    // What a widget reads as `bar`. A click calls hideTooltip before it opens
    // the panel, so those have to be real functions or the click stops there.
    // barSize is the icon's height. The popup uses barSizeFor(), because this
    // window is taller than the bar (corners and shadow).
    QtObject {
        id: stub

        property bool vertical: false
        property int barSize: Config.barButtonHeight
        property string position: Config.barOnBottom ? "bottom" : "top"
        property color foreground: Config.textColor
        property color barForeground: Config.textColor
        property color background: Config.surface0Color
        property color urgent: Config.accentColor
        property string fontFamily: Config.font
        property bool foregroundAnimationEnabled: !Config.themeTransitioning
        property bool transparent: false
        property var shell: shellApi
        property var activePopout: null
        property var clickTargets: []
        property var lastCard: null
        // Creates the panel host (and its IPC target) with the bar, so a
        // speed test can be summoned before any widget has asked for it.
        readonly property string _panels: OmarchyPanels.error

        function barSizeFor(screenName): int {
            return Config.barReservedHeight + Config.barCornerSize;
        }

        function showTooltip(target, text): void {}

        function hideTooltip(target): void {}

        function registerClickTarget(target): void {
            if (!target)
                return;
            const next = clickTargets.filter(t => t !== target);
            next.push(target);
            clickTargets = next;
        }

        function unregisterClickTarget(target): void {
            clickTargets = clickTargets.filter(t => t !== target);
        }

        function targetBelongsToWindow(target, window): bool {
            return true;
        }

        function requestPopout(owner): void {
            if (activePopout && activePopout !== owner && activePopout.close)
                activePopout.close();
            activePopout = owner;
        }

        function releasePopout(owner): void {
            if (activePopout === owner)
                activePopout = null;
        }

        function notePopoutCard(card): void {
            lastCard = card;
        }

        function popoutCardFor(owner): var {
            return lastCard;
        }

        function switchPanelFrom(owner, direction): bool {
            return false;
        }

        function run(command): void {
            const text = String(command || "");
            if (text !== "")
                Quickshell.execDetached(["sh", "-c", text]);
        }
    }

    QtObject {
        id: shellApi

        function summon(id, payload) {
            return OmarchyPanels.summon(String(id), String(payload || "{}"));
        }

        function hide(id) {
            OmarchyPanels.hide(String(id));
        }

        function serviceFor(id) {
            return OmarchyPanels.serviceFor(String(id || ""));
        }

        function updateEntryInline(id, entry) {
            return false;
        }
    }

    Component.onCompleted: OmarchyPanels.barShell = shellApi
    onActiveChanged: {
        if (active)
            OmarchyPanels.barShell = shellApi;
    }

    Repeater {
        model: root.active ? OmarchyBarWidgets.shownIds : []

        // Loader.implicitWidth is read-only here, so the slot is an Item that
        // takes the widget's own size. A panel hosted in the same item reports
        // the card's size; that is not the icon, so a huge or empty implicit
        // size falls back to one icon.
        delegate: Item {
            id: slot

            required property string modelData

            readonly property real iconSlot: Math.max(Config.barButtonHeight, Config.fontSizeNormal)
            readonly property real capW: Config.barHeight * 8

            implicitWidth: {
                if (!loader.item || loader.status !== Loader.Ready)
                    return 0;
                const w = loader.item.implicitWidth;
                if (w > 0 && w <= capW)
                    return w;
                return iconSlot;
            }
            implicitHeight: {
                if (!loader.item || loader.status !== Loader.Ready)
                    return 0;
                const h = loader.item.implicitHeight;
                if (h > 0 && h <= Config.barHeight)
                    return h;
                return Math.min(iconSlot, Config.barHeight);
            }
            Layout.alignment: Qt.AlignVCenter
            Layout.maximumWidth: capW
            Layout.maximumHeight: Config.barHeight
            visible: loader.status === Loader.Ready && implicitWidth > 0 && implicitHeight > 0

            Loader {
                id: loader

                anchors.fill: parent
                asynchronous: false
                source: root.active ? OmarchyBarWidgets.entryUrl(slot.modelData) : ""

                onStatusChanged: {
                    if (status === Loader.Error) {
                        OmarchyBarWidgets.noteLoad(slot.modelData, false);
                        console.warn("[Omarchy] widget failed to load:", slot.modelData);
                    } else if (status === Loader.Ready) {
                        OmarchyBarWidgets.noteLoad(slot.modelData, true);
                        if (item && "bar" in item)
                            item.bar = stub;
                    }
                }
            }
        }
    }
}
