-- ~/.config/hypr/config/monitor.lua
-- Display layout. List outputs with: hyprctl monitors all

-- Built-in laptop panel
hl.monitor({
    output   = "eDP-1",
    mode     = "1920x1200@60",
    position = "0x0",
    scale    = "1",
})

-- Fallback for any other display (external monitors, projectors): best
-- resolution, placed automatically next to the existing ones.
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "auto",
})
