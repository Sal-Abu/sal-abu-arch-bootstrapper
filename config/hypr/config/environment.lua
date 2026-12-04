-- ~/.config/hypr/config/environment.lua
-- Environment variables set for every program started inside Hyprland.
-- Shell and XDG variables live in ~/.config/zsh/.zprofile instead.

-- Cursor: Breeze from the breeze-cursors package. HYPRCURSOR_* falls back to
-- the XCursor theme when no hyprcursor build of it exists.
hl.env("XCURSOR_THEME", "breeze_cursors")
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_THEME", "breeze_cursors")
hl.env("HYPRCURSOR_SIZE", "24")

-- Use Arch's menu file (archlinux-xdg-menu) so KDE apps such as Dolphin can
-- build their "Open with" menus outside Plasma.
hl.env("XDG_MENU_PREFIX", "plasma-")

-- Qt: native Wayland first, X11 as fallback, with KDE platform integration
-- (plasma-integration) for dialogs, colours and icons.
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_QPA_PLATFORMTHEME", "kde")
hl.env("QT_QUICK_CONTROLS_STYLE", "org.kde.desktop")

-- Electron/Chromium apps (Brave, Discord, VS Code) run natively on Wayland
-- instead of through XWayland.
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")
