-- ~/.config/nvim/lua/config/keymaps.lua
-- Global key mappings. Plugin-specific mappings live in their plugin file
-- (bufferline, yazi, telescope, lsp, vim-tmux-navigator).

local map = vim.keymap.set

-- Desktop-style copy and paste (the clipboard is the system clipboard, see options.lua)
map('v', '<C-c>', 'y', { noremap = false })
map('n', '<C-c>', 'y', { noremap = true })
map('n', '<C-v>', 'p', { noremap = true })

-- Space opens the command line
map('n', '<space>', ':', { noremap = true })

-- o / O add a blank line without entering insert mode
map('n', 'o', 'o<Esc>', { noremap = true })
map('n', 'O', 'O<Esc>', { noremap = true })

-- Centre the screen on each search match
map('n', 'n', 'nzz', { noremap = true })
map('n', 'N', 'Nzz', { noremap = true })

-- Move by screen line through wrapped text
map('n', 'j', 'gj', { noremap = true })
map('n', 'k', 'gk', { noremap = true })

map('n', 'Y', 'y$', { noremap = true }) -- yank to end of line, like D and C

-- Resize splits with Ctrl+arrows
map('n', '<C-Up>', '<C-w>+', { noremap = true })
map('n', '<C-Down>', '<C-w>-', { noremap = true })
map('n', '<C-Left>', '<C-w>>', { noremap = true })
map('n', '<C-Right>', '<C-w><', { noremap = true })

-- Deletes and changes go to the black-hole register, so only real yanks
-- reach the clipboard.
for _, key in ipairs({ "d", "c", "x", "s" }) do
    map({ "n", "x" }, key, '"_' .. key)
end
for _, key in ipairs({ "D", "C", "X", "S" }) do
    map("n", key, '"_' .. key)
end
-- Pasting over a selection keeps the clipboard as it was
map("x", "p", "P")

-- F2: save and run the current file with the right interpreter
local runners = {
    python = "python3",
    sh     = "bash",
    bash   = "bash",
    zsh    = "zsh",
    lua    = "nvim -l",  -- Neovim's own LuaJIT, no separate lua package needed
    javascript = "node",
}
map('n', '<F2>', function()
    local runner = runners[vim.bo.filetype]
    if not runner then
        vim.notify("F2: no runner for filetype '" .. vim.bo.filetype .. "'", vim.log.levels.WARN)
        return
    end
    vim.cmd("write")
    vim.cmd("!" .. runner .. " " .. vim.fn.shellescape(vim.fn.expand("%:p")))
end, { desc = "Save and run the current file" })
