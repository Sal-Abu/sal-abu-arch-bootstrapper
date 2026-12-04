-- ~/.config/hypr/config/autostart.lua
-- Programs started once when Hyprland starts.
--
-- These are started elsewhere, so they are NOT here:
--   foot server      foot-server.socket (systemd user), starts on first footclient
--   ssh agent        gcr-ssh-agent.socket (systemd user)

hl.on("hyprland.start", function()
    -- Clipboard: start each session with an empty clipboard and history...
    hl.exec_cmd("wl-copy --clear && cliphist wipe")
    -- ...then record new text and images into cliphist. Each watcher runs
    -- forever, so each one needs its own exec.
    hl.exec_cmd("wl-paste --type text --watch cliphist store")
    hl.exec_cmd("wl-paste --type image --watch cliphist store")

    -- Password prompts for privileged actions. Started here rather than enabled
    -- as a user service, so other desktops (Plasma, GNOME) keep their own agent.
    hl.exec_cmd("systemctl --user start hyprpolkitagent.service")

    -- Auto-mount removable drives
    hl.exec_cmd("udiskie")

    -- Pass this Hyprland instance to an already-running tmux server, so that
    -- hyprctl works inside old tmux sessions. Does nothing if tmux isn't running.
    hl.exec_cmd("tmux setenv -g HYPRLAND_INSTANCE_SIGNATURE \"$HYPRLAND_INSTANCE_SIGNATURE\"")

    -- Desktop shell: bar, launcher, notifications, lock screen, OSD, idle
    hl.exec_cmd("noctalia")
end)
