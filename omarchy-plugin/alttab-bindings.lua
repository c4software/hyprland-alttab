-- hyprland-alttab — all of the plugin's bindings, replacing whatever holds these
-- chords, for an include from the Hyprland Lua config. Hyprland ≥ 0.56.

-- The "Alt-Tab switcher" description acts as a sentinel: the plugin checks
-- for it in `hyprctl binds` to detect that the binding is installed.
hl.unbind("ALT + TAB")
hl.bind("ALT + TAB", hl.dsp.global("omarchy-alttab:next"), { repeating = true, description = "Alt-Tab switcher" })

hl.unbind("SUPER + TAB")
hl.bind("SUPER + TAB", hl.dsp.global("omarchy-alttab:next"), { repeating = true, description = "Alt-Tab switcher" })

hl.unbind("ALT + SHIFT + TAB")
hl.bind("ALT + SHIFT + TAB", hl.dsp.global("omarchy-alttab:prev"), { repeating = true, description = "Alt-Tab switcher (reverse)" })

hl.unbind("SUPER + SHIFT + TAB")
hl.bind("SUPER + SHIFT + TAB", hl.dsp.global("omarchy-alttab:prev"), { repeating = true, description = "Alt-Tab switcher (reverse)" })

-- Entered while the overlay is open so compositor binds (e.g. SUPER + P) don't
-- swallow the overlay's keys. Escape stays a way out if the shell dies mid-switch.
hl.define_submap("alttab", function()
    hl.bind("ESCAPE", hl.dsp.submap("reset"), { non_consuming = true, ignore_mods = true, description = "Alt-Tab switcher (exit)" })
end)

hl.layer_rule({ match = { namespace = "omarchy-alttab" }, no_anim = true })
