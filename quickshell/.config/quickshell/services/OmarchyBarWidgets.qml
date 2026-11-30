pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "OmarchyBarWidgets.js" as Lib

// Omarchy's bar widgets (the plugins with kind "bar-widget"), for the
// Settings › Bar page.
//
// Omarchy publishes every plugin it knows in `omarchy plugin catalog` (JSON,
// first-party and user ones). The ones that draw on a bar are the
// `bar-widget` kind: clock, tray, weather, media… Each entry is
//   { id, name, description, category, enabled, onBar, allowMultiple }
// where `enabled` is what Omarchy's shell reports right now and `onBar` is
// whether it sits in shell.json's bar layout.
//
// The switch in Settings › Bar › Plugins stores ids in state.json
// (`omarchy.barWidgets`). Orvix then draws that plugin's own QML on its bar.
// Omarchy's shell does not have to be running, and its shell.json is left
// alone. Nothing here edits Omarchy's files.
//
// The parsing rules are in OmarchyBarWidgets.js, tested in node.

Singleton {
    id: root

    // Omarchy installed, with a shell that can answer
    readonly property bool available: OmarchyService.available
    readonly property bool shellRunning: OmarchyService.shellRunning

    // What the catalogue said (the names and categories), what the shell
    // reports (enabled) and what the layout says (onBar); `widgets` is the
    // three folded together
    property var _catalog: []
    property var _enabled: ({})
    property var _onBar: ({})
    // The catalogue as Omarchy printed it, so a panel (the speed tests) can
    // be found by id even though it is not a bar widget
    property string catalogText: ""
    // [{ id, name, description, category, enabled, onBar, allowMultiple }]
    readonly property var widgets: Lib.merge(_catalog, _onBar, _enabled)
    property bool loading: false
    property string error: ""
    property bool loaded: false

    // The page keeps the two origins apart: Omarchy's own widgets, then the
    // ones installed from a git repo or written by hand. Each is grouped by
    // Omarchy's own category (Time, Network, Audio…).
    readonly property var omarchyWidgets: widgets.filter(w => w.source !== "community")
    readonly property var communityWidgets: widgets.filter(w => w.source === "community")
    readonly property var omarchyCategories: Lib.groupByCategory(omarchyWidgets)
    readonly property var communityCategories: Lib.groupByCategory(communityWidgets)

    readonly property int addedCount: widgets.filter(w => w.onBar).length
    readonly property int enabledCount: widgets.filter(w => w.enabled).length

    readonly property string shellJsonPath: Quickshell.env("HOME") + "/.config/omarchy/shell.json"

    // Which of these the user put on Orvix's bar. Omarchy's own layout is
    // left alone: that file is Omarchy's bar, and this is Orvix's.
    readonly property var shownIds: {
        const value = StateService.get("omarchy.barWidgets", []);
        return Array.isArray(value) ? value : [];
    }

    function shown(id: string): bool {
        return shownIds.indexOf(id) !== -1;
    }

    function setShown(id: string, on: bool): void {
        const has = shown(id);
        if (on === has)
            return;
        let ids = shownIds.slice();
        if (on)
            ids.push(id);
        else
            ids = ids.filter(item => item !== id);
        StateService.set("omarchy.barWidgets", ids);
    }

    // A widget whose QML did not load. The switch stays on; the row says why
    // nothing appeared.
    property var loadFailed: ({})

    function noteLoad(id: string, ok: bool): void {
        const next = Object.assign({}, loadFailed);
        if (ok)
            delete next[id];
        else
            next[id] = true;
        loadFailed = next;
    }

    function failed(id: string): bool {
        return loadFailed[id] === true;
    }

    // qs: URL of a plugin's entry QML, or "" when it isn't in the catalogue
    function entryUrl(id: string): string {
        const loc = Lib.locate(catalogText, id, OmarchyService.systemPluginsDir, OmarchyService.userPluginsDir);
        if (!loc)
            return "";
        const base = loc.root === "user" ? "../omarchy-user-plugins/" : "../omarchy-plugins/";
        return Qt.resolvedUrl(base + loc.rel);
    }

    // The service a bar widget reads (screen time's tracker). "" when it has none.
    function serviceUrl(id: string): string {
        const loc = Lib.serviceLocate(catalogText, id, OmarchyService.systemPluginsDir, OmarchyService.userPluginsDir);
        if (!loc)
            return "";
        const base = loc.root === "user" ? "../omarchy-user-plugins/" : "../omarchy-plugins/";
        return Qt.resolvedUrl(base + loc.rel);
    }

    // Reads the catalogue and the live enabled state. Called when the Bar
    // page opens and when one of the buttons is pressed.
    function refresh(): void {
        if (!available || loading)
            return;
        loading = true;
        catalogProc.running = true;
        enabledProc.running = true;
        layoutFile.reload();
    }

    // Turns one on. `placement` is optional (Omarchy picks the default spot)
    function enable(id: string): void {
        _withShell(["omarchy", "plugin", "enable", id], I18n.tr("Adding %1 to Omarchy's bar", _name(id)));
    }

    function disable(id: string): void {
        _withShell(["omarchy", "plugin", "disable", id], I18n.tr("Removing %1 from Omarchy's bar", _name(id)));
    }

    // Omarchy's plugin registry lives in its running shell: `omarchy plugin
    // enable` answers "omarchy-shell is not running" and changes nothing. So a
    // toggle starts the shell first when it has to. Its bar stays hidden (the
    // bar-off flag Orvix manages), so this brings up the plugins, not a second
    // bar.
    function _withShell(args: var, label: string): void {
        error = "";
        if (shellRunning) {
            run(args, label);
            return;
        }
        if (_startingShell) {
            // One at a time: the first toggle is the one that will run
            return;
        }
        _pending = {
            args: args,
            label: label
        };
        _startingShell = true;
        startProc.running = true;
    }

    // The toggle waiting for the shell to come up
    property var _pending: null
    // True while it starts: the page shows what is happening
    property bool _startingShell: false
    // What the page says while it waits
    readonly property string startingMessage: _startingShell ? I18n.tr("Starting Omarchy's shell so its plugins can change") : ""

    Process {
        id: startProc
        command: ["omarchy-launch-shell"]
        onExited: code => {
            if (code !== 0) {
                root._startingShell = false;
                root._pending = null;
                root.error = I18n.tr("Omarchy's shell couldn't start");
                return;
            }
            // The shell takes a few seconds to load its plugins: poll rather
            // than guess a delay
            waitTimer.tries = 0;
            waitTimer.restart();
        }
    }

    Timer {
        id: waitTimer
        property int tries: 0
        interval: 700
        repeat: true
        onTriggered: {
            tries++;
            if (root._shellAnswers()) {
                stop();
                root._startingShell = false;
                const next = root._pending;
                root._pending = null;
                // Up: the change can go through, and the reads have a shell
                if (next)
                    root.run(next.args, next.label);
                root.refresh();
                return;
            }
            if (tries > 20) {
                stop();
                root._startingShell = false;
                root._pending = null;
                root.error = I18n.tr("Omarchy's shell didn't come up; start it with omarchy-launch-shell");
            }
        }
    }

    // A cheap "is it there yet": the same test the shell-detection uses
    function _shellAnswers(): bool {
        return OmarchyService.shellRunning;
    }

    function toggle(id: string, on: bool): void {
        if (on)
            enable(id);
        else
            disable(id);
    }

    function _name(id: string): string {
        return widgets.find(w => w.id === id)?.name ?? id;
    }

    // One action at a time: the registry answers slowly when it rescans
    property string pendingId: ""
    property bool actionRunning: false

    function run(args: var, label: string): void {
        if (actionProc.running)
            return;
        actionRunning = true;
        lastAction = label;
        actionProc.run(args, {
            label
        });
    }

    property string lastAction: ""
    property string lastOutput: ""

    // shell.json's bar layout, to know what is on the bar
    function _setLayout(text: string): void {
        _onBar = Lib.layoutIds(text);
    }

    FileView {
        id: layoutFile
        path: root.shellJsonPath
        blockLoading: true
        printErrors: false
        watchChanges: true
        onLoaded: root._setLayout(text())
        onFileChanged: root._setLayout(text())
    }

    // Every plugin Omarchy knows
    Process {
        id: catalogProc
        command: ["omarchy", "plugin", "catalog"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.catalogText = text;
                const list = Lib.parseCatalog(text);
                if (list.length === 0 && text.trim() !== "")
                    root.error = I18n.tr("Unexpected output from omarchy plugin catalog");
                root._catalog = list;
            }
        }
        onExited: code => {
            root.loading = false;
            root.loaded = true;
            if (code !== 0 && root._catalog.length === 0)
                root.error = I18n.tr("omarchy plugin catalog failed");
        }
    }

    // What the running shell reports: only there while it runs
    Process {
        id: enabledProc
        command: root.shellRunning ? ["omarchy-shell", "shell", "listPlugins"] : []
        stdout: StdioCollector {
            onStreamFinished: root._enabled = Lib.parseEnabled(text)
        }
    }

    QueuedProcess {
        id: actionProc
        onExited: code => {
            root.actionRunning = false;
            if (code !== 0)
                root.error = I18n.tr("%1 failed", root.lastAction);
            // The layout and the catalogue moved: read them again
            root.loading = false;
            root.refresh();
        }
        stdout: StdioCollector {
            onStreamFinished: root.lastOutput = text.trim()
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const err = text.trim();
                if (err !== "")
                    root.lastOutput = err;
            }
        }
    }

    // The catalogue is what a summoned panel is looked up in, so it is read
    // at startup and again once Omarchy's colors file has been seen
    Component.onCompleted: root.refresh()
    onAvailableChanged: {
        if (available && catalogText === "")
            root.refresh();
    }
    // A shown id with no file is a failed widget, not a silent gap.
    onCatalogTextChanged: {
        if (catalogText === "")
            return;
        for (const id of shownIds) {
            if (entryUrl(id) === "")
                noteLoad(id, false);
        }
    }
}
