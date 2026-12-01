pragma Singleton
pragma ComponentBehavior: Bound

// BrowserSpeedup: the live state of the background browser, shared by the
// plugin's own files.
//
// service.qml owns the work (it runs the script, on a timer); this only
// holds what it found, so BarWidget.qml and config/Settings.qml can read it.
// Before this existed both of those referred to a `BrowserSpeedup` that was
// never declared — a ReferenceError on every load, and a settings page that
// was blank below its first row.
//
// Every value is written by service.qml. Nothing here starts or stops
// anything: a singleton has no way to know whether the service is loaded.
QtObject {
    // "running", "stopped" or "" until the first read
    property string state: ""
    // The browser being kept warm, from `status`
    property string browser: ""
    property int windows: 0
    property bool available: true
    // Why it isn't running when it should be (no supported browser)
    property string note: ""

    readonly property bool running: state === "running"
}
