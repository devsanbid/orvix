pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.config
import qs.services

// Disposable Sandbox: the switch that turns the feature on, and the system
// image it needs.
//
// A plugin cannot import the shell's own rows or components (they live in
// folders, not modules), so this is plain QtQuick built to look like them,
// with the colours and sizes from qs.config so it follows the theme.
//
// Enabling is what downloads the image (~12 GB), so it never happens by
// itself: the button asks, the page shows progress, and a failure leaves the
// reason on screen instead of a spinner that stops.
ColumnLayout {
    id: page

    spacing: Config.spacing * 3

    readonly property string script: (Quickshell.env("ORVIX_DIR") || (Quickshell.env("HOME") + "/.orvix")) + "/plugins/orvix-sandbox/bin/sandbox-image.sh"

    // {"present","bytes","path","partial","partial_bytes"}
    property var state: ({})
    property bool fetching: false
    property string message: ""
    property bool failed: false

    readonly property bool ready: state.present === true
    readonly property real imageGB: Number(state.bytes ?? 0) / 1073741824
    readonly property real partialGB: Number(state.partial_bytes ?? 0) / 1073741824

    function refresh(): void {
        if (!statusProc.running)
            statusProc.running = true;
    }

    function download(): void {
        if (fetching)
            return;
        fetching = true;
        failed = false;
        message = I18n.tr("Downloading the system image (about 12 GB). Closing Settings pauses it; it resumes where it left off.");
        fetchProc.running = true;
    }

    Component.onCompleted: refresh()

    // One titled card of rows, like the shell's SettingsGroup
    component Card: Rectangle {
        id: card

        default property alias content: column.data
        property string title

        Layout.fillWidth: true
        implicitHeight: column.implicitHeight + Config.padding * 4
        radius: Config.radiusLarge
        color: Config.cardColor

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Config.padding * 2
            spacing: Config.spacing

            Text {
                Layout.fillWidth: true
                visible: card.title !== ""
                text: card.title.toUpperCase()
                font.family: Config.font
                font.pixelSize: Config.fontSizeSmall
                font.bold: true
                font.letterSpacing: 1
                color: Config.accentColor
            }

            ColumnLayout {
                id: column

                Layout.fillWidth: true
                spacing: Config.spacing
            }
        }
    }

    // A label on the left, a value or a control on the right
    component Row: Rectangle {
        id: row

        property string label
        property string value
        property string description
        default property alias control: controlSlot.data

        Layout.fillWidth: true
        implicitHeight: Math.max(48, rowText.implicitHeight + Config.padding * 2)
        radius: Config.radiusSmall
        color: Config.surface0Color

        ColumnLayout {
            anchors.left: parent.left
            anchors.right: controlSlot.left
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Config.padding * 1.5
            spacing: 2

            Text {
                id: rowText

                Layout.fillWidth: true
                text: row.label
                font.family: Config.font
                font.pixelSize: Config.fontSizeNormal
                font.bold: true
                color: Config.textColor
                elide: Text.ElideRight
            }

            Text {
                Layout.fillWidth: true
                visible: row.description !== undefined && row.description !== ""
                text: row.description ?? ""
                font.family: Config.font
                font.pixelSize: Config.fontSizeSmall
                color: Config.subtextColor
                wrapMode: Text.WordWrap
            }
        }

        Text {
            anchors.right: controlSlot.left
            anchors.rightMargin: Config.padding * 2
            anchors.verticalCenter: parent.verticalCenter
            visible: (row.value ?? "") !== "" && controlSlot.children.length === 0
            text: row.value ?? ""
            font.family: Config.font
            font.pixelSize: Config.fontSizeNormal
            color: Config.subtextColor
        }

        RowLayout {
            id: controlSlot

            anchors.right: parent.right
            anchors.rightMargin: Config.padding * 1.5
            anchors.verticalCenter: parent.verticalCenter
            spacing: Config.spacing
        }
    }

    // A button in the shell's colours
    component Button: Rectangle {
        id: btn

        property string text
        property bool danger: false

        signal clicked

        implicitWidth: btnLabel.implicitWidth + Config.padding * 4
        implicitHeight: Config.fontSizeNormal * 2.6
        radius: Config.radiusSmall
        color: btn.danger ? Config.errorColor : Config.accentColor
        opacity: mouse.pressed ? 0.8 : (mouse.containsMouse ? 0.9 : 1)

        Text {
            id: btnLabel

            anchors.centerIn: parent
            text: btn.text
            font.family: Config.font
            font.pixelSize: Config.fontSizeNormal
            font.bold: true
            color: btn.danger ? Config.textColor : Config.background0Color
        }

        MouseArea {
            id: mouse

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    Card {
        title: I18n.tr("System image")

        Row {
            label: I18n.tr("Status")
            value: page.fetching ? I18n.tr("Downloading…") : (page.ready ? I18n.tr("Installed (%1 GB)", page.imageGB.toFixed(1)) : I18n.tr("Not installed"))
        }

        Row {
            label: I18n.tr("Size")
            value: I18n.tr("About 12 GB, downloaded once")
        }

        // A partial download resumes rather than starting again: a 12 GB
        // download that restarts is a real cost to the user.
        Row {
            visible: page.state.partial === true
            label: I18n.tr("Partial download")
            value: I18n.tr("%1 GB so far, resuming continues it", page.partialGB.toFixed(1))
        }

        Row {
            visible: page.message !== ""
            label: page.failed ? I18n.tr("Problem") : I18n.tr("Info")
            value: page.message
        }

        Row {
            label: page.ready ? I18n.tr("Ready") : I18n.tr("Download the image")
            description: page.ready ? (I18n.tr("Start a session from Settings › System › Sandbox.")) : (I18n.tr("One download, then every session starts from it."))

            Button {
                visible: !page.ready
                text: page.fetching ? I18n.tr("Downloading…") : I18n.tr("Download")
                onClicked: page.download()
            }

            Button {
                visible: page.ready
                danger: true
                text: I18n.tr("Remove")
                onClicked: removeProc.running = true
            }
        }
    }

    Card {
        title: I18n.tr("What it is for")

        Row {
            label: I18n.tr("Isolation")
            description: I18n.tr("Your home folder is not shared, no host credentials are passed in, and the guest can only reach the network outwards.")
        }

        Row {
            label: I18n.tr("Persistence")
            description: I18n.tr("None. Every session starts from the same image and is destroyed when it ends.")
        }
    }

    Process {
        id: statusProc
        command: ["bash", page.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    page.state = JSON.parse(text || "{}");
                } catch (e) {
                    page.state = ({});
                }
            }
        }
    }

    Process {
        id: fetchProc
        command: ["bash", page.script, "fetch"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim();
                if (t !== "")
                    page.message = t.split("\n").pop();
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const t = text.trim();
                if (t !== "") {
                    page.failed = true;
                    page.message = t.split("\n").pop();
                }
            }
        }
        onExited: code => {
            page.fetching = false;
            if (code !== 0) {
                page.failed = true;
            } else {
                page.message = I18n.tr("The system image is ready.");
                page.failed = false;
            }
            page.refresh();
        }
    }

    Process {
        id: removeProc
        command: ["bash", page.script, "remove"]
        onExited: {
            page.message = I18n.tr("The system image was removed.");
            page.failed = false;
            page.refresh();
        }
    }
}
