-- ~/.config/nvim/lua/config/options.lua
-- Editor settings. Key mappings are in keymaps.lua.

local opt = vim.opt

-- Spelling: British English. Words added with `zg` go to spell/en.utf-8.add
-- in this config folder, so the dictionary is kept with the dotfiles.
local spell_dir = vim.fn.stdpath("config") .. "/spell"
vim.fn.mkdir(spell_dir, "p")
opt.spellfile = spell_dir .. "/en.utf-8.add"
opt.spell = true
opt.spelllang = "en_gb"

-- Interface
opt.number = true
opt.signcolumn = "yes"      -- always show the sign column (git and lint signs) so text doesn't shift
opt.termguicolors = true
opt.scrolloff = 10          -- keep 10 lines visible above and below the cursor
opt.showcmd = true
opt.showmode = true
opt.showmatch = true        -- briefly jump to the matching bracket
opt.list = false

-- Clipboard: yank and paste use the system (Wayland) clipboard
opt.clipboard = "unnamedplus"

-- Wrap long lines at word boundaries and keep their indent
opt.wrap = true
opt.linebreak = true
opt.breakindent = true

-- Indent with 4 spaces
opt.shiftwidth = 4
opt.tabstop = 4
opt.expandtab = true

-- Search: case-insensitive unless the pattern has a capital letter
opt.incsearch = true
opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true

-- Command line
opt.history = 1000
opt.wildmenu = true
opt.wildmode = "list:longest"
opt.wildignore = { "*.docx", "*.jpg", "*.png", "*.gif", "*.pdf", "*.pyc", "*.exe", "*.flv", "*.img", "*.xlsx" }

-- Persistent undo, stored in Neovim's default ~/.local/state/nvim/undo
opt.undofile = true
opt.undoreload = 10000

-- Status line: full path, modified flag, filetype, read-only flag
opt.statusline = " %F %M %Y %R%="
opt.laststatus = 2

-- Diagnostics (from LSP and nvim-lint)
vim.diagnostic.config({
    virtual_text = {
        prefix = "●",
        source = "always",
    },
    signs = true,
    underline = true,
    update_in_insert = false,
    severity_sort = true,
    float = {
        border = "rounded",
        source = "always",
    },
})
