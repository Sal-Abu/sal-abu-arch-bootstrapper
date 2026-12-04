-- ~/.config/hypr/config/rules/workspaces.lua
-- Open specific apps on their own named workspace, silently (focus stays on
-- the current workspace). Noctalia's bar shows these workspaces by name.
--
-- To add an app: find its class with `hyprctl clients` and add a row.
-- `class` is a regex matched against the window class.

local rules = {
    { name = "Spawn in ZDT Workspace",          workspace = "ZDT",       class = "^(floorp)$" },
    { name = "Spawn in Game Workspace",         workspace = "Game",      class = "^(steam_proton|^steam_app_.*$|tf_linux64|^wine_.*$)$" },
    { name = "Spawn in Recording Workspace",    workspace = "Recording", class = "^(com.obsproject.Studio)$" },
--    { name = "Spawn in Lutris Workspace",       workspace = "Lutris",    class = "net.lutris.Lutris" },
    { name = "Spawn in Unity hub Workspace",    workspace = "Unity",     class = "Unity" },
    { name = "Spawn in Discord Workspace",      workspace = "Discord",   class = "discord" },
    { name = "Spawn in Steam Workspace",        workspace = "Steam",     class = "steam" },
    { name = "Spawn in Unity hub Workspace 2",  workspace = "Unity Hub", class = "unityhub" },
    { name = "Spawn in Godot Workspace",        workspace = "Godot",     class = "Godot" },
    { name = "gimpspace",                       workspace = "GIMP",      class = "gimp" },
}

for _, r in ipairs(rules) do
    hl.window_rule({
        name      = r.name,
        match     = { class = r.class },
        workspace = "name:" .. r.workspace .. " silent",
    })
end
