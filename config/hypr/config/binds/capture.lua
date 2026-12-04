-- ~/.config/hypr/config/binds/capture.lua
-- Screenshots and screen text recognition. Screen recording is a Noctalia bar
-- widget (plugin noctalia/plugins/gsr_fuzzel, script noctalia/scripts/gsr-record).

local v = require("config.variables")

-- Print: select a region, copy the screenshot to the clipboard
hl.bind("Print", hl.dsp.exec_cmd("noctalia msg screenshot-region | wl-copy"))

-- SUPER+C: select a region, run OCR on it (tesseract), copy the text
hl.bind(v.mainMod .. " + C", hl.dsp.exec_cmd('grim -g "$(slurp)" - | tesseract - - | wl-copy'))
