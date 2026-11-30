pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.config
import qs.services

// The disposable sandbox, as the UI sees it: whether a session is running,
// where its overlay is, and the two actions (start, end).
//
// Every session is fresh: `start` always creates a new qcow2 overlay on the
// read-only base image, and `stop` shuts the guest down and deletes that
// overlay. The script is the only thing that touches the files; this service
// runs it and believes its JSON, including "not stopped" — a stop that
// failed must not read as success in the UI.
Item {
    id: root

    readonly property string script: (Quickshell.env("ORVIX_DIR") || (Quickshell.env("HOME") + "/.orvix")) + "/quickshell/.config/quickshell/scripts/sandbox.sh"

    // Latest `status` answer
    property bool running: false
    property string session: ""
    property int pid: 0
    property real overlayBytes: 0
    property string basePath: ""
    property bool basePresent: false
    property bool busy: false
    property string message: ""
    property bool failed: false

    // Seconds to wait for a graceful guest shutdown before killing it.
    // Changing it here is what `--timeout` takes on the command line.
    property int shutdownTimeout: Config.sandboxShutdownTimeout

    function refresh(): void {
        if (!statusProc.running)
            statusProc.running = true;
    }

    function start(): void {
        if (busy || running)
            return;
        busy = true;
        failed = false;
        message = I18n.tr("Starting a fresh session…");
        startProc.running = true;
    }

    function stop(): void {
        if (busy || !running)
            return;
        busy = true;
        failed = false;
        message = I18n.tr("Ending the session…");
        stopProc.command = ["bash", script, "stop", "--timeout", String(shutdownTimeout)];
        stopProc.running = true;
    }

    readonly property string warning: I18n.tr("Disposable Sandbox: All files, installed applications and changes will be permanently deleted when this session ends.")

    Process {
        id: statusProc
        command: ["bash", root.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const s = JSON.parse(text || "{}");
                    root.running = s.running === true;
                    root.session = s.session ?? "";
                    root.pid = Number(s.pid ?? 0);
                    root.overlayBytes = Number(s.overlay_bytes ?? 0);
                    root.basePath = s.base ?? "";
                    root.basePresent = s.base_present === true || s.running === true;
                } catch (e) {
                    root.running = false;
                }
            }
        }
    }

    Process {
        id: startProc
        command: ["bash", root.script, "start"]
        stdout: StdioCollector {
            onStreamFinished: root.message = text.trim()
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const t = text.trim();
                if (t !== "") {
                    root.failed = true;
                    root.message = t;
                }
            }
        }
        onExited: code => {
            root.busy = false;
            if (code !== 0)
                root.failed = true;
            root.refresh();
        }
    }

    Process {
        id: stopProc
        // Set in stop(); the default keeps the binding valid before the first
        // call
        command: ["bash", root.script, "status"]
        stdout: StdioCollector {
            onStreamFinished: root.message = text.trim()
        }
        stderr: StdioCollector {
            onStreamFinished: {
                const t = text.trim();
                if (t !== "") {
                    root.failed = true;
                    root.message = t;
                }
            }
        }
        onExited: code => {
            root.busy = false;
            if (code !== 0) {
                root.failed = true;
            } else {
                // Only now is the overlay really gone: the script exits
                // non-zero when it could not remove it
                root.message = I18n.tr("Session ended. All session storage was removed.");
            }
            root.refresh();
        }
    }

    // Orphans from a crash or a host reboot are removed when the shell comes
    // up, so a dead session never leaves gigabytes behind.
    Component.onCompleted: {
        refresh();
        cleanProc.running = true;
    }

    Process {
        id: cleanProc
        command: ["bash", root.script, "clean"]
    }
}
