-- ~/.config/hypr/config/variables.lua
-- Shared names used by the keybind modules. Change a program here and every
-- bind that uses it follows. Use it from a module with:
--   local v = require("config.variables")
--
-- Commands run through `sh -c`, so "$HOME" expands to the active user's home
-- directory. Never hard-code /home/<name> here.

local M = {}

-- Modifier keys
M.mainMod = "SUPER" -- window manager and app binds
M.tmuxMod = "ALT"   -- reserved for tmux on this system (see binds/tmux.lua)

-- Default programs
M.browser     = "brave"
M.fileManager = "dolphin"                                  -- GUI file manager
M.launcher    = "noctalia msg panel-toggle launcher"       -- app launcher
M.clipboard   = "noctalia msg panel-toggle clipboard"      -- clipboard history panel
M.lock        = "noctalia msg session lock"

-- Folders
M.scripts = "$HOME/Documents/Code/Scripts/keybound" -- folder of the SUPER+key scripts (launchers.lua)

return M
