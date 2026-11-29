// Path helpers for Orvix Files. The window that uses them follows Pinax
// (Tacit, modules/ii/files, GPL-3.0): https://github.com/tacit-os/tacit

function toFileUrl(path) {
    const parts = String(path).split("/");
    return "file://" + parts.map(function (part) {
        return encodeURIComponent(part);
    }).join("/");
}

// A model URL and a local path name the same folder. FolderListModel
// reports file:///... while the window stores /...
function samePath(urlValue, path) {
    let text = String(urlValue || "");
    const marker = "file://";
    const at = text.indexOf(marker);
    if (at >= 0)
        text = decodeURIComponent(text.slice(at + marker.length));
    if (text.length > 1 && text.charAt(text.length - 1) === "/")
        text = text.slice(0, -1);
    let want = String(path || "");
    if (want.length > 1 && want.charAt(want.length - 1) === "/")
        want = want.slice(0, -1);
    return text === want;
}

function parentPath(path) {
    if (!path || path === "/")
        return "/";
    const cut = String(path).replace(/\/+$/, "");
    const i = cut.lastIndexOf("/");
    if (i <= 0)
        return "/";
    return cut.slice(0, i);
}

function baseName(path) {
    const cut = String(path).replace(/\/+$/, "");
    const i = cut.lastIndexOf("/");
    return i < 0 ? cut : cut.slice(i + 1);
}

function formatSize(bytes) {
    const n = Number(bytes);
    if (!isFinite(n) || n < 0)
        return "";
    if (n < 1024)
        return n + " B";
    const units = ["KB", "MB", "GB", "TB"];
    let v = n / 1024;
    let u = 0;
    while (v >= 1024 && u < units.length - 1) {
        v /= 1024;
        u++;
    }
    return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + " " + units[u];
}

function glyphFor(name, isDir) {
    if (isDir)
        return "\uf07b";
    const dot = String(name).lastIndexOf(".");
    const ext = dot < 0 ? "" : String(name).slice(dot + 1).toLowerCase();
    if (["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "avif"].indexOf(ext) >= 0)
        return "\uf1c5";
    if (["mp4", "mkv", "webm", "mov", "avi"].indexOf(ext) >= 0)
        return "\uf03d";
    if (["mp3", "flac", "wav", "ogg", "m4a"].indexOf(ext) >= 0)
        return "\uf001";
    if (["zip", "tar", "gz", "xz", "7z", "rar", "zst"].indexOf(ext) >= 0)
        return "\uf1c6";
    if (["pdf", "txt", "md", "json", "qml", "js", "py", "rs", "c", "h", "cpp"].indexOf(ext) >= 0)
        return "\uf15c";
    return "\uf15b";
}

function hex(color) {
    function b(channel) {
        const n = Math.round(Math.max(0, Math.min(1, channel)) * 255);
        return n.toString(16).padStart(2, "0");
    }
    return "#" + b(color.r) + b(color.g) + b(color.b);
}

function readJsonFile(path) {
    try {
        const xhr = new XMLHttpRequest();
        xhr.open("GET", toFileUrl(path), false);
        xhr.send();
        if (!xhr.responseText)
            return null;
        return JSON.parse(xhr.responseText);
    } catch (e) {
        return null;
    }
}
