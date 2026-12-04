-- ~/.config/hypr/config/rules/windows.lua
-- General window rules. App-to-workspace rules are in rules/workspaces.lua.

-- Ignore apps asking to be maximised. In a tiling layout this stops windows
-- from covering the whole screen on their own.
hl.window_rule({
    name  = "suppress-maximize-events",
    match = { class = ".*" },
    suppress_event = "maximize",
})

-- Slight transparency on the scratchpad (SUPER+SHIFT+N)
hl.window_rule({
    name  = "Floating Special Workspace",
    match = { workspace = "special:special" },
    opacity = "0.9",
})

-- Stop invisible XWayland helper windows (shown during drag-and-drop) from
-- taking focus.
hl.window_rule({
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },
    no_focus = true,
})
