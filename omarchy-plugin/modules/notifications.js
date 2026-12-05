// Pure logic of the notification badges — no Quickshell imports so it stays testable.
.pragma library

// Senders that never map to one window: Omarchy's own toasts and the notify-send CLI.
const IGNORED = ["omarchyaction", "notifysend"];

// Browsers notify under their own name; Chromium-based ones prefix the body
// with the site's origin, matched against the web app window instead.
const BROWSERS = ["googlechrome", "chromium", "firefox", "mozillafirefox", "bravebrowser",
    "braveorigin", "microsoftedge", "vivaldi", "zenbrowser", "helium"];

function normalize(s) {
    return String(s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
}

// Omarchy's notification focus rule: the class is the app name, ends in its
// words ("Telegram Desktop" → org.telegram.desktop) or its last label is the
// name (com.mitchellh.ghostty), or a web app host label is; four characters at least.
function appMatchesClass(app, cls) {
    const name = String(app || "").toLowerCase();
    const slug = normalize(name);
    if (slug.length < 4) return false;
    const lower = String(cls || "").toLowerCase();
    if (normalize(lower) === slug) return true;
    const dotted = "." + lower.replace(/[^a-z0-9]+/g, ".");
    const words = name.split(/[^a-z0-9]+/).filter(w => w);
    if (words.length > 1 && dotted.endsWith("." + words.join("."))) return true;
    if (dotted.endsWith("." + slug)) return true;
    if (lower.indexOf("chrome-") !== 0) return false;
    return lower.substring(7).split("__")[0].split(".").indexOf(slug) >= 0;
}

// Recency order of a focusHistoryID: never-focused windows (-1) come last.
function focusRank(fhid) {
    return typeof fhid === "number" && fhid >= 0 ? fhid : Number.MAX_SAFE_INTEGER;
}

// Larger files are skipped unparsed; Omarchy keeps at most a few hundred rows.
const MAX_FILE_CHARS = 4 * 1024 * 1024;

// Rows of the notification files (each a JSON array: timestamp in ms or ts in s,
// origin anchor kept in rawBody); unreadable files and rows are skipped.
function parseNotifications(texts) {
    const out = [];
    for (const text of texts || []) {
        const raw = String(text || "");
        if (!raw.trim() || raw.length > MAX_FILE_CHARS) continue;
        let parsed = null;
        try { parsed = JSON.parse(raw); } catch (e) { continue; }
        for (const n of Array.isArray(parsed) ? parsed : [parsed]) {
            if (!n || typeof n.app !== "string" || !n.app) continue;
            const timestamp = typeof n.timestamp === "number" && isFinite(n.timestamp) ? n.timestamp
                : typeof n.ts === "number" && isFinite(n.ts) ? n.ts * 1000 : null;
            if (timestamp === null) continue;
            const body = typeof n.rawBody === "string" && n.rawBody ? n.rawBody
                : typeof n.body === "string" ? n.body : "";
            out.push({ app: n.app, body: body, timestamp: timestamp });
        }
    }
    return out;
}

// Site host Chromium puts first in the body, as a link or as plain text.
function originHost(body) {
    const text = String(body || "");
    const link = /^\s*<a href="https?:\/\/([^\/"]+)/.exec(text);
    if (link) return link[1].toLowerCase();
    const first = text.split("\n\n")[0].trim();
    return /^[a-z0-9-]+(\.[a-z0-9-]+)+(:\d+)?$/i.test(first) ? first.toLowerCase() : "";
}

// Web app windows are named after their URL, e.g. chrome-web.whatsapp.com__-Default.
function hostMatchesClass(host, cls) {
    const h = normalize(host);
    return h.length >= 4 && normalize(cls).indexOf(h) >= 0;
}

// Address -> true for windows with a notification newer than the last time
// their class was looked at (lastSeen: lowercase class -> ms, since: default).
// Each notification badges the most recently used matching window.
function unreadAddrs(notifications, flat, lastSeen, since) {
    const unread = Object.create(null);
    for (const n of notifications) {
        const app = normalize(n.app);
        if (IGNORED.indexOf(app) >= 0) continue;
        const host = BROWSERS.indexOf(app) >= 0 ? originHost(n.body) : null;
        if (host === "") continue;
        let best = null;
        for (const e of flat) {
            if (host ? !hostMatchesClass(host, e.cls) : !appMatchesClass(n.app, e.cls)) continue;
            if (n.timestamp <= (lastSeen[String(e.cls).toLowerCase()] || since)) continue;
            if (!best || focusRank(e.fhid) < focusRank(best.fhid)) best = e;
        }
        if (best) unread[best.addr] = true;
    }
    return unread;
}
