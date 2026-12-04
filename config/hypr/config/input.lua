-- ~/.config/hypr/config/input.lua
-- Keyboard, touchpad and per-device pointer settings.
-- List device names with: hyprctl devices

hl.config({
    input = {
        kb_layout  = "us",
        kb_variant = "",
        kb_model   = "",
        kb_options = "caps:escape", -- Caps Lock acts as Escape
        kb_rules   = "",
        follow_mouse = 1,           -- keyboard focus follows the mouse pointer
        touchpad = {
            natural_scroll = false,
        },
    },
})

-- Per-device examples (names: hyprctl devices). Pointing stick: slower, flat, gentle scrolling
hl.device({
    name          = "tpps/2-synaptics-trackpoint",
    sensitivity   = -0.1,
    scroll_factor = 0.2,
    accel_profile = "flat",
})

-- USB receiver mouse: slightly faster, flat
hl.device({
    name          = "dell-computer-corp-dell-universal-receiver-mouse",
    sensitivity   = 0.1,
    accel_profile = "flat",
})
