import QtQuick
import QtQml
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import "logic.js" as Logic

Item {
    id: root

    property var shell: null

    property bool open: false
    onOpenChanged: Hyprland.dispatch('hl.dsp.submap("' + (open ? "alttab" : "reset") + '")')
    property var groups: []
    property var flat: []
    property int selected: 0

    property bool highlight: false
    property int fadeOpacity: 80
    property int fadeDuration: 250

    Highlight {
        id: highlighter
        service: root
        enabled: root.highlight
        fadeOpacity: root.fadeOpacity
        fadeDuration: root.fadeDuration
    }

    readonly property alias icons: iconResolver

    IconResolver {
        id: iconResolver
    }

    // Window previews: tile height for the current opening (shrunk so the row
    // fits the focused monitor) and Hyprland address -> Wayland toplevel handle
    // for the screencopy source.
    readonly property int maxThumbHeight: 150
    property int thumbHeight: maxThumbHeight
    property var toplevelByAddr: ({})
    property bool previews: false
    property var modules: Logic.defaultModules()

    FileView {
        id: configFile
        path: Quickshell.env("HOME") + "/.config/omarchy/alttab.json"
        watchChanges: true
        atomicWrites: true
        printErrors: false
        onLoaded: {
            root.configWritable = Logic.isConfigObject(text());
            root.applyConfig(Logic.parseConfig(text()));
        }
        onFileChanged: reload()
        onLoadFailed: error => {
            root.configWritable = error === FileViewError.FileNotFound;
            root.applyConfig(Logic.parseConfig(""));
        }
    }

    // False while alttab.json holds something other than a JSON object: saving would destroy the user's edits.
    property bool configWritable: false
    property bool configLoaded: false

    // Optional modules, each loaded only when enabled in alttab.json. A module
    // may define refresh(flat), called when the overlay opens, and expose
    // badges (address -> true), drawn as a dot on those windows.
    Instantiator {
        id: moduleLoaders
        model: Logic.moduleList()
        delegate: Loader {
            required property var modelData
            active: !!root.modules[modelData.id]
            source: Qt.resolvedUrl("modules/" + modelData.file)
        }
    }

    function refreshModules(flat) {
        for (let i = 0; i < moduleLoaders.count; i++) {
            const m = moduleLoaders.objectAt(i).item;
            if (m && typeof m.refresh === "function") m.refresh(flat);
        }
    }

    function hasBadge(addr) {
        for (let i = 0; i < moduleLoaders.count; i++) {
            const loader = moduleLoaders.objectAt(i);
            const m = loader ? loader.item : null;
            if (m && m.badges && m.badges[addr]) return true;
        }
        return false;
    }

    function fitThumbs(flat, groupCount) {
        const mon = Hyprland.focusedMonitor;
        const availW = mon ? mon.width / (mon.scale || 1) * 0.92 : 1800;
        root.thumbHeight = root.previews
            ? Logic.fitThumbHeight(flat, groupCount, root.maxThumbHeight, availW)
            : 64;
        if (root.previews) root.refreshToplevels();
    }

    function applyConfig(config) {
        const first = !root.configLoaded;
        root.configLoaded = true;
        root.setBindings(config.bindings);
        if (first) root.checkBinds();
        root.previews = config.previews;
        root.highlight = config.highlight;
        root.fadeOpacity = config.fadeOpacity;
        root.fadeDuration = config.fadeDuration;
        root.modules = config.modules;
    }

    // Write one key to alttab.json, keeping the others.
    function saveConfig(key, value) {
        if (!root.configWritable) return;
        const raw = String(configFile.text() || "").trim();
        let data = {};
        try { data = raw ? JSON.parse(raw) : {}; } catch (e) { return; }
        if (!data || typeof data !== "object" || Array.isArray(data)) return;
        data[key] = value;
        configFile.setText(JSON.stringify(data, null, 2) + "\n");
    }

    // Switch between previews and icons, persisted to alttab.json.
    function togglePreviews() {
        root.previews = !root.previews;
        saveConfig("previews", root.previews);
        if (root.previews) Hyprland.refreshToplevels();
        root.fitThumbs(root.flat, root.groups.length);
    }

    function toggleHighlight() {
        root.highlight = !root.highlight;
        saveConfig("highlight", root.highlight);
    }

    // Close the selected window and drop it from the list; the overlay stays open.
    function closeSelected() {
        const entry = flat[selected];
        if (!entry || !Logic.isWindowAddr(entry.addr)) return;
        Hyprland.dispatch('hl.dsp.window.close({ window = "address:' + entry.addr + '" })');
        highlighter.windowClosed(entry.addr);
        const groups = Logic.removeEntry(root.groups, entry.addr);
        const remaining = Logic.flatten(groups);
        if (!remaining.length) {
            root.close(false);
            return;
        }
        root.fitThumbs(remaining, groups.length);
        root.selected = Math.min(root.selected, remaining.length - 1);
        root.groups = groups;
        root.flat = remaining;
    }

    function refreshToplevels() {
        const map = {};
        for (const t of Hyprland.toplevels.values)
            if (t && t.wayland) map[String(t.address).replace(/^0x/, "")] = t.wayland;
        toplevelByAddr = map;
    }

    // Keyboard state observed by the overlay. The initial ALT press predates
    // the surface, so modifier state is only known from received events.
    property var heldKeys: ({})
    property bool sawKeyEvent: false
    property bool modsHeld: false

    // Modifier press/release keycodes are not symmetric under some xkb options
    // (shift:both_capslock_cancel releases Shift as CapsLock); modsHeld covers them.
    function isModifierKey(key) {
        return key === Qt.Key_Shift || key === Qt.Key_Control || key === Qt.Key_Alt
            || key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R
            || key === Qt.Key_CapsLock || key === Qt.Key_AltGr;
    }

    function heldEmpty() {
        for (const k in heldKeys) return false;
        return true;
    }

    function next() { if (flat.length) selected = (selected + 1) % flat.length }
    function prev() { if (flat.length) selected = (selected + flat.length - 1) % flat.length }

    property bool pendingReverseOpen: false
    property int pendingSteps: 0

    function requestOpen(reverse) {
        if (clientsProc.running) {
            root.pendingSteps += reverse ? -1 : 1;
            return;
        }
        if (focusTimer.running) {
            focusTimer.stop();
            root.focusPending();
        }
        root.pendingReverseOpen = !!reverse;
        root.pendingSteps = 0;
        highlighter.beforeOpen();
        if (root.previews) Hyprland.refreshToplevels();
        clientsProc.running = true;
    }

    // doFocus=false: Escape semantics — close without focusing.
    function close(doFocus) {
        if (!open) return;
        const entry = (doFocus && flat.length) ? flat[selected] : null;
        open = false;
        const back = entry ? null : highlighter.returnTarget();
        if (!entry && !back) return;
        pendingAddr = entry ? entry.addr : back.addr;
        pendingGroupIdx = entry ? entry.groupIdx : 0;
        pendingWs = back ? back.ws : -1;
        focusTimer.start();
    }

    property string pendingAddr: ""
    property int pendingGroupIdx: 0
    property int pendingWs: -1

    // Dispatch after the overlay surface is gone: tearing down the exclusive
    // keyboard grab makes Hyprland restore focus to the previously active
    // window, which re-raises its group tab and undoes a same-group switch.
    // hl.dsp.focus silently ignores hidden group tabs (Hyprland ≥0.56), so
    // switch the group's active tab first. Two dispatches: the payload is
    // evaluated as a single Lua expression. Focus does not raise floating windows.
    Timer {
        id: focusTimer
        interval: 100
        onTriggered: root.focusPending()
    }

    function focusPending() {
        if (!root.pendingAddr) {
            if (root.pendingWs > 0)
                Hyprland.dispatch('hl.dsp.focus({ workspace = "' + root.pendingWs + '" })');
            return;
        }
        if (!Logic.isWindowAddr(root.pendingAddr)) return;
        if (root.pendingGroupIdx)
            Hyprland.dispatch('hl.dsp.group.active({ window = "address:' + root.pendingAddr + '", index = ' + root.pendingGroupIdx + ' })');
        Hyprland.dispatch('hl.dsp.focus({ window = "address:' + root.pendingAddr + '" })');
        Hyprland.dispatch('hl.dsp.window.bring_to_top()');
    }

    // One shortcut serves ALT+Tab and SUPER+Tab. While the overlay is open the
    // exclusive keyboard grab keeps the compositor bind from refiring, but stay
    // defensive in case an event slips through before the grant.
    GlobalShortcut {
        appid: "omarchy-alttab"
        name: "next"
        onPressed: {
            if (root.open) {
                // The compositor bind refired: the modifier is necessarily held.
                root.sawKeyEvent = true;
                root.modsHeld = true;
                root.next();
            } else {
                root.requestOpen();
            }
        }
    }

    // Mirrors "next" for the reverse direction (e.g. ALT+SHIFT+TAB); a cold
    // press opens the overlay on the last window of the list.
    GlobalShortcut {
        appid: "omarchy-alttab"
        name: "prev"
        onPressed: {
            if (root.open) {
                root.sawKeyEvent = true;
                root.modsHeld = true;
                root.prev();
            } else {
                root.requestOpen(true);
            }
        }
    }

    // The keybindings come from alttab-bindings.lua, included by the user's Hyprland config; the plugin never binds or unbinds.
    property var bindings: null
    property bool bindSetupNoticed: false
    property bool bindStartupDone: false

    readonly property string bindingsFile: {
        const url = Qt.resolvedUrl("alttab-bindings.lua").toString();
        return url.indexOf("file://") === 0 ? decodeURIComponent(url.substring(7)) : "";
    }

    function checkBinds() {
        if (!root.bindStartupDone || !root.configLoaded || root.bindings === false || root.bindSetupNoticed) return;
        if (!bindsCheck.running) bindsCheck.running = true;
        else bindsRecheck.restart();
    }

    function setBindings(value) {
        if (value === root.bindings) return;
        root.bindings = value;
        root.checkBinds();
    }

    function noticeBindSetup() {
        if (root.bindSetupNoticed || root.bindings === false) return;
        root.bindSetupNoticed = true;
        const line = Logic.includeLine(root.bindingsFile, Quickshell.env("HOME"));
        const args = line
            ? ["-A", "copy=Copy include line", "-A", "readme=Open README", "hyprland-alttab",
               "The Alt-Tab keybindings are not set up. Add the copied line at the end of "
               + "~/.config/hypr/hyprland.lua, then reload Hyprland."]
            : ["-A", "readme=Open README", "hyprland-alttab",
               "The Alt-Tab keybindings are not set up. See the README."];
        Quickshell.execDetached(["sh", "-c",
            'line=$1; shift; action=$(notify-send -u critical "$@"); ' +
            'case "$action" in ' +
            'copy) printf "%s\\n" "$line" | wl-copy ;; ' +
            'readme) xdg-open "https://github.com/c4software/hyprland-alttab/blob/main/omarchy-plugin/README.md#keybindings" ;; ' +
            'esac',
            "sh", line].concat(args));
    }

    // Leaves the shell's notification service time to start before the first check.
    Timer {
        interval: 3000
        running: true
        onTriggered: {
            root.bindStartupDone = true;
            root.checkBinds();
        }
    }

    Timer {
        id: bindsRecheck
        interval: 500
        onTriggered: root.checkBinds()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "configreloaded") bindsRecheck.restart();
        }
    }

    Process {
        id: bindsCheck
        command: ["hyprctl", "-j", "binds"]
        stdout: StdioCollector {
            onStreamFinished: {
                let binds = [];
                try { binds = JSON.parse(text); } catch (e) { return; }
                if (!Logic.ownBindsPresent(binds)) root.noticeBindSetup();
            }
        }
    }

    Process {
        id: clientsProc
        command: ["hyprctl", "-j", "clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                let clients = [];
                try { clients = JSON.parse(text); } catch (e) {}
                if (!Array.isArray(clients)) {
                    highlighter.openCancelled();
                    return;
                }
                const activeWs = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : -1;
                const groups = Logic.groupClients(clients, activeWs);
                const flat = Logic.flatten(groups);
                if (!flat.length) {
                    highlighter.openCancelled();
                    return;
                }
                iconResolver.readAgentPrograms(clients);
                root.fitThumbs(flat, groups.length);
                root.refreshModules(flat);
                root.groups = groups;
                root.flat = flat;
                const start = root.pendingReverseOpen ? flat.length - 1 : Logic.initialSelection(flat);
                root.selected = ((start + root.pendingSteps) % flat.length + flat.length) % flat.length;
                root.pendingReverseOpen = false;
                root.pendingSteps = 0;
                root.heldKeys = {};
                root.sawKeyEvent = false;
                root.modsHeld = false;
                const origin = clients.find(c => c.focusHistoryID === 0 && c.workspace && c.workspace.id === activeWs);
                highlighter.opened(origin ? origin.address : "", activeWs,
                    Hyprland.focusedMonitor ? Hyprland.focusedMonitor.id : -1);
                root.open = true;
            }
        }
    }

    // The plugin can be disabled or reloaded mid-switch: leave the alttab submap and drop pending focus.
    Component.onDestruction: {
        focusTimer.stop();
        if (root.open) Hyprland.dispatch('hl.dsp.submap("reset")');
    }

    LazyLoader {
        active: root.open

        Overlay {
            service: root
        }
    }
}
