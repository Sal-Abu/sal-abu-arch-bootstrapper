-- ~/.config/hypr/config/binds/disabled.lua
-- Keys swallowed on purpose. Binding a key to a no-op command stops it from
-- reaching applications. Page Up/Down sit next to the arrow keys on many
-- laptop keyboards and are easy to hit by accident.

hl.bind("page_up",   hl.dsp.exec_cmd(" "))
hl.bind("page_down", hl.dsp.exec_cmd(" "))
