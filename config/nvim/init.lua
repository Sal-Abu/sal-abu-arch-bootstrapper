-- ~/.config/nvim/init.lua
-- Neovim entry point.
--
-- Layout:
--   lua/config/options.lua   editor settings
--   lua/config/keymaps.lua   global key mappings
--   lua/config/autocmds.lua  automatic per-event behaviour
--   lua/plugins/*.lua        one plugin spec per file, loaded by lazy.nvim
--   lazy-lock.json           exact plugin commits (keep it in git)
--   spell/en.utf-8.add       personal spelling dictionary (zg adds words)

-- Disable netrw, the built-in file explorer. yazi.nvim replaces it.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

require("config.options")
require("config.keymaps")
require("config.autocmds")

-- Bootstrap lazy.nvim: clone it on first start, then load it.
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.loop.fs_stat(lazypath) then
  vim.fn.system({
    "git",
    "clone",
    "--filter=blob:none",
    "https://github.com/folke/lazy.nvim.git",
    "--branch=stable",
    lazypath,
  })
end
vim.opt.rtp:prepend(lazypath)

-- Load every spec in lua/plugins/
require("lazy").setup("plugins")
