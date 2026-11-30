pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.config
import qs.services
import "../rows/"
import "../../../components/"

// Settings › Browsers: the page font of the Chromium and Firefox families,
// kept at the same size and family so a page renders the same in either.
//
// Neither browser has a CLI for this, so the settings live where each engine
// keeps them (scripts/browser-fonts.sh explains both): webkit.webprefs in a
// Chromium profile's Preferences, and a marked block in a Firefox profile's
// user.js. A running browser keeps its old size until it restarts, which the
// page says rather than leaving you wondering.
ColumnLayout {
    id: page

    spacing: Config.spacing * 3

    // The profiles found, and what each has now
    property var profiles: []
    property bool loading: false
    property string error: ""

    readonly property var chromiumProfiles: profiles.filter(p => p.engine === "chromium")
    readonly property var firefoxProfiles: profiles.filter(p => p.engine === "firefox")
    readonly property var browsers: [...new Set(profiles.map(p => p.browser))]

    // What the engine currently uses, from its first profile: the page shows
    // one size per engine, since setting it writes them all
    function currentSize(engine: string): int {
        const p = profiles.find(x => x.engine === engine && x.size !== null);
        return p ? Number(p.size) : 0;
    }

    function currentFamily(engine: string): string {
        const p = profiles.find(x => x.engine === engine && x.family);
        return p ? String(p.family) : "";
    }

    readonly property string script: Quickshell.env("HOME") + "/.config/quickshell/scripts/browser-fonts.sh"

    // The size sent to both engines: one value, so the two match. Edited
    // through the slider; applied with the button, so dragging does not write
    // to five Preferences files on every step.
    property int pendingSize: 0
    property string pendingFamily: ""
    // 0 until the profiles have been read. 1 is the browser's own window size.
    property real pendingUi: 0
    property bool applied: false

    function refresh(): void {
        if (!listProc.running)
            listProc.running = true;
    }

    function applyFont(): void {
        if (writeProc.running)
            return;
        // The field's draft, not only what was submitted with Enter. Empty
        // means the font from Settings › Typography.
        let family = familyField.editing.trim();
        if (family === "")
            family = String(StateService.get("typography.font", "")).trim();
        pendingFamily = family;
        const payload = JSON.stringify({
            size: pendingSize,
            family: family,
            ui: pendingUi > 0 ? pendingUi : 1
        });
        writeProc.command = ["bash", script, "set", "chromium", payload];
        writeProc.engine = "chromium";
        writeProc.payload = payload;
        writeProc.running = true;
    }

    // ---- history: counts by age, and the clear that needs a confirmation ----
    QtObject {
        id: history

        readonly property string script: Quickshell.env("HOME") + "/.config/quickshell/scripts/browser-history.sh"

        // [{ browser, entries }] for all profiles together
        property var counts: []
        // "1" today, "7" week, "30" month, "" all
        property string age: "1"
        property bool running: false
        property bool confirming: false
        property string message: ""

        function refreshCounts(): void {
            if (listProc.running)
                return;
            listProc.running = true;
        }

        function run(): void {
            if (runProc.running)
                return;
            confirming = false;
            running = true;
            message = "";
            pending = ["chromium", "firefox"];
            next();
        }

        property var pending: []

        function next(): void {
            if (pending.length === 0) {
                running = false;
                message = I18n.tr("History cleared. A browser that was open was skipped.");
                refreshCounts();
                return;
            }
            const engine = pending[0];
            pending = pending.slice(1);
            runProc.command = ["bash", script, "clear", engine].concat(age === "" ? [] : [age]);
            runProc.running = true;
        }

        function _parseCounts(text: string): void {
            try {
                const list = JSON.parse(text || "[]");
                const byBrowser = {};
                for (const p of list)
                    byBrowser[p.browser] = (byBrowser[p.browser] ?? 0) + Number(p.entries || 0);
                counts = Object.keys(byBrowser).map(b => ({
                    browser: b,
                    entries: byBrowser[b]
                }));
            } catch (e) {
                counts = [];
            }
        }
    }

    Component.onCompleted: {
        refresh();
        history.refreshCounts();
    }

    Process {
        id: listProc
        command: ["bash", page.script, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = JSON.parse(text || "[]");
                    page.profiles = Array.isArray(list) ? list : [];
                    // Start the controls from the Chromium side: it is the one
                    // whose size most often needs raising
                    if (page.pendingSize === 0) {
                        const size = page.currentSize("chromium") || page.currentSize("firefox") || 16;
                        page.pendingSize = size;
                    }
                    if (page.pendingFamily === "") {
                        const family = page.currentFamily("chromium") || page.currentFamily("firefox") || StateService.get("typography.font", "");
                        page.pendingFamily = family;
                    }
                    if (page.pendingUi === 0) {
                        const scaled = page.profiles.find(p => p.ui);
                        page.pendingUi = scaled ? Number(scaled.ui) : 1;
                    }
                    page.applied = false;
                } catch (e) {
                    page.error = I18n.tr("couldn't read the browser profiles");
                }
            }
        }
        onExited: code => {
            page.loading = false;
            if (code !== 0)
                page.error = I18n.tr("couldn't read the browser profiles");
        }
    }

    // Chromium first, then the same value for Firefox: two runs, one button
    Process {
        id: writeProc
        property string engine: ""
        property string payload: ""

        onExited: code => {
            if (code !== 0) {
                page.error = I18n.tr("%1 failed", engine);
                return;
            }
            if (engine === "chromium") {
                // Chromium done; the same value goes to Firefox next.
                // Setting running here is dropped (the handler is still in
                // onExited), so the start waits until this returns.
                engine = "firefox";
                writeProc.command = ["bash", page.script, "set", "firefox", payload];
                Qt.callLater(() => {
                    writeProc.running = true;
                });
                return;
            }
            page.applied = true;
            page.refresh();
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const out = text.trim();
                if (out !== "")
                    console.log("[BrowserFonts]", out);
            }
        }
    }

    // ===================== WHAT WAS FOUND =====================
    SettingsGroup {
        title: I18n.tr("Browsers found")

        InfoRow {
            label: I18n.tr("Chromium family")
            value: page.chromiumProfiles.length === 0 ? I18n.tr("none installed") : page.chromiumProfiles.map(p => p.browser).filter((b, i, a) => a.indexOf(b) === i).join(", ")
        }

        InfoRow {
            label: I18n.tr("Firefox family")
            value: page.firefoxProfiles.length === 0 ? I18n.tr("none installed") : page.firefoxProfiles.map(p => p.browser).filter((b, i, a) => a.indexOf(b) === i).join(", ")
        }

        InfoRow {
            visible: page.profiles.length === 0 && !page.loading
            label: I18n.tr("Nothing found")
            value: I18n.tr("Chromium, Chrome, Brave, Edge, Vivaldi, Firefox, Zen and Librewolf are looked for in their usual places")
        }

        InfoRow {
            visible: page.error !== ""
            label: I18n.tr("Problem")
            value: page.error
        }
    }

    // ===================== PAGE FONT =====================
    SettingsGroup {
        title: I18n.tr("Page font")

        SliderRow {
            label: I18n.tr("Text size")
            description: I18n.tr("The size a page's body text uses, the same in every browser. 16 is what browsers ship with; Chromium's default looks small on a large screen")
            from: 10
            to: 48
            stepSize: 1
            value: page.pendingSize
            format: v => Math.round(v) + "px"
            enabled: page.profiles.length > 0
            onMoved: value => {
                page.pendingSize = Math.round(value);
                page.applied = false;
            }
        }

        SliderRow {
            label: I18n.tr("Search bar and window")
            description: I18n.tr("How big the address bar, tabs and menus are. 1 is the browser's own size, and the page scales with it. Raise it when the whole window looks small. An open browser keeps the old size until it restarts.")
            from: 1
            to: 2
            stepSize: 0.1
            value: page.pendingUi > 0 ? page.pendingUi : 1
            format: v => Number(v).toFixed(1) + "×"
            enabled: page.profiles.length > 0
            onMoved: value => {
                page.pendingUi = value;
                page.applied = false;
            }
        }

        TextFieldRow {
            id: familyField

            label: I18n.tr("Font family")
            description: I18n.tr("The family a page's text uses. Leave it empty to use the font from Settings › Typography.")
            text: page.pendingFamily
            placeholder: StateService.get("typography.font", "")
            // submitted, not a text binding: the row follows external changes
            // and reports a finished edit here
            onSubmitted: value => {
                page.pendingFamily = value;
                page.applied = false;
            }
        }

        SettingRow {
            label: I18n.tr("Apply")
            description: page.applied ? I18n.tr("Saved. A browser that is open keeps its old size until it restarts.") : I18n.tr("Writes the same size and family to every Chromium and Firefox profile found")

            ActionButton {
                icon: "\u{f0450}"
                text: I18n.tr("Apply to all")
                enabled: page.profiles.length > 0 && !writeProc.running
                onClicked: page.applyFont()
            }
        }

        SettingRow {
            label: I18n.tr("Re-read")
            description: I18n.tr("Read what the profiles have now, after a change made in a browser's own settings")
            enabled: !listProc.running

            ActionButton {
                icon: "\u{f0e2}"
                text: I18n.tr("Refresh")
                enabled: !listProc.running
                onClicked: page.refresh()
            }
        }
    }

    // ===================== EACH ONE =====================
    Repeater {
        model: page.chromiumProfiles

        SettingsGroup {
            id: chromiumGroup

            required property var modelData

            visible: page.chromiumProfiles.length > 1
            title: I18n.tr("Chromium · %1", chromiumGroup.modelData.path.split("/").pop())

            InfoRow {
                label: I18n.tr("Text size")
                value: chromiumGroup.modelData.size === null ? I18n.tr("browser default") : chromiumGroup.modelData.size + "px"
            }

            InfoRow {
                label: I18n.tr("Font")
                value: chromiumGroup.modelData.family !== "" ? chromiumGroup.modelData.family : I18n.tr("browser default")
            }
        }
    }

    Repeater {
        model: page.firefoxProfiles

        SettingsGroup {
            id: firefoxGroup

            required property var modelData

            visible: page.firefoxProfiles.length > 1
            title: I18n.tr("Firefox · %1", firefoxGroup.modelData.browser)

            InfoRow {
                label: I18n.tr("Text size")
                value: firefoxGroup.modelData.size === null ? I18n.tr("browser default") : firefoxGroup.modelData.size + "px"
            }

            InfoRow {
                label: I18n.tr("Font")
                value: firefoxGroup.modelData.family !== "" ? firefoxGroup.modelData.family : I18n.tr("browser default")
            }
        }
    }

    // ===================== HISTORY =====================
    // Reading and clearing history needs the browser closed: both engines lock
    // their SQLite file while running, and a write underneath a live browser
    // is written back over from its memory. The page says so instead of
    // failing quietly.
    SettingsGroup {
        title: I18n.tr("History")

        InfoRow {
            label: I18n.tr("Entries")
            value: history.counts.length === 0 ? I18n.tr("none found") : history.counts.map(c => c.browser + " " + c.entries).join(", ")
        }

        SelectRow {
            label: I18n.tr("Older than")
            description: I18n.tr("How much of the history clearing would remove. Today is the last 24 hours.")
            segmentWidth: Config.fontSizeNormal * 6
            options: [
                {
                    label: I18n.tr("Today"),
                    value: "1"
                },
                {
                    label: I18n.tr("Week"),
                    value: "7"
                },
                {
                    label: I18n.tr("Month"),
                    value: "30"
                },
                {
                    label: I18n.tr("All"),
                    value: ""
                }
            ]
            value: history.age
            onSelected: value => {
                history.age = value;
                history.confirming = false;
            }
        }

        SettingRow {
            label: history.confirming ? I18n.tr("Clear now?") : I18n.tr("Clear history")
            description: history.message !== "" ? history.message : I18n.tr("Chromium and Firefox are cleared separately; a browser that is open has to be closed first")
            enabled: !history.running

            ActionButton {
                icon: "\u{f0e7e}"
                text: history.confirming ? I18n.tr("Yes, clear") : I18n.tr("Clear")
                baseColor: history.confirming ? Config.errorColor : Config.surface1Color
                enabled: !history.running
                onClicked: {
                    if (history.confirming)
                        history.run();
                    else
                        history.confirming = true;
                }
            }
        }
    }
}
