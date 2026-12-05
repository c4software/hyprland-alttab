# hyprland-alttab — Omarchy shell plugin

Alt+Tab switcher in QML, hosted as a `service` plugin inside the
`omarchy-shell` (Quickshell) process: a single persistent process, no daemon,
no socket, no autostart to manage.

## Files

- `Service.qml` — entry point: state, settings, shortcuts, window list, open/close
- `Overlay.qml` — the overlay window: keyboard, tiles, hover
- `IconResolver.qml` — window icons (desktop entries, web apps, terminal apps, agents)
- `Highlight.qml` — on-screen highlight of the selection (`highlight` setting)
- `logic.js` — pure helpers (settings, grouping, matching)
- `modules/` — optional features

## Requirements

- Omarchy with the Quickshell shell (`omarchy-shell`)
- Hyprland ≥ 0.56 (Lua config)

## Installation

> The `manifest.json` lives at the repo root (required by `omarchy plugin add`),
> with `entryPoints` pointing to `omarchy-plugin/Service.qml`.

```sh
omarchy plugin add https://github.com/c4software/hyprland-alttab --enable
```

Then include the keybindings from your Hyprland config, once (see
[Keybindings](#keybindings)).

For local development, link a working copy instead:

```sh
ln -sfn ~/projets/hyprland-alttab ~/.config/omarchy/plugins/vbrosseau.alttab
omarchy plugin enable vbrosseau.alttab
```

Plugin code changes reload automatically
(`omarchy-shell shell reloadPlugins` to force).

## Keybindings

The keybindings live in [`alttab-bindings.lua`](alttab-bindings.lua): it
unbinds `ALT + TAB`, `SUPER + TAB`, `ALT + SHIFT + TAB` and
`SUPER + SHIFT + TAB` (Omarchy binds them to window cycling and next/previous
workspace; `hl.unbind` removes a combination from every submap), binds them to
the switcher, defines the `alttab` submap the overlay enters while open, and
adds a layer rule. The plugin never binds or unbinds anything itself: add this
line at the end of `~/.config/hypr/hyprland.lua`, then reload Hyprland:

```lua
pcall(dofile, os.getenv("HOME") .. "/.config/omarchy/plugins/vbrosseau.alttab/omarchy-plugin/alttab-bindings.lua")
```

While the `"Alt-Tab switcher"` binds are missing (at startup and after each
`configreloaded` event), the plugin shows a notification, once per session,
whose **Copy include line** button copies this line with the plugin's actual
path. `pcall` keeps the config valid once the plugin is removed: the file is
gone, nothing is unbound, and Omarchy's binds come back at the next reload. While the plugin is
disabled but still installed, the binds stay and do nothing; remove the line
to get Omarchy's back.

## Manual test

```sh
hyprctl dispatch 'hl.dsp.global("omarchy-alttab:next")'   # opens the overlay
```

## Configuration

Optional `~/.config/omarchy/alttab.json`, picked up live:

```json
{ "previews": true, "modules": { "notificationBadges": false } }
```

- `previews` (default `false`): `true` shows window previews instead of app
  icons; `false` (or deleting the file) goes back to icons. Pressing `P`
  while the overlay is open toggles it and saves the choice to this file.
- `bindings` (unset by default): `false` turns off the setup notification,
  for those who bind `hl.dsp.global("omarchy-alttab:next")`
  and `hl.dsp.global("omarchy-alttab:prev")` themselves (also define the
  `alttab` submap with an `ESCAPE` exit, the overlay enters it while open).
- `highlight` (default `false`): while the overlay is open, the selected
  window gets an accent border, the other listed windows are faded, and the
  workspace shown follows the selection, all through Hyprland window rules
  and tags, without moving focus. Pressing `F` toggles it and saves the
  choice to this file. Only workspaces of the monitor the switcher opened on
  are followed; hidden group tabs show no highlight. If
  the shell dies mid-switch, the shown workspace is not restored.
- `fadeOpacity` (default `80`): opacity of the faded windows, in percent
  (10–100).
- `fadeDuration` (default `250`): duration of the fade, in milliseconds
  (0–2000, `0` disables the animation).
- `modules`: optional features living in [`modules/`](modules), each on or
  off by id; a disabled module is not loaded at all.
  - `notificationBadges` (default `true`): a red dot on windows whose app sent a
    notification since you last looked at it, read from omarchy-shell's
    notification files (on-screen toasts and history). The app name is
    matched against the window class like `omarchy-hyprland-focus-app` does.
    Browsers notify under their own name, so for them the site Chromium puts
    first in the body (`web.whatsapp.com`) is matched against web app windows
    (`chrome-web.whatsapp.com__-Default`); a regular tab gets no badge.

Omarchy only offers a settings UI (manifest `schema`) to bar widgets, so a
`service` plugin like this one keeps its options in its own file.

## Behavior

- ALT+Tab / SUPER+Tab: opens the overlay, pressing again advances the selection.
- Tab/Right → next, Shift+Tab/Left → previous, Enter → activate,
  Escape → close without focusing, releasing ALT/SUPER → activate,
  P → toggle window previews / app icons, F → toggle the window highlight,
  Q → close the selected window.
- ALT/SUPER+Shift+Tab: opens the overlay on the last window of the list,
  pressing again steps backward.
- The overlay stays open as long as ALT or SUPER is physically held
  (checked via `hl.is_key_down` when no keyboard event reaches the
  overlay — the case of Tab released before the keyboard is acquired).
- Mouse: hover selects (once the pointer moves), click activates. Releasing
  ALT/SUPER always focuses the selection, wherever the pointer is.
- Each window shows a still preview (one screencopy frame per opening, never
  streamed), sized to its aspect ratio and shrunk to fit the monitor; the app
  icon is shown instead when capture is unavailable or previews are disabled.
- Windows grouped by workspace (active first), sorted by recency
  (focusHistoryID), pinned windows and special workspaces (`special:*`,
  scratchpad, Quake console) excluded.
- Colors: the shell's `Color` singleton (`qs.Commons`) — follows the Omarchy
  theme automatically.
