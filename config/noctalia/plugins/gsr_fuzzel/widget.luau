--!nonstrict
-- Bar widget for gsr-record. Reads the state file the script writes and
-- mirrors it: idle glyph, red recording glyph with elapsed time, or paused.

local runtimeDir = noctalia.getenv("XDG_RUNTIME_DIR") or "/tmp"
local statePath = runtimeDir .. "/gsr-record/state"

local status = "idle" -- idle | recording | paused

local function script()
    local configured = noctalia.getConfig("script")
    if type(configured) ~= "string" or configured == "" then
        configured = "~/.local/bin/gsr-record"
    end
    return noctalia.expandPath(configured)
end

local function run(arg)
    local ok = noctalia.runAsync({ script(), arg })
    if not ok then
        noctalia.notifyError("gsr-record", "Could not launch " .. script())
    end
end

local function readState()
    if not noctalia.fileExists(statePath) then
        return nil
    end
    local raw = noctalia.readFile(statePath)
    if raw == nil then
        return nil
    end
    local st = {}
    for _, line in string.split(raw, "\n") do
        local key, value = string.match(line, "^([%w_]+)=(.*)$")
        if key ~= nil then
            st[key] = value
        end
    end
    -- The script removes the file on exit; a leftover file with a dead PID is stale.
    if st.pid == nil or not noctalia.fileExists("/proc/" .. st.pid) then
        return nil
    end
    return st
end

local function formatElapsed(seconds)
    seconds = math.max(0, math.floor(seconds))
    local h = seconds // 3600
    local m = (seconds % 3600) // 60
    local s = seconds % 60
    if h > 0 then
        return string.format("%d:%02d:%02d", h, m, s)
    end
    return string.format("%02d:%02d", m, s)
end

local function elapsed(st)
    local now = os.time()
    local start = tonumber(st.start) or now
    local pausedTotal = tonumber(st.paused_total) or 0
    local total = now - start - pausedTotal
    if st.paused == "1" then
        total -= now - (tonumber(st.paused_at) or now)
    end
    return total
end

function update()
    noctalia.setUpdateInterval(1000)
    local st = readState()

    if st == nil then
        status = "idle"
        barWidget.setGlyph("video")
        barWidget.setGlyphColor("on_surface")
        barWidget.setColor("on_surface")
        barWidget.setText("")
        barWidget.setTooltip({
            { "Left click", "Record (choose source and audio)" },
            { "Right click", "Quick record focused monitor" },
        })
        barWidget.setVisible(not noctalia.getConfig("hide_idle"))
        return
    end

    status = if st.paused == "1" then "paused" else "recording"
    local time = formatElapsed(elapsed(st))
    barWidget.setVisible(true)

    if status == "paused" then
        barWidget.setGlyph("player-pause")
        barWidget.setGlyphColor("secondary")
        barWidget.setColor("secondary")
    else
        barWidget.setGlyph("player-record")
        barWidget.setGlyphColor("error")
        barWidget.setColor("error")
    end
    barWidget.setText(time)

    local rows = {
        { "State", status },
        { "Source", st.target or "?" },
    }
    for _, track in string.split(st.tracks or "", ";") do
        if track ~= "" then
            local label, value = string.match(track, "^(track %d+): (.*)$")
            table.insert(rows, { label or "Audio", value or track })
        end
    end
    table.insert(rows, { "File", st.file or "?" })
    table.insert(rows, { "Right click", "Stop and save" })
    barWidget.setTooltip(rows)
end

function onClick()
    run("menu")
end

function onRightClick()
    if status == "idle" then
        run("quick")
    else
        run("stop")
    end
end

