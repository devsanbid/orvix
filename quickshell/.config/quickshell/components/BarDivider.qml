import QtQuick
import QtQuick.Layouts
import qs.config

// Thin vertical separator between items of a BarIsland
Rectangle {
    Layout.alignment: Qt.AlignVCenter
    // A divider needs less room than a button: the row's own spacing applies on
    // both sides, and a 6px gap either side of a 1px line reads as a hole.
    Layout.leftMargin: -Config.padding / 2
    Layout.rightMargin: -Config.padding / 2
    implicitWidth: 1
    implicitHeight: Config.barButtonHeight - Config.padding * 2
    color: Config.surface2Color
}
