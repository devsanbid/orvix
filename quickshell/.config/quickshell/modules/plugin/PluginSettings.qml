pragma ComponentBehavior: Bound
import QtQuick
import qs.services

// A plugin's own settings page, inline in Settings › Plugins.
//
// It lives here, beside PluginServices, for the same reason: a plugin's QML is
// loaded by PluginHost, which resolves from this directory through
// qs.services, and importing the whole services/ directory from pages/ would
// shadow the singletons qmllint resolves there.
//
// Nothing is built while the plugin is off: its entry point is not meaningful
// until it is enabled, and a disabled plugin should not run QML.
Item {
    id: root

    required property var plugin

    readonly property bool hasPage: (plugin?.entryPoints?.settings ?? "") !== ""
    readonly property bool active: hasPage && (plugin?.enabled ?? false)

    visible: active
    implicitHeight: active ? loader.implicitHeight : 0

    // PluginHost builds as soon as it exists, so it sits behind a Loader that
    // is only active while the plugin is enabled.
    Loader {
        id: loader

        anchors.left: parent.left
        anchors.right: parent.right
        active: root.active
        sourceComponent: hostComponent
    }

    Component {
        id: hostComponent

        PluginHost {
            plugin: root.plugin
            kind: "settings"
        }
    }
}
