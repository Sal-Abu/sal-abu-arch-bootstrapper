-- ~/.config/nvim/lua/plugins/theme.lua
-- Colour scheme: miasma (dark, earthy). Loaded first (priority 1000) so
-- other plugins pick up its highlight groups.

return {
    "xero/miasma.nvim",
    lazy = false,
    priority = 1000,
    config = function()
        vim.opt.background = "dark"
        vim.cmd("colorscheme miasma")
    end,
}
