// Orvix Files.
//
// The rail, the list and grid, the selection panel, the keys, and the Choose
// bar follow Pinax, Tacit's files app (modules/ii/files in
// https://github.com/tacit-os/tacit, GPL-3.0). Colors and the typeface are
// Orvix's: the palette file the shell writes, and Settings › Typography.
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Qt.labs.platform
import Quickshell
import Quickshell.Io
import "Files.js" as Files

Window {
    id: win

    // Read the request before the folder model exists. An empty model folder
    // lists the process's current directory, and that listing can report Ready
    // after the window has already stored the folder it was asked for.
    function initialRequest() {
        const path = Quickshell.env("ORVIX_FILES_REQUEST");
        if (!path)
            return { "mode": "browse" };
        const data = Files.readJsonFile(path);
        return data || { "mode": "browse" };
    }

    property var request: initialRequest()
    readonly property string mode: request.mode || "browse"
    readonly property bool picking: mode === "open" || mode === "folder" || mode === "save" || mode === "savefiles"
    readonly property bool saving: mode === "save" || mode === "savefiles"
    readonly property bool directoryMode: mode === "folder" || mode === "savefiles"
    property string folder: request.folder || StandardPaths.writableLocation(StandardPaths.HomeLocation)
    property string selectName: request.select || ""
    property var backStack: []
    property var forwardStack: []
    property bool showHidden: false
    property string query: ""
    property string viewMode: "list"
    property var selected: ({})
    property int anchor: 0
    property var clip: ({ "op": "", "paths": [] })
    property string status: ""
    property bool answered: false
    property int filterIndex: 0
    property string saveText: ""
    property bool pathEditing: false
    property string pendingReplace: ""
    property bool menuIsDir: false
    property var places: []
    property color background: "#0f1511"
    property color surface: "#1b211d"
    property color surface2: "#262b27"
    property color line: "#303632"
    property color text: "#dfe4de"
    property color subtext: "#c0c9c1"
    property color accent: "#90d5ae"
    property color inkOnAccent: "#003822"
    property string fontFamily: "CaskaydiaCove NF"
    readonly property var filters: request.filters || []
    readonly property var currentFilter: filters.length > filterIndex ? filters[filterIndex] : null

    // Upload and save windows start with "Choose" so Hyprland can float them.
    // Opening a folder stays titled Files and tiles with the other windows.
    title: picking ? ("Choose" + (request.title ? " — " + request.title : "")) : "Files"
    color: background
    width: 1120
    height: 720
    minimumWidth: 760
    minimumHeight: 460
    visible: false
    flags: picking ? Qt.Dialog | Qt.WindowStaysOnTopHint : Qt.Window

    function applyPalette(raw) {
        let data = null;
        try {
            data = JSON.parse(raw);
        } catch (e) {
            return;
        }
        if (!data || !data.background)
            return;
        background = data.background;
        surface = data.surface0 || surface;
        surface2 = data.surface1 || surface2;
        line = data.surface2 || line;
        text = data.text || text;
        subtext = data.subtext || subtext;
        accent = data.accent || accent;
        inkOnAccent = data.textReverse || inkOnAccent;
    }

    function applyFont(raw) {
        try {
            const data = JSON.parse(raw);
            if (data.typography && data.typography.font)
                fontFamily = data.typography.font;
        } catch (e) {}
    }

    function hexColor(color) {
        return Files.hex(color);
    }

    function rebuildPlaces() {
        const home = StandardPaths.writableLocation(StandardPaths.HomeLocation);
        const rows = [
            ["Home", home, "\uf015"],
            ["Desktop", StandardPaths.writableLocation(StandardPaths.DesktopLocation), "\uf108"],
            ["Downloads", StandardPaths.writableLocation(StandardPaths.DownloadLocation), "\uf019"],
            ["Documents", StandardPaths.writableLocation(StandardPaths.DocumentsLocation), "\uf15b"],
            ["Pictures", StandardPaths.writableLocation(StandardPaths.PicturesLocation), "\uf03e"],
            ["Music", StandardPaths.writableLocation(StandardPaths.MusicLocation), "\uf001"],
            ["Videos", StandardPaths.writableLocation(StandardPaths.MoviesLocation), "\uf03d"],
            ["Computer", "/", "\uf0a0"],
            ["Trash", home + "/.local/share/Trash/files", "\uf1f8"]
        ];
        const next = [];
        for (let i = 0; i < rows.length; i++)
            next.push({ "label": rows[i][0], "path": rows[i][1], "glyph": rows[i][2] });
        places = next;
    }

    function placeCurrent(path) {
        let best = "";
        for (let i = 0; i < places.length; i++) {
            const p = places[i].path;
            if (p === "/")
                continue;
            if (path === p || path.startsWith(p + "/")) {
                if (p.length > best.length)
                    best = p;
            }
        }
        return best || (path === "/" ? "/" : "");
    }

    function go(path, remember) {
        if (!path)
            return;
        const next = path.length > 1 ? path.replace(/\/+$/, "") : path;
        if (remember !== false && next !== folder) {
            backStack = backStack.concat([folder]);
            forwardStack = [];
        }
        selected = ({});
        query = "";
        folder = next;
        pathEditing = false;
    }

    function up() {
        go(Files.parentPath(folder));
    }

    function back() {
        if (backStack.length === 0)
            return;
        const prev = backStack[backStack.length - 1];
        backStack = backStack.slice(0, -1);
        forwardStack = [folder].concat(forwardStack);
        go(prev, false);
    }

    function forward() {
        if (forwardStack.length === 0)
            return;
        const nxt = forwardStack[0];
        forwardStack = forwardStack.slice(1);
        backStack = backStack.concat([folder]);
        go(nxt, false);
    }

    function selectedPaths() {
        return Object.keys(selected);
    }

    function selectOnly(path, index) {
        selected = ({});
        const next = {};
        next[path] = true;
        selected = next;
        anchor = index;
    }

    function toggleSelect(path) {
        const next = Object.assign({}, selected);
        if (next[path])
            delete next[path];
        else
            next[path] = true;
        selected = next;
    }

    function selectRange(index) {
        const from = Math.min(anchor, index);
        const to = Math.max(anchor, index);
        const next = {};
        for (let i = from; i <= to && i < dirModel.count; i++) {
            next[dirModel.get(i, "filePath")] = true;
        }
        selected = next;
    }

    function clickRow(path, index, mouse) {
        if (mouse.modifiers & Qt.ControlModifier)
            toggleSelect(path);
        else if (mouse.modifiers & Qt.ShiftModifier)
            selectRange(index);
        else
            selectOnly(path, index);
        anchor = index;
    }

    function openEntry(path, isDir) {
        if (isDir) {
            go(path);
            return;
        }
        if (picking && !directoryMode) {
            selectOnly(path, 0);
            choose();
            return;
        }
        if (saving && mode === "save") {
            saveText = Files.baseName(path);
            return;
        }
        Qt.openUrlExternally(Files.toFileUrl(path));
    }

    function choose() {
        let paths = selectedPaths();
        if (directoryMode) {
            const dirs = paths.filter(p => {
                for (let i = 0; i < dirModel.count; i++) {
                    if (dirModel.get(i, "filePath") === p)
                        return dirModel.get(i, "fileIsDir");
                }
                return false;
            });
            paths = dirs.length ? dirs : [folder];
        } else {
            paths = paths.filter(p => {
                for (let i = 0; i < dirModel.count; i++) {
                    if (dirModel.get(i, "filePath") === p)
                        return !dirModel.get(i, "fileIsDir");
                }
                return true;
            });
            if (paths.length === 0)
                return;
        }
        finish(0, paths);
    }

    function saveAs() {
        const name = saveText.trim();
        if (!name || name === "." || name === ".." || name.indexOf("/") >= 0) {
            status = "Type a file name";
            return;
        }
        const dest = (folder === "/" ? "/" : folder + "/") + name;
        const exists = dirModel && (function () {
            for (let i = 0; i < dirModel.count; i++) {
                if (dirModel.get(i, "fileName") === name && !dirModel.get(i, "fileIsDir"))
                    return true;
            }
            return false;
        })();
        if (exists) {
            pendingReplace = dest;
            ask.kind = "replace";
            ask.visible = true;
            return;
        }
        finish(0, [dest]);
    }

    function saveFiles() {
        const names = request.files || [];
        const paths = [];
        for (let i = 0; i < names.length; i++) {
            const name = names[i] || "file";
            paths.push((folder === "/" ? "/" : folder + "/") + name);
        }
        if (paths.length === 0)
            paths.push(folder);
        finish(0, paths.length && mode === "savefiles" && !(request.files || []).length ? [folder] : (mode === "savefiles" ? paths : [folder]));
    }

    function finish(response, paths) {
        if (answered)
            return;
        answered = true;
        if (!request.result) {
            Qt.quit();
            return;
        }
        const payload = JSON.stringify({
            "response": response,
            "paths": paths || [],
            "filter": filterIndex,
            "background": hexColor(background),
            "count": dirModel.count,
            "folder": folder,
            "model": String(dirModel.folder)
        });
        writer.command = ["python3", "-c", "import json,sys; json.dump(json.loads(sys.argv[1]), open(sys.argv[2],'w'))", payload, request.result];
        writer.running = true;
    }

    function runOps(args, done) {
        if (ops.running) {
            status = "Still working";
            return;
        }
        ops.done = done || "";
        ops.command = [Quickshell.env("ORVIX_FILES_OPS") || (Quickshell.shellDir + "/../bin/files-ops")].concat(args);
        ops.running = true;
    }

    function trashSelected(permanent) {
        const paths = selectedPaths();
        if (paths.length === 0)
            return;
        runOps([permanent ? "delete" : "trash"].concat(paths), "reload");
    }

    function paste() {
        if (!clip.paths || clip.paths.length === 0)
            return;
        runOps([clip.op === "cut" ? "move" : "copy", folder].concat(clip.paths), clip.op === "cut" ? "clear-clip" : "reload");
    }

    function copyPath() {
        const paths = selectedPaths();
        const text = paths.length ? paths.join("\n") : folder;
        copier.command = ["wl-copy", text];
        copier.running = true;
        status = "Path copied";
    }

    function terminalHere() {
        let command = "kitty";
        try {
            const data = JSON.parse(stateFile.text());
            if (data.apps && data.apps.terminal && data.apps.terminal.command)
                command = data.apps.terminal.command;
        } catch (e) {}
        const bin = command.split(" ")[0];
        term.command = [bin, "-d", folder]; // many terminals ignore -d; kitty and foot accept it, others open home
        if (bin === "kitty")
            term.command = ["kitty", "--working-directory", folder];
        else if (bin === "foot")
            term.command = ["foot", "--working-directory", folder];
        else if (bin === "alacritty")
            term.command = ["alacritty", "--working-directory", folder];
        else if (bin === "ghostty")
            term.command = ["ghostty", "--working-directory=" + folder];
        else
            term.command = [bin];
        term.running = true;
    }

    function crumbs() {
        if (folder === "/")
            return [{ "label": "Computer", "path": "/" }];
        const parts = folder.split("/").filter(p => p !== "");
        const rows = [{ "label": "Computer", "path": "/" }];
        let built = "";
        for (let i = 0; i < parts.length; i++) {
            built += "/" + parts[i];
            rows.push({ "label": parts[i], "path": built });
        }
        return rows;
    }

    function refreshListing() {
        // Setting the same URL again does not reload. A throwaway filter does.
        const current = dirModel.nameFilters;
        dirModel.nameFilters = ["*.orvix-refresh-none"];
        dirModel.nameFilters = current;
    }

    Component.onCompleted: {
        rebuildPlaces();
        if (request.name)
            saveText = request.name;
        visible = true;
        requestActivate();
        keys.forceActiveFocus();
    }

    onClosing: close => {
        if (!answered) {
            if (picking)
                finish(1, []);
            else
                Qt.quit();
        }
        close.accepted = true;
    }

    FileView {
        id: paletteFile
        path: (Quickshell.env("HOME") || "") + "/.cache/matugen/quickshell-palette.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: win.applyPalette(text())
    }

    FileView {
        id: stateFile
        path: (Quickshell.env("HOME") || "") + "/.config/quickshell/state.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: win.applyFont(text())
    }

    FolderListModel {
        id: dirModel
        folder: Files.toFileUrl(win.folder)
        showDirsFirst: true
        showHidden: win.showHidden
        showDotAndDotDot: false
        sortField: FolderListModel.Name
        sortCaseSensitive: false
        // Portal globs stay a label. Applying them as name filters would hide
        // folders, and then a picture upload could not leave the start folder.
        nameFilters: win.query ? ["*" + win.query.replace(/[\[\]\*\?]/g, "") + "*"] : ["*"]
        onStatusChanged: {
            if (status !== FolderListModel.Ready)
                return;
            if (win.selectName) {
                for (let i = 0; i < count; i++) {
                    if (get(i, "fileName") === win.selectName) {
                        win.selectOnly(get(i, "filePath"), i);
                        if (win.viewMode === "list")
                            list.positionViewAtIndex(i, ListView.Contain);
                        break;
                    }
                }
                win.selectName = "";
            }
            // Ignore a Ready that belongs to a folder we already left.
            if (win.mode === "selftest" && Files.samePath(folder, win.folder))
                win.finish(count > 0 ? 0 : 2, []);
        }
    }

    Process {
        id: writer
        onExited: Qt.quit()
    }
    Process {
        id: ops
        property string done: ""
        stdout: StdioCollector {
            onStreamFinished: {
                let data = null;
                try {
                    data = JSON.parse(text.trim().split("\n").pop());
                } catch (e) {
                    data = { "ok": false, "error": text.trim() || "failed" };
                }
                win.status = data.ok ? "" : (data.error || "failed");
                if (ops.done === "clear-clip")
                    win.clip = { "op": "", "paths": [] };
                if (data.ok)
                    win.refreshListing();
                ops.done = "";
            }
        }
    }
    Process { id: copier }
    Process { id: term }

    Rectangle {
        id: body
        anchors.fill: parent
        color: win.background
        focus: false

        RowLayout {
            anchors.fill: parent
            spacing: 0

            Rectangle {
                id: rail
                Layout.preferredWidth: 220
                Layout.fillHeight: true
                color: win.surface

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 2

                    Text {
                        text: "Places"
                        color: win.subtext
                        font.family: win.fontFamily
                        font.pixelSize: 12
                        font.capitalization: Font.AllUppercase
                        Layout.bottomMargin: 8
                    }

                    Repeater {
                        model: win.places
                        delegate: Rectangle {
                            id: place
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: 8
                            color: win.placeCurrent(win.folder) === modelData.path ? Qt.alpha(win.accent, 0.22) : (area.containsMouse ? win.surface2 : "transparent")

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 10
                                Text {
                                    text: place.modelData.glyph
                                    color: win.placeCurrent(win.folder) === place.modelData.path ? win.accent : win.subtext
                                    font.family: win.fontFamily
                                    font.pixelSize: 15
                                }
                                Text {
                                    text: place.modelData.label
                                    color: win.text
                                    font.family: win.fontFamily
                                    font.pixelSize: 14
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }
                            }
                            MouseArea {
                                id: area
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.go(place.modelData.path)
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.fillHeight: true
                color: win.line
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 56
                    color: win.surface

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 6

                        Repeater {
                            model: [
                                { "t": "←", "ok": win.backStack.length > 0 },
                                { "t": "→", "ok": win.forwardStack.length > 0 },
                                { "t": "↑", "ok": win.folder !== "/" }
                            ]
                            delegate: Rectangle {
                                required property var modelData
                                required property int index
                                implicitWidth: 32
                                implicitHeight: 32
                                radius: 8
                                color: nav.containsMouse && modelData.ok ? win.surface2 : "transparent"
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.t
                                    color: modelData.ok ? win.text : win.line
                                    font.pixelSize: 16
                                }
                                MouseArea {
                                    id: nav
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: modelData.ok
                                    onClicked: index === 0 ? win.back() : index === 1 ? win.forward() : win.up()
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: 8
                            color: win.background
                            border.width: 1
                            border.color: win.pathEditing ? win.accent : win.line

                            Flickable {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                visible: !win.pathEditing
                                contentWidth: crumbRow.implicitWidth
                                clip: true
                                Row {
                                    id: crumbRow
                                    spacing: 4
                                    height: parent.height
                                    Repeater {
                                        model: win.crumbs()
                                        delegate: Text {
                                            required property var modelData
                                            required property int index
                                            text: (index ? "  /  " : "") + modelData.label
                                            color: index === win.crumbs().length - 1 ? win.text : win.subtext
                                            font.family: win.fontFamily
                                            font.pixelSize: 14
                                            anchors.verticalCenter: parent.verticalCenter
                                            MouseArea {
                                                anchors.fill: parent
                                                onClicked: win.go(modelData.label === "Computer" && modelData.path === "/" ? "/" : modelData.path)
                                            }
                                        }
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        win.pathEditing = true;
                                        pathField.text = win.folder;
                                        pathField.forceActiveFocus();
                                        pathField.selectAll();
                                    }
                                }
                            }
                            TextField {
                                id: pathField
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                visible: win.pathEditing
                                text: win.folder
                                color: win.text
                                font.family: win.fontFamily
                                font.pixelSize: 14
                                background: null
                                selectByMouse: true
                                onAccepted: win.go(text)
                                onActiveFocusChanged: if (!activeFocus) win.pathEditing = false
                                Keys.onEscapePressed: win.pathEditing = false
                            }
                        }

                        TextField {
                            id: filterField
                            Layout.preferredWidth: 160
                            Layout.preferredHeight: 34
                            placeholderText: "Filter"
                            placeholderTextColor: win.subtext
                            text: win.query
                            color: win.text
                            font.family: win.fontFamily
                            font.pixelSize: 14
                            selectByMouse: true
                            onTextChanged: win.query = text
                            background: Rectangle {
                                radius: 8
                                color: win.background
                                border.color: filterField.activeFocus ? win.accent : win.line
                                border.width: 1
                            }
                            Keys.onEscapePressed: {
                                text = "";
                                keys.forceActiveFocus();
                            }
                        }

                        Rectangle {
                            implicitWidth: viewLabel.implicitWidth + 16
                            implicitHeight: 32
                            radius: 8
                            color: viewArea.containsMouse ? win.surface2 : "transparent"
                            Text {
                                id: viewLabel
                                anchors.centerIn: parent
                                text: win.viewMode === "list" ? "Grid" : "List"
                                color: win.subtext
                                font.family: win.fontFamily
                                font.pixelSize: 13
                            }
                            MouseArea {
                                id: viewArea
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: win.viewMode = win.viewMode === "list" ? "grid" : "list"
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: win.line
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        ListView {
                            id: list
                            anchors.fill: parent
                            anchors.margins: 8
                            visible: win.viewMode === "list"
                            clip: true
                            model: dirModel
                            boundsBehavior: Flickable.StopAtBounds
                            spacing: 2
                            delegate: Rectangle {
                                id: row
                                required property string fileName
                                required property string filePath
                                required property bool fileIsDir
                                required property int index
                                required property var fileSize
                                width: list.width
                                height: 36
                                radius: 8
                                color: win.selected[filePath] ? Qt.alpha(win.accent, 0.22) : (rowArea.containsMouse ? win.surface2 : "transparent")
                                opacity: win.clip.op === "cut" && win.clip.paths.indexOf(filePath) >= 0 ? 0.45 : 1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 10
                                    Text {
                                        text: Files.glyphFor(row.fileName, row.fileIsDir)
                                        color: row.fileIsDir ? win.accent : win.subtext
                                        font.family: win.fontFamily
                                        font.pixelSize: 16
                                    }
                                    Text {
                                        text: row.fileName
                                        color: win.text
                                        font.family: win.fontFamily
                                        font.pixelSize: 14
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: row.fileIsDir ? "" : Files.formatSize(row.fileSize)
                                        color: win.subtext
                                        font.family: win.fontFamily
                                        font.pixelSize: 12
                                    }
                                }
                                MouseArea {
                                    id: rowArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        win.clickRow(row.filePath, row.index, mouse);
                                        if (mouse.button === Qt.RightButton) {
                                            const at = rowArea.mapToItem(body, mouse.x, mouse.y);
                                            win.openMenu(at.x, at.y, row.fileIsDir);
                                        }
                                        keys.forceActiveFocus();
                                    }
                                    onDoubleClicked: win.openEntry(row.filePath, row.fileIsDir)
                                }
                            }
                        }

                        GridView {
                            id: grid
                            anchors.fill: parent
                            anchors.margins: 8
                            visible: win.viewMode === "grid"
                            clip: true
                            model: dirModel
                            cellWidth: 116
                            cellHeight: 108
                            boundsBehavior: Flickable.StopAtBounds
                            delegate: Rectangle {
                                id: cell
                                required property string fileName
                                required property string filePath
                                required property bool fileIsDir
                                required property int index
                                width: grid.cellWidth - 8
                                height: grid.cellHeight - 8
                                radius: 8
                                color: win.selected[filePath] ? Qt.alpha(win.accent, 0.22) : (cellArea.containsMouse ? win.surface2 : "transparent")
                                opacity: win.clip.op === "cut" && win.clip.paths.indexOf(filePath) >= 0 ? 0.45 : 1

                                Column {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 6
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: Files.glyphFor(cell.fileName, cell.fileIsDir)
                                        color: cell.fileIsDir ? win.accent : win.subtext
                                        font.family: win.fontFamily
                                        font.pixelSize: 28
                                    }
                                    Text {
                                        width: parent.width
                                        text: cell.fileName
                                        color: win.text
                                        font.family: win.fontFamily
                                        font.pixelSize: 12
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        maximumLineCount: 2
                                        wrapMode: Text.Wrap
                                    }
                                }
                                MouseArea {
                                    id: cellArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        win.clickRow(cell.filePath, cell.index, mouse);
                                        if (mouse.button === Qt.RightButton) {
                                            const at = cellArea.mapToItem(body, mouse.x, mouse.y);
                                            win.openMenu(at.x, at.y, cell.fileIsDir);
                                        }
                                        keys.forceActiveFocus();
                                    }
                                    onDoubleClicked: win.openEntry(cell.filePath, cell.fileIsDir)
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: dirModel.status === FolderListModel.Ready && dirModel.count === 0
                            text: win.query ? "Nothing matches" : "This folder is empty"
                            color: win.subtext
                            font.family: win.fontFamily
                            font.pixelSize: 15
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: preview.visible ? 280 : 0
                        Layout.fillHeight: true
                        visible: preview.shown
                        color: win.surface

                        Column {
                            id: preview
                            readonly property var paths: win.selectedPaths()
                            readonly property bool shown: paths.length === 1 && win.width >= 980
                            readonly property string path: paths.length === 1 ? paths[0] : ""
                            readonly property string name: path ? Files.baseName(path) : ""
                            readonly property bool image: /\.(png|jpe?g|webp|gif|bmp|avif)$/i.test(name)
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 12
                            visible: shown

                            Image {
                                width: parent.width
                                height: preview.image ? 180 : 0
                                visible: preview.image
                                source: preview.image ? Files.toFileUrl(preview.path) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                cache: false
                            }
                            Text {
                                width: parent.width
                                text: preview.image ? "" : Files.glyphFor(preview.name, false)
                                color: win.accent
                                font.family: win.fontFamily
                                font.pixelSize: 36
                                visible: !preview.image && preview.name
                            }
                            Text {
                                width: parent.width
                                text: preview.name
                                color: win.text
                                font.family: win.fontFamily
                                font.pixelSize: 15
                                wrapMode: Text.Wrap
                            }
                            Text {
                                width: parent.width
                                text: preview.path
                                color: win.subtext
                                font.family: win.fontFamily
                                font.pixelSize: 12
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: win.line
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: win.saving ? 52 : 28
                    color: win.surface

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        spacing: 10
                        Text {
                            text: {
                                const n = win.selectedPaths().length;
                                if (win.status)
                                    return win.status;
                                if (n === 1)
                                    return "1 selected";
                                if (n > 1)
                                    return n + " selected";
                                return dirModel.count + (dirModel.count === 1 ? " item" : " items");
                            }
                            color: win.status ? win.accent : win.subtext
                            font.family: win.fontFamily
                            font.pixelSize: 12
                            Layout.fillWidth: !win.saving
                            elide: Text.ElideRight
                        }
                        TextField {
                            id: saveName
                            visible: win.mode === "save"
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            text: win.saveText
                            placeholderText: "File name"
                            placeholderTextColor: win.subtext
                            color: win.text
                            font.family: win.fontFamily
                            font.pixelSize: 14
                            selectByMouse: true
                            onTextChanged: win.saveText = text
                            onAccepted: win.saveAs()
                            background: Rectangle {
                                radius: 8
                                color: win.background
                                border.color: saveName.activeFocus ? win.accent : win.line
                                border.width: 1
                            }
                        }
                        Text {
                            visible: win.filters.length > 1
                            text: win.currentFilter ? win.currentFilter.name : ""
                            color: win.subtext
                            font.family: win.fontFamily
                            font.pixelSize: 12
                            MouseArea {
                                anchors.fill: parent
                                onClicked: win.filterIndex = (win.filterIndex + 1) % win.filters.length
                            }
                        }
                    }
                }
            }
        }

        // Choose, the filled pill, sits on the folder. Cancel sends nothing back.
        Rectangle {
            id: pickBar
            visible: win.picking && !win.saving
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 36
            width: pickRow.implicitWidth + 28
            height: 48
            radius: 18
            color: win.surface
            border.width: 1
            border.color: win.line

            Row {
                id: pickRow
                anchors.centerIn: parent
                spacing: 10
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: win.directoryMode ? "\uf07b" : "\uf093"
                    color: win.accent
                    font.family: win.fontFamily
                    font.pixelSize: 16
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        const who = win.request.asker ? win.request.asker + " wants " : "Choose ";
                        const what = win.directoryMode ? "a folder" : "a file";
                        const n = win.selectedPaths().length;
                        if (n === 0)
                            return who + what;
                        if (n === 1)
                            return who + Files.baseName(win.selectedPaths()[0]);
                        return who + n + " files";
                    }
                    color: win.text
                    font.family: win.fontFamily
                    font.pixelSize: 14
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: cancelText.implicitWidth + 22
                    height: 30
                    radius: 15
                    color: cancelArea.containsMouse ? win.surface2 : "transparent"
                    Text {
                        id: cancelText
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: win.text
                        font.family: win.fontFamily
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: cancelArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: win.finish(1, [])
                    }
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: win.directoryMode || win.selectedPaths().length > 0
                    width: chooseText.implicitWidth + 22
                    height: 30
                    radius: 15
                    color: win.accent
                    Text {
                        id: chooseText
                        anchors.centerIn: parent
                        text: win.request.accept || "Choose"
                        color: win.inkOnAccent
                        font.family: win.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: win.directoryMode && win.mode !== "open" ? win.choose() : win.choose()
                    }
                }
            }
        }

        Rectangle {
            visible: win.saving
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: 16
            anchors.bottomMargin: 10
            width: saveRow.implicitWidth
            height: 34
            color: "transparent"
            Row {
                id: saveRow
                spacing: 8
                Rectangle {
                    width: saveCancel.implicitWidth + 22
                    height: 32
                    radius: 8
                    color: saveCancelArea.containsMouse ? win.surface2 : "transparent"
                    Text {
                        id: saveCancel
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: win.text
                        font.family: win.fontFamily
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: saveCancelArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: win.finish(1, [])
                    }
                }
                Rectangle {
                    width: saveOk.implicitWidth + 22
                    height: 32
                    radius: 8
                    color: win.accent
                    Text {
                        id: saveOk
                        anchors.centerIn: parent
                        text: win.request.accept || (win.mode === "savefiles" ? "Save" : "Save")
                        color: win.inkOnAccent
                        font.family: win.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: win.mode === "save" ? win.saveAs() : win.saveFiles()
                    }
                }
            }
        }

        Rectangle {
            id: ask
            visible: false
            property string kind: ""
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 48
            width: Math.min(420, parent.width - 80)
            height: askCol.implicitHeight + 28
            radius: 16
            color: win.surface
            border.color: win.line
            border.width: 1

            Column {
                id: askCol
                anchors.centerIn: parent
                width: parent.width - 28
                spacing: 10
                Text {
                    width: parent.width
                    text: ask.kind === "replace" ? "Replace this file?" : (ask.kind === "rename" ? "Rename" : "Folder")
                    color: win.text
                    font.family: win.fontFamily
                    font.pixelSize: 15
                }
                TextField {
                    id: renameField
                    visible: ask.kind === "rename" || ask.kind === "mkdir"
                    width: parent.width
                    color: win.text
                    font.family: win.fontFamily
                    font.pixelSize: 14
                    selectByMouse: true
                    background: Rectangle { color: win.background; radius: 8; border.color: win.line; border.width: 1 }
                    onAccepted: win.commitAsk()
                }
                Text {
                    visible: ask.kind === "replace"
                    width: parent.width
                    text: Files.baseName(win.pendingReplace)
                    color: win.subtext
                    font.family: win.fontFamily
                    font.pixelSize: 13
                    elide: Text.ElideMiddle
                }
                Row {
                    spacing: 8
                    Rectangle {
                        width: askNo.implicitWidth + 20
                        height: 30
                        radius: 8
                        color: askNoArea.containsMouse ? win.surface2 : "transparent"
                        Text { id: askNo; anchors.centerIn: parent; text: "Cancel"; color: win.text; font.family: win.fontFamily; font.pixelSize: 13 }
                        MouseArea { id: askNoArea; anchors.fill: parent; hoverEnabled: true; onClicked: { ask.visible = false; keys.forceActiveFocus(); } }
                    }
                    Rectangle {
                        width: askYes.implicitWidth + 20
                        height: 30
                        radius: 8
                        color: win.accent
                        Text {
                            id: askYes
                            anchors.centerIn: parent
                            text: ask.kind === "replace" ? "Replace" : (ask.kind === "mkdir" ? "Create" : "Rename")
                            color: win.inkOnAccent
                            font.family: win.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }
                        MouseArea { anchors.fill: parent; onClicked: win.commitAsk() }
                    }
                }
            }
        }
    }

    function openMenu(x, y, isDir) {
        menuIsDir = isDir === true;
        menu.x = Math.min(x + 230, body.width - menu.width - 8);
        menu.y = Math.min(y + 56, body.height - menu.height - 8);
        menu.visible = true;
    }

    function commitAsk() {
        if (ask.kind === "replace") {
            ask.visible = false;
            finish(0, [pendingReplace]);
            return;
        }
        const name = renameField.text.trim();
        if (!name)
            return;
        const paths = selectedPaths();
        if (ask.kind === "rename" && paths.length === 1)
            runOps(["rename", paths[0], name], "reload");
        if (ask.kind === "mkdir")
            runOps(["mkdir", folder, name], "reload");
        ask.visible = false;
        keys.forceActiveFocus();
    }

    function startRename() {
        const paths = selectedPaths();
        if (paths.length !== 1)
            return;
        ask.kind = "rename";
        renameField.text = Files.baseName(paths[0]);
        ask.visible = true;
        renameField.forceActiveFocus();
        renameField.selectAll();
    }

    function startMkdir() {
        ask.kind = "mkdir";
        renameField.text = "New folder";
        ask.visible = true;
        renameField.forceActiveFocus();
        renameField.selectAll();
    }

    Rectangle {
        id: menu
        visible: false
        width: 180
        height: menuCol.implicitHeight + 8
        radius: 10
        color: win.surface
        border.color: win.line
        border.width: 1
        z: 5
        Column {
            id: menuCol
            anchors.centerIn: parent
            width: parent.width - 8
            Repeater {
                model: ["Open", "Rename", "Copy", "Cut", "Paste", "Trash"]
                delegate: Rectangle {
                    required property string modelData
                    required property int index
                    width: menuCol.width
                    height: 30
                    radius: 6
                    color: menuArea.containsMouse ? win.surface2 : "transparent"
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        x: 8
                        text: modelData
                        color: win.text
                        font.family: win.fontFamily
                        font.pixelSize: 13
                    }
                    MouseArea {
                        id: menuArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            menu.visible = false;
                            if (index === 0) {
                                const path = win.selectedPaths()[0];
                                if (path)
                                    win.openEntry(path, win.menuIsDir);
                            } else if (index === 1)
                                win.startRename();
                            else if (index === 2)
                                win.clip = { "op": "copy", "paths": win.selectedPaths() };
                            else if (index === 3)
                                win.clip = { "op": "cut", "paths": win.selectedPaths() };
                            else if (index === 4)
                                win.paste();
                            else
                                win.trashSelected(false);
                        }
                    }
                }
            }
        }
    }

    Item {
        id: keys
        focus: true
        Keys.onPressed: event => {
            if (pathField.activeFocus || filterField.activeFocus || renameField.activeFocus || saveName.activeFocus)
                return;
            const idx = Math.max(0, win.anchor);
            if (event.key === Qt.Key_Escape) {
                if (menu.visible)
                    menu.visible = false;
                else if (ask.visible)
                    ask.visible = false;
                else if (win.query)
                    win.query = "";
                else if (win.selectedPaths().length)
                    win.selected = ({});
                else if (win.picking)
                    win.finish(1, []);
                event.accepted = true;
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (win.saving && win.mode === "save" && saveName.activeFocus)
                    return;
                if (dirModel.count === 0)
                    return;
                const path = dirModel.get(idx, "filePath");
                const isDir = dirModel.get(idx, "fileIsDir");
                if (win.picking && !isDir && !win.directoryMode)
                    win.choose();
                else if (win.directoryMode && (event.modifiers & Qt.ControlModifier))
                    win.choose();
                else
                    win.openEntry(path, isDir);
                event.accepted = true;
            } else if (event.key === Qt.Key_Backspace) {
                win.up();
                event.accepted = true;
            } else if (event.key === Qt.Key_Up && idx > 0) {
                const path = dirModel.get(idx - 1, "filePath");
                win.selectOnly(path, idx - 1);
                list.positionViewAtIndex(idx - 1, ListView.Contain);
                event.accepted = true;
            } else if (event.key === Qt.Key_Down && idx < dirModel.count - 1) {
                const path = dirModel.get(idx + 1, "filePath");
                win.selectOnly(path, idx + 1);
                list.positionViewAtIndex(idx + 1, ListView.Contain);
                event.accepted = true;
            } else if (event.key === Qt.Key_Left && (event.modifiers & Qt.AltModifier)) {
                win.back();
                event.accepted = true;
            } else if (event.key === Qt.Key_Right && (event.modifiers & Qt.AltModifier)) {
                win.forward();
                event.accepted = true;
            } else if (event.key === Qt.Key_L && (event.modifiers & Qt.ControlModifier)) {
                win.pathEditing = true;
                pathField.text = win.folder;
                pathField.forceActiveFocus();
                pathField.selectAll();
                event.accepted = true;
            } else if (event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) {
                filterField.forceActiveFocus();
                event.accepted = true;
            } else if (event.key === Qt.Key_H && (event.modifiers & Qt.ControlModifier)) {
                win.showHidden = !win.showHidden;
                event.accepted = true;
            } else if (event.key === Qt.Key_N && (event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)) {
                win.startMkdir();
                event.accepted = true;
            } else if (event.key === Qt.Key_F2) {
                win.startRename();
                event.accepted = true;
            } else if (event.key === Qt.Key_Delete) {
                win.trashSelected(event.modifiers & Qt.ShiftModifier);
                event.accepted = true;
            } else if (event.key === Qt.Key_A && (event.modifiers & Qt.ControlModifier)) {
                const next = {};
                for (let i = 0; i < dirModel.count; i++)
                    next[dirModel.get(i, "filePath")] = true;
                win.selected = next;
                event.accepted = true;
            } else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)) {
                win.copyPath();
                event.accepted = true;
            } else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier)) {
                win.clip = { "op": "copy", "paths": win.selectedPaths() };
                event.accepted = true;
            } else if (event.key === Qt.Key_X && (event.modifiers & Qt.ControlModifier)) {
                win.clip = { "op": "cut", "paths": win.selectedPaths() };
                event.accepted = true;
            } else if (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier)) {
                win.paste();
                event.accepted = true;
            } else if (event.key === Qt.Key_T && (event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier)) {
                win.terminalHere();
                event.accepted = true;
            } else if (event.key === Qt.Key_1 && (event.modifiers & Qt.ControlModifier)) {
                win.viewMode = "list";
                event.accepted = true;
            } else if (event.key === Qt.Key_2 && (event.modifiers & Qt.ControlModifier)) {
                win.viewMode = "grid";
                event.accepted = true;
            } else if (event.key === Qt.Key_W && (event.modifiers & Qt.ControlModifier)) {
                if (win.picking)
                    win.finish(1, []);
                else
                    Qt.quit();
                event.accepted = true;
            } else if (event.text && event.text.length === 1 && !(event.modifiers & Qt.ControlModifier) && /[^\s]/.test(event.text)) {
                filterField.text = event.text;
                filterField.forceActiveFocus();
                event.accepted = true;
            }
        }
    }

    Timer {
        interval: 8000
        running: win.mode === "selftest"
        onTriggered: {
            if (!win.answered)
                win.finish(2, []);
        }
    }
}
