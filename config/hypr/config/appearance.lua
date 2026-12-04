-- ~/.config/hypr/config/appearance.lua
-- Gaps, borders, tiling layout and decorations.
-- Border colours set here are overridden by the generated noctalia.lua.

hl.config({
    general = {
        gaps_in     = 5,  -- between windows
        gaps_out    = 20, -- between windows and screen edges
        border_size = 2,
        col = {
            active_border   = "rgba(d7c483ee)",
            inactive_border = "rgba(595959aa)",
        },
        resize_on_border = true, -- drag a border to resize
        allow_tearing    = false,
        layout           = "master",
    },

    -- Master layout: one large window on the left (70% wide), the rest
    -- stacked on the right. New windows become the master.
    master = {
        mfact             = 0.70,
        orientation       = "left",
        allow_small_split = false,
        new_status        = "master",
    },

    decoration = {
        rounding       = 10,
        rounding_power = 2,

        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        shadow = {
            enabled      = true,
            range        = 4,
            render_power = 3,
            color        = 0xee1a1a1a,
        },

        blur = {
            enabled  = true,
            size     = 3,
            passes   = 1,
            vibrancy = 0.1696,
        },
    },

    animations = {
        enabled = true, -- curves and speeds are in animations.lua
    },

    misc = {
        force_default_wallpaper = 0,    -- no anime-girl fallback wallpaper
        disable_hyprland_logo   = true,
    },
})
