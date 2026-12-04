-- ~/.config/hypr/config/binds/tmux.lua
-- ALT binds that control tmux from anywhere. On this system ALT is reserved
-- for tmux. The commands act on the most recently used tmux client, even
-- when another window has focus.
--
-- '#{pane_current_path}' is expanded by tmux, not by the shell: new panes
-- open in the current pane's directory.

local mod = require("config.variables").tmuxMod

hl.bind(mod .. " + S", hl.dsp.exec_cmd("tmux split-window -h -c '#{pane_current_path}'")) -- side by side
hl.bind(mod .. " + D", hl.dsp.exec_cmd("tmux split-window -v -c '#{pane_current_path}'")) -- stacked
hl.bind(mod .. " + Q", hl.dsp.exec_cmd("tmux kill-pane"))
