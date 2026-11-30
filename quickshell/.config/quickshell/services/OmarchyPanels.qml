pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// Hosts an Omarchy panel (the internet speed test, the disk speed test) inside
// Orvix. The panel is Omarchy's own QML. Summoning it calls its open(), which
// is what omarchy-shell does; dismissing it calls close(), which stops the
// measurement. Nothing here starts omarchy-shell.
Item {
    id: root

    visible: false
    width: 0
    height: 0

    property string error: ""
    property string payloadJson: "{}"
    property bool pendingOpen: false
    property string openId: ""
    // The bar's shell object. A widget's service reads it for serviceFor().
    property var barShell: null
    property var services: ({})

    readonly property var shellApi: panelShell

    QtObject {
        id: panelShell

        function hide(id) {
            root.hide(id);
        }

        function summon(id, payload) {
            return root.summon(id, payload);
        }
    }

    function summon(id: string, payload: string): bool {
        error = "";
        payloadJson = payload || "{}";
        const url = OmarchyBarWidgets.entryUrl(id);
        if (url === "") {
            if (OmarchyBarWidgets.catalogText === "") {
                openId = id;
                pendingOpen = true;
                OmarchyBarWidgets.refresh();
                return true;
            }
            error = id;
            return false;
        }
        openId = id;
        pendingOpen = true;
        if (panelLoader.source.toString() === url && panelLoader.item) {
            _open();
            return true;
        }
        panelLoader.setSource(url);
        return true;
    }

    function hide(id: string): void {
        if (id !== "" && openId !== "" && id !== openId)
            return;
        pendingOpen = false;
        if (panelLoader.item && panelLoader.item.close)
            panelLoader.item.close();
        openId = "";
    }

    function _open(): void {
        const item = panelLoader.item;
        if (!item)
            return;
        if ("shell" in item)
            item.shell = shellApi;
        if ("manifest" in item && item.manifest === null)
            item.manifest = { id: openId };
        pendingOpen = false;
        if (item.open)
            item.open(payloadJson);
    }

    Loader {
        id: panelLoader

        active: root.openId !== ""
        onLoaded: {
            if (root.pendingOpen)
                root._open();
        }
        onStatusChanged: {
            if (status === Loader.Error) {
                root.error = root.openId;
                root.pendingOpen = false;
                console.warn("[Omarchy] panel failed to load:", root.openId);
            }
        }
    }

    Connections {
        target: OmarchyBarWidgets

        function onCatalogTextChanged(): void {
            if (root.pendingOpen && root.openId !== "" && panelLoader.source.toString() === "")
                root.summon(root.openId, root.payloadJson);
        }
    }

    // `qs ipc call omarchy summon omarchy.speedtest` and the same for hide.
    // The launcher uses summon() directly; this is the same door for a keybind.
    IpcHandler {
        target: "omarchy"

        function summon(id: string, payload: string): string {
            const ok = root.summon(id, payload || "{}");
            return ok ? "ok" : "missing " + id; // i18n-ignore
        }

        function hide(id: string): string {
            root.hide(id || "");
            return "ok"; // i18n-ignore
        }

        function status(): string {
            return JSON.stringify({
                shown: OmarchyBarWidgets.shownIds,
                failed: OmarchyBarWidgets.loadFailed,
                open: root.openId,
                error: root.error
            });
        }
    }

    function serviceFor(id: string): var {
        return services[id] || null;
    }

    function noteService(id: string, item): void {
        const next = Object.assign({}, services);
        if (item)
            next[id] = item;
        else
            delete next[id];
        services = next;
    }

    function giveShell(): void {
        const map = services;
        for (const id in map) {
            const item = map[id];
            if (item && barShell && ("shell" in item))
                item.shell = barShell;
        }
    }

    onBarShellChanged: giveShell()

    // Keep-loaded plugin services (screen time's tracker). Not on the bar:
    // the widget asks shell.serviceFor() for this object.
    Repeater {
        model: OmarchyBarWidgets.shownIds

        delegate: Loader {
            required property string modelData

            readonly property string url: OmarchyBarWidgets.serviceUrl(modelData)

            active: url !== ""
            asynchronous: false
            visible: false
            source: url

            onLoaded: {
                if (item) {
                    item.visible = false;
                    if (root.barShell && ("shell" in item))
                        item.shell = root.barShell;
                }
                root.noteService(modelData, item);
            }
            onStatusChanged: {
                if (status === Loader.Error)
                    console.warn("[Omarchy] service failed to load:", modelData);
            }
        }
    }

    // Icon size. Only loaded when this shell was started with Omarchy's QML,
    // so a machine without Omarchy never imports it.
    Loader {
        active: Quickshell.env("ORVIX_OMARCHY") === "1"
        asynchronous: false
        visible: false
        source: "../modules/bar/OmarchyStyleFit.qml"
    }
}
