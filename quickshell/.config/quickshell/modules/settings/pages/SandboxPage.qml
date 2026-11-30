pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs.config
import qs.services
import "../rows/"
import "../../../components/"

// Settings › System › Sandbox: a disposable Linux desktop.
//
// The one rule the page exists to make unmistakable: everything in a session
// is destroyed when it ends. The warning is shown before starting, the end
// button asks before acting, and the confirmation names the destruction
// rather than "close". There is no persistent mode to switch to.
ColumnLayout {
    id: page

    spacing: Config.spacing * 3

    SandboxService {
        id: sandbox
    }

    // The confirmation is a state of this page, not a dialog: a dialog here
    // could be dismissed by a click outside it, and this decision deserves
    // an explicit answer.
    property bool confirming: false

    SettingsGroup {
        title: I18n.tr("Disposable Sandbox")

        InfoRow {
            label: I18n.tr("What it is")
            value: I18n.tr("A separate Linux desktop in a virtual machine, for running things you do not trust and experiments you may want to throw away")
        }

        InfoRow {
            label: I18n.tr("Storage")
            value: sandbox.running ? I18n.tr("%1 MB used by this session", Math.floor(sandbox.overlayBytes / 1048576)) : I18n.tr("a new overlay for each session; nothing kept")
        }

        InfoRow {
            label: I18n.tr("Base image")
            value: sandbox.basePresent ? sandbox.basePath : I18n.tr("not installed yet")
        }
    }

    // The warning the brief asks for, word for word, always visible: it is
    // what makes a disposable sandbox different from a VM you keep.
    Rectangle {
        Layout.fillWidth: true
        implicitHeight: warn.implicitHeight + Config.padding * 2
        radius: Config.radiusLarge
        color: Qt.alpha(Config.errorColor, 0.12)
        border.width: 1
        border.color: Qt.alpha(Config.errorColor, 0.4)

        RowLayout {
            anchors.fill: parent
            anchors.margins: Config.padding
            spacing: Config.spacing * 1.5

            Text {
                text: "\u{f0e7}"
                color: Config.errorColor
                font.family: Config.font
                font.pixelSize: Config.fontSizeIcon
                Layout.alignment: Qt.AlignTop
            }

            Text {
                id: warn

                Layout.fillWidth: true
                text: sandbox.warning
                color: Config.textColor
                font.family: Config.font
                font.pixelSize: Config.fontSizeNormal
                wrapMode: Text.WordWrap
            }
        }
    }

    SettingsGroup {
        title: I18n.tr("Session")

        // Not running: start. Running: end, but only after a confirmation.
        SettingRow {
            label: sandbox.running ? I18n.tr("Sandbox running") : I18n.tr("Sandbox stopped")
            description: {
                if (sandbox.busy)
                    return sandbox.message;
                if (sandbox.failed)
                    return sandbox.message;
                if (sandbox.running)
                    return I18n.tr("Everything in the guest is destroyed when you end the session.");
                if (!sandbox.basePresent)
                    return I18n.tr("No base image yet. Put a qcow2 at %1, or run: orvix sandbox install-base <url>", sandbox.basePath);
                return I18n.tr("Starts a fresh desktop from the base image, with a new overlay.");
            }
            enabled: !sandbox.busy

            ActionButton {
                visible: !sandbox.running
                icon: "\u{f04b}"
                text: I18n.tr("Start Sandbox")
                baseColor: sandbox.basePresent ? Config.accentColor : Config.surface1Color
                enabled: !sandbox.busy && sandbox.basePresent
                onClicked: sandbox.start()
            }

            ActionButton {
                visible: sandbox.running
                icon: "\u{f04d}"
                text: I18n.tr("End Session")
                baseColor: Config.errorColor
                enabled: !sandbox.busy
                onClicked: page.confirming = true
            }
        }

        // The confirmation, inline and unavoidable while it is open
        SettingRow {
            visible: page.confirming
            label: I18n.tr("Destroy this session?")
            description: I18n.tr("The virtual machine is shut down and its disk overlay deleted. Every file, installed application and setting from this session is gone, permanently.")

            ActionButton {
                icon: "\u{f0e7}"
                text: I18n.tr("End Session & Destroy Everything")
                baseColor: Config.errorColor
                onClicked: {
                    page.confirming = false;
                    sandbox.stop();
                }
            }

            ActionButton {
                icon: "\u{f00d}"
                text: I18n.tr("Cancel")
                baseColor: Config.surface1Color
                onClicked: page.confirming = false
            }
        }
    }

    SettingsGroup {
        title: I18n.tr("Isolation")

        InfoRow {
            label: I18n.tr("Base image")
            value: I18n.tr("Read-only. Every session is a new copy-on-write overlay on it; ending a session never changes the base.")
        }

        InfoRow {
            label: I18n.tr("Your home folder")
            value: I18n.tr("Not shared with the guest. No file, clipboard or folder is passed through in either direction.")
        }

        InfoRow {
            label: I18n.tr("Network")
            value: I18n.tr("Outbound only, through QEMU's user networking. Nothing on the host is reachable from the guest.")
        }

        InfoRow {
            label: I18n.tr("Leftover sessions")
            value: I18n.tr("A session killed by a crash or a reboot is removed the next time the shell starts.")
        }
    }
}
