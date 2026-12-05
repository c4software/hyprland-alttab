import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "notifications.js" as Notifications

// Unread-notification badges, read from the files omarchy-shell's notification
// service keeps (live.json for on-screen toasts, history.json). Loaded only when enabled.
Item {
    id: module

    // Address -> true for the windows to badge, recomputed by refresh().
    property var badges: ({})

    readonly property string stateDir: Quickshell.env("HOME") ? Quickshell.env("HOME") + "/.local/state/omarchy/notifications" : ""
    readonly property real since: Date.now()
    property var lastSeen: Object.create(null)
    property string liveText: ""
    property string historyText: ""
    property string activeClass: ""
    property bool activeClassKnown: false
    property var pendingFlat: []

    // A class counts as seen both when it gains and when it loses focus.
    function markSeen(cls) {
        if (cls) lastSeen[cls.toLowerCase()] = Date.now();
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "activewindow") return;
            const data = String(event.data);
            const comma = data.indexOf(",");
            module.markSeen(module.activeClass);
            module.activeClass = comma >= 0 ? data.slice(0, comma) : data;
            module.activeClassKnown = true;
            module.markSeen(module.activeClass);
        }
    }

    // Reread on each opening; badges follow whichever file loads last.
    function refresh(flat) {
        if (!activeClassKnown) {
            const focused = flat.find(e => e.fhid === 0);
            if (focused) activeClass = focused.cls;
            activeClassKnown = true;
        }
        markSeen(activeClass);
        pendingFlat = flat;
        liveFile.reload();
        historyFile.reload();
    }

    function recompute() {
        module.badges = Notifications.unreadAddrs(
            Notifications.parseNotifications([module.liveText, module.historyText]),
            module.pendingFlat, module.lastSeen, module.since);
    }

    FileView {
        id: liveFile
        path: module.stateDir ? module.stateDir + "/live.json" : ""
        printErrors: false
        onLoaded: {
            module.liveText = text();
            module.recompute();
        }
        onLoadFailed: {
            module.liveText = "";
            module.recompute();
        }
    }

    FileView {
        id: historyFile
        path: module.stateDir ? module.stateDir + "/history.json" : ""
        printErrors: false
        onLoaded: {
            module.historyText = text();
            module.recompute();
        }
        onLoadFailed: {
            module.historyText = "";
            module.recompute();
        }
    }
}
