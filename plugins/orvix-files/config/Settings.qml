pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.config

// Settings › Plugins › Files. Plain Qt Quick, like the other plugin pages:
// the shell's own rows are not a module a plugin can import.
ColumnLayout {
    id: page

    spacing: Config.spacing * 3

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: column.implicitHeight + Config.padding * 4
        radius: Config.radiusLarge
        color: Config.cardColor

        ColumnLayout {
            id: column
            anchors.fill: parent
            anchors.margins: Config.padding * 2
            spacing: Config.spacing

            Text {
                Layout.fillWidth: true
                text: "Files"
                color: Config.textColor
                font.family: Config.font
                font.pixelSize: Config.fontSizeLarge
            }

            Text {
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: "Folders and upload dialogs open in Orvix Files. The window follows Pinax (rail, list or grid, and a Choose bar) and uses the Orvix palette and font. A browser that is already open still has the previous dialog until you start it again."
                color: Config.subtextColor
                font.family: Config.font
                font.pixelSize: Config.fontSizeNormal
            }

            Rectangle {
                Layout.preferredWidth: openLabel.implicitWidth + Config.padding * 3
                Layout.preferredHeight: Config.fontSizeNormal + Config.padding * 2
                radius: Config.radiusLarge
                color: Config.accentColor

                Text {
                    id: openLabel
                    anchors.centerIn: parent
                    text: "Open Files"
                    color: Config.textReverseColor
                    font.family: Config.font
                    font.pixelSize: Config.fontSizeNormal
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: opener.running = true
                }
            }
        }
    }

    Process {
        id: opener
        command: ["orvix-files"]
    }
}
