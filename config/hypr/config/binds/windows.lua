-- ~/.config/hypr/config/binds/windows.lua
-- Window and workspace management.

local v = require("config.variables")
local mainMod = v.mainMod

-- Windows
hl.bind(mainMod .. " + Q", hl.dsp.window.close())
hl.bind(mainMod .. " + H", hl.dsp.layout("swapwithmaster"))             -- swap focused window with master
hl.bind(mainMod .. " + SHIFT + W", hl.dsp.window.float({ action = "toggle" }))

-- Workspaces 1-3: SUPER+n switches to it, SUPER+SHIFT+n sends the focused
-- window there without following it. Apps with their own named workspaces
-- are listed in config/rules/workspaces.lua.
for i = 1, 3 do
    local ws = tostring(i)
    hl.bind(mainMod .. " + " .. ws, hl.dsp.focus({ workspace = ws }))
    hl.bind(mainMod .. " + SHIFT + " .. ws, hl.dsp.window.move({ workspace = ws, follow = false }))
end

-- Scratchpad (special) workspace. Windows on it are 90% opaque, see rules/windows.lua.
hl.bind(mainMod .. " + SHIFT + N", hl.dsp.workspace.toggle_special())

-- Mouse: SUPER + left-drag moves a window, SUPER + right-drag resizes it
hl.bind(mainMod .. " + mouse:272", hl.dsp.window.drag(),   { mouse = true })
hl.bind(mainMod .. " + mouse:273", hl.dsp.window.resize(), { mouse = true })
