// Pure logic shared by shell.qml — no Quickshell imports so it stays testable.
.pragma library

// Optional modules (modules/<file>) and whether they load by default.
function moduleList() {
    return [
        { id: "notificationBadges", file: "NotificationBadges.qml", enabled: true },
    ];
}

function defaultModules() {
    const m = {};
    for (const mod of moduleList()) m[mod.id] = mod.enabled;
    return m;
}

// Whether alttab.json text is empty or a JSON object, i.e. safe to rewrite key by key.
function isConfigObject(text) {
    if (!String(text || "").trim()) return true;
    try {
        const data = JSON.parse(text);
        return !!data && typeof data === "object" && !Array.isArray(data);
    } catch (e) {
        return false;
    }
}

// Parse ~/.config/omarchy/alttab.json; missing or invalid keys keep defaults.
function parseConfig(text) {
    const config = { previews: false, highlight: false, bindings: null, fadeOpacity: 80, fadeDuration: 250, modules: defaultModules() };
    let data = null;
    try { data = JSON.parse(text); } catch (e) { return config; }
    if (data && typeof data.previews === "boolean") config.previews = data.previews;
    if (data && data.bindings === false) config.bindings = false;
    if (data && typeof data.highlight === "boolean") config.highlight = data.highlight;
    if (data && typeof data.fadeOpacity === "number" && isFinite(data.fadeOpacity))
        config.fadeOpacity = Math.max(10, Math.min(100, Math.round(data.fadeOpacity)));
    if (data && typeof data.fadeDuration === "number" && isFinite(data.fadeDuration))
        config.fadeDuration = Math.max(0, Math.min(2000, Math.round(data.fadeDuration)));
    if (data && data.modules && typeof data.modules === "object")
        for (const id in config.modules)
            if (typeof data.modules[id] === "boolean") config.modules[id] = data.modules[id];
    return config;
}

// Whether `hyprctl -j binds` holds the switcher binds set by alttab-bindings.lua.
function ownBindsPresent(binds) {
    return Array.isArray(binds) && binds.some(b => b && String(b.key).toUpperCase() === "TAB"
        && String(b.description || "").indexOf("Alt-Tab switcher") === 0);
}

// Whether a name set by a window (class, program) is a plain icon theme name, never a path or URL.
function isThemeIconName(name) {
    const text = String(name || "");
    return /^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$/.test(text) && text.indexOf("..") < 0;
}

// An icon theme name from a desktop entry (Wine's may hold spaces): never a path, URL or scheme.
function isDesktopIconName(name) {
    const text = String(name || "");
    return text.length > 0 && text.length <= 255 && !/[\/:\x00-\x1f\x7f-\x9f]/.test(text)
        && text.indexOf("..") < 0;
}

// Hyprland window address, the only shape interpolated into dispatched Lua.
function isWindowAddr(addr) {
    return /^0x[0-9a-fA-F]+$/.test(String(addr));
}

// An absolute icon path from a desktop entry that is safe to hand to the image loader.
function isSafeIconPath(path) {
    const text = String(path || "");
    if (text.length > 1024 || text[0] !== "/" || /[\x00-\x1f\x7f-\x9f]/.test(text)) return false;
    if (text.split("/").slice(1).some(seg => seg === "" || seg === "." || seg === "..")) return false;
    return !/^\/(proc|sys|dev|run|var\/run)(\/|$)/.test(text);
}

// Lua double-quoted literal for any string.
function luaString(text) {
    let out = '"';
    for (const ch of String(text)) {
        const code = ch.charCodeAt(0);
        if (ch === "\\" || ch === '"') out += "\\" + ch;
        else if (code < 32 || code === 127) out += "\\" + String(code).padStart(3, "0");
        else out += ch;
    }
    return out + '"';
}

// The line that includes alttab-bindings.lua from the Hyprland config; pcall keeps a removed plugin from breaking it.
function includeLine(file, home) {
    if (!file) return "";
    const underHome = !!home && file.indexOf(home + "/") === 0;
    return "pcall(dofile, " + (underHome ? 'os.getenv("HOME") .. ' + luaString(file.substring(home.length))
        : luaString(file)) + ")";
}

// Workspace names are free-form. Plugins that give every monitor its own set
// (per-monitor-workspaces, for one) name them "<monitor description>:<slot>",
// e.g. "LG Electronics LG ULTRAFINE 508NTHMJJ505:2" — a group header several
// times wider than the windows under it. Keep the trailing slot for those.
// Omarchy numbers workspaces in blocks of ten per monitor (11-20, 31-40…) and
// shows the slot 1-10, as its bar does. Other names are returned unchanged.
function shortWorkspaceName(name) {
    const text = String(name === null || name === undefined ? "" : name);
    if (text.indexOf("special:") === 0) return text;
    const match = text.match(/^.+:(\d+)$/);
    if (match) return match[1];
    if (/^\d+$/.test(text) && Number(text) > 0) return String((Number(text) - 1) % 10 + 1);
    return text;
}

// Group clients by workspace: active workspace first then ascending id;
// within a group the focused window (fhid == 0) first, then ascending fhid.
// Pinned windows and special workspaces excluded, empty titles replaced with "-".
// groupIdx: 1-based position in the client's Hyprland group, 0 if ungrouped.
// w/h: window size, used for the preview aspect ratio.
// pid: the window's process, to find the program a terminal window runs.
// Returns [{ name, entries: [{ cls, title, addr, pid, hidden, fhid, flatIdx, groupIdx, w, h }] }].
// Recency order of a focusHistoryID: never-focused windows (-1) come last.
function focusRank(fhid) {
    return typeof fhid === "number" && fhid >= 0 ? fhid : Number.MAX_SAFE_INTEGER;
}

function groupClients(clients, activeWsId) {
    const wsOrder = [];
    const wsMap = {};

    for (const c of clients) {
        if (!c || !c.workspace || c.pinned || String(c.workspace.name).indexOf("special:") === 0) continue;
        const wsId = c.workspace.id;
        if (!Object.prototype.hasOwnProperty.call(wsMap, wsId)) {
            wsOrder.push(wsId);
            wsMap[wsId] = { name: c.workspace.name, clients: [] };
        }
        wsMap[wsId].clients.push(c);
    }

    wsOrder.sort((a, b) => {
        const pa = a === activeWsId ? 0 : 1;
        const pb = b === activeWsId ? 0 : 1;
        return pa !== pb ? pa - pb : a - b;
    });

    let flatIdx = 0;
    const groups = [];
    for (const wsId of wsOrder) {
        const ws = wsMap[wsId];
        ws.clients.sort((a, b) => focusRank(a.focusHistoryID) - focusRank(b.focusHistoryID));
        groups.push({
            name: ws.name,
            entries: ws.clients.map(c => ({
                cls: String(c.class || ""),
                title: c.title || "-",
                addr: c.address,
                ws: c.workspace ? c.workspace.id : 0,
                mon: c.monitor,
                pid: c.pid,
                hidden: !!c.hidden,
                fhid: c.focusHistoryID,
                flatIdx: flatIdx++,
                groupIdx: c.grouped ? c.grouped.indexOf(c.address) + 1 : 0,
                w: c.size ? c.size[0] : 0,
                h: c.size ? c.size[1] : 0,
            })),
        });
    }
    return groups;
}

function baseName(path) {
    const text = String(path || "");
    return text.slice(text.lastIndexOf("/") + 1);
}

// Program a desktop entry starts in a terminal, or "": the command of a
// Terminal=true entry, or the program given to omarchy-launch-tui.
// entry: { command: [...], runInTerminal }.
function terminalProgram(entry) {
    const words = Array.from(entry.command || []);
    if (baseName(words[0]) === "omarchy-launch-tui") {
        const program = words.slice(1).find(w => w.indexOf("--") !== 0);
        return baseName(program);
    }
    return entry.runInTerminal ? baseName(words[0]) : "";
}

// The entry that runs program in a terminal, or null.
function programEntry(program, entries) {
    if (!program) return null;
    return entries.find(e => terminalProgram(e) === program) || null;
}

// Omarchy terminal apps give their window a class of their own: the entry
// that passes it as --app-id (only if no other entry shares it, as
// omarchy-tui-install's TUI.tile and TUI.float do), else for
// org.omarchy.<program> the entry that runs <program>. Returns null if none.
// entries: [{ execString, command, runInTerminal }].
function terminalAppEntry(cls, entries) {
    const flag = "--app-id=" + cls;
    const claiming = entries.filter(e => String(e.execString || "").split(/\s+/).indexOf(flag) >= 0);
    if (claiming.length === 1) return claiming[0];
    if (cls.indexOf("org.omarchy.") !== 0) return null;
    return programEntry(cls.slice("org.omarchy.".length), entries);
}

// Programs that run a script: the script names the program.
const INTERPRETER = /^(node|bun|deno|python[0-9.]*)$/;

// `ps -o ppid=,args=` output -> { parent pid: [child program, ...] }.
function childPrograms(psText) {
    const map = {};
    for (const line of String(psText || "").split("\n")) {
        const words = line.trim().split(/\s+/);
        if (words.length < 2 || !/^\d+$/.test(words[0])) continue;
        let program = baseName(words[1]);
        if (INTERPRETER.test(program)) {
            const script = words.slice(2).find(w => w.indexOf("-") !== 0);
            if (script) program = baseName(script).replace(/\.(m?js|cjs|py)$/, "");
        }
        (map[words[0]] = map[words[0]] || []).push(program);
    }
    return map;
}

// The one program a terminal window runs, or "" when it runs none or several
// (a terminal that serves several windows from one process).
function windowProgram(children, pid) {
    const programs = children[String(pid)] || [];
    for (const p of programs)
        if (p !== programs[0]) return "";
    return programs.length ? programs[0] : "";
}

// First entry of a list file such as ~/.config/xdg-terminals.list, without
// comments and the .desktop suffix.
function firstListEntry(text) {
    for (const line of String(text || "").split("\n")) {
        const entry = line.trim();
        if (entry && entry[0] !== "#") return entry.replace(/\.desktop$/, "");
    }
    return "";
}

function flatten(groups) {
    const flat = [];
    for (const g of groups)
        for (const e of g.entries)
            flat.push(e);
    return flat;
}

// Groups without the window at addr; empty groups dropped, flatIdx renumbered.
function removeEntry(groups, addr) {
    let flatIdx = 0;
    const out = [];
    for (const g of groups) {
        const entries = g.entries
            .filter(e => e.addr !== addr)
            .map(e => Object.assign({}, e, { flatIdx: flatIdx++ }));
        if (entries.length) out.push({ name: g.name, entries: entries });
    }
    return out;
}

// Second-most-recently-used window: smallest fhid > 0, fallback 0.
function initialSelection(flat) {
    let best = -1, bestFhid = Infinity;
    for (let i = 0; i < flat.length; i++) {
        if (flat[i].fhid > 0 && flat[i].fhid < bestFhid) {
            bestFhid = flat[i].fhid;
            best = i;
        }
    }
    return best >= 0 ? best : 0;
}

// Preview width for a window at the given thumbnail height, clamped so very
// wide or very tall windows keep a readable tile.
function tileWidth(entry, thumbH) {
    const aspect = entry.w > 0 && entry.h > 0 ? entry.w / entry.h : 16 / 10;
    return Math.round(Math.max(0.6, Math.min(2.4, aspect)) * thumbH);
}

// Largest thumbnail height (capped at maxH) whose row still fits availW.
function fitThumbHeight(flat, groupCount, maxH, availW) {
    const fixed = flat.length * (24 + 8) + groupCount * 25 + 40;
    let unit = 0;
    for (const e of flat) unit += tileWidth(e, 1000) / 1000;
    if (unit <= 0) return maxH;
    return Math.max(56, Math.min(maxH, Math.floor((availW - fixed) / unit)));
}
