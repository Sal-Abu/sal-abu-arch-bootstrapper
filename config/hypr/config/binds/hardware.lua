-- ~/.config/hypr/config/binds/hardware.lua
-- Volume, brightness, media and lid binds.
--
-- `locked = true` keeps a bind working on the lock screen.
-- `repeating = true` repeats it while the key is held down.
--
-- The F-key binds are for a laptop keyboard with Fn-lock on. The XF86 binds
-- do the same thing for keyboards that send real media keys.

local v = require("config.variables")

local volMute  = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
local volDown  = "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"
local volUp    = "wpctl set-volume -l 1 @DEFAULT_AUDIO_SINK@ 5%+" -- -l 1 caps it at 100%
local micMute  = "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle"
local briDown  = "brightnessctl -e4 -n2 set 5%-"                  -- -e4: perceptual curve, -n2: never fully off
local briUp    = "brightnessctl -e4 -n2 set 5%+"

-- F-row
hl.bind("F1", hl.dsp.exec_cmd(volMute), { locked = true, repeating = false })
hl.bind("F2", hl.dsp.exec_cmd(volDown), { locked = true, repeating = true })
hl.bind("F3", hl.dsp.exec_cmd(volUp),   { locked = true, repeating = true })
hl.bind("F4", hl.dsp.exec_cmd(micMute), { locked = true, repeating = false })
hl.bind("F5", hl.dsp.exec_cmd(briDown), { locked = true, repeating = true })
hl.bind("F6", hl.dsp.exec_cmd(briUp),   { locked = true, repeating = true })
hl.bind("F9", hl.dsp.exec_cmd(v.clipboard))
hl.bind(v.mainMod .. " + SHIFT + ESCAPE", hl.dsp.exec_cmd(volMute), { locked = true, repeating = false })

-- Media keys (XF86)
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd(volMute), { locked = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd(volDown), { locked = true, repeating = true })
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd(volUp),   { locked = true, repeating = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd(micMute), { locked = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd(briDown), { locked = true, repeating = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd(briUp),   { locked = true, repeating = true })

-- Media players (any MPRIS player: Strawberry, VLC, browsers). Needs playerctl.
hl.bind("XF86AudioPlay",  hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPause", hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioNext",  hl.dsp.exec_cmd("playerctl next"),       { locked = true })
hl.bind("XF86AudioPrev",  hl.dsp.exec_cmd("playerctl previous"),   { locked = true })

-- Lid: closing it switches to power-saver and locks, opening it switches back to balanced.
hl.bind("switch:on:Lid Switch",  hl.dsp.exec_cmd("powerprofilesctl set power-saver && " .. v.lock), { locked = true })
hl.bind("switch:off:Lid Switch", hl.dsp.exec_cmd("powerprofilesctl set balanced"),                  { locked = true })
