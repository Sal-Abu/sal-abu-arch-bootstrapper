-- ~/.config/hypr/config/binds/launchers.lua
-- Binds that launch applications and personal scripts.

local v = require("config.variables")
local mainMod = v.mainMod

-- Applications
hl.bind(mainMod .. " + E",         hl.dsp.exec_cmd(v.launcher))
hl.bind(mainMod .. " + B",         hl.dsp.exec_cmd(v.browser))
hl.bind(mainMod .. " + SHIFT + F", hl.dsp.exec_cmd(v.fileManager))

-- SUPER+SHIFT+Z: open a private folder in the GUI file manager
hl.bind(mainMod .. " + SHIFT + Z", hl.dsp.exec_cmd(v.fileManager .. ' "$HOME/Documents/.ZDT"'))

-- SUPER+key scripts, run from the folder in v.scripts.
local scripts = {
    { key = "I",         file = "claude-code.sh"     }, -- open Claude Code
    { key = "N",         file = "scratchpad.sh"      }, -- notes scratchpad
    { key = "SHIFT + H", file = "openrunconnect.sh"  },
    { key = "G",         file = "trashman.sh"        }, -- trash manager
    { key = "F",         file = "filemanager.sh"     }, -- terminal file manager
    { key = "T",         file = "terminal.sh"        }, -- terminal
    { key = "L",         file = "logs.sh"            }, -- system logs
    { key = "S",         file = "scriptlauncher.sh"  }, -- script launcher
    { key = "D",         file = "viewdocs.sh"        }, -- system docs
}
for _, s in ipairs(scripts) do
    hl.bind(mainMod .. " + " .. s.key, hl.dsp.exec_cmd('"' .. v.scripts .. "/" .. s.file .. '"'))
end
