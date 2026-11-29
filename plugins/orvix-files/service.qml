pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import qs.services

// Keeps the launcher, the folder handler and the upload portal installed.
// Which app is the default is a separate step (bin/use-as-default.sh), so
// disabling nothing here does not put Dolphin or Folio back.
Item {
    id: root

    readonly property string script: String(PluginBridge.dir) + "/bin/ensure.sh"

    Process {
        id: ensure
        command: [root.script]
    }

    Component.onCompleted: {
        if (root.script !== "/bin/ensure.sh")
            ensure.running = true;
    }
}
