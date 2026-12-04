-- ~/.config/nvim/lua/config/autocmds.lua
-- Behaviour triggered by editor events.

local autocmd = vim.api.nvim_create_autocmd
local augroup = vim.api.nvim_create_augroup

-- Vimscript files fold on {{{ }}} markers
autocmd("FileType", {
    group = augroup("filetype_vim", { clear = true }),
    pattern = "vim",
    command = "setlocal foldmethod=marker",
})

-- HTML uses 2-space indentation
autocmd("FileType", {
    group = augroup("filetype_html", { clear = true }),
    pattern = "html",
    command = "setlocal tabstop=2 shiftwidth=2 expandtab",
})

-- Show the cursor line and column only in the focused window
local cursor_off = augroup("cursor_off", { clear = true })
autocmd("WinLeave", {
    group = cursor_off,
    pattern = "*",
    command = "set nocursorline nocursorcolumn",
})
autocmd("WinEnter", {
    group = cursor_off,
    pattern = "*",
    command = "set cursorline cursorcolumn",
})
