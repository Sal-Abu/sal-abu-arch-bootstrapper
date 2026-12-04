-- .luacheckrc
-- luacheck settings for the Lua configs. luacheck looks for this file in the
-- current directory and then each parent, so install.sh also copies it to
-- ~/.config/.luacheckrc (covers ~/.config/nvim, ~/.config/hypr, ...).
--   vim  Neovim API (config/nvim)
--   hl   Hyprland API (config/hypr)
--   ya, ui, cx, rt, th, ps, Command, Url  yazi plugin API (config/yazi)
std = "luajit"
globals = { "vim" }      -- writable: vim.opt, vim.g
read_globals = { "hl", "ya", "ui", "cx", "rt", "th", "ps", "Command", "Url" }
max_line_length = false
