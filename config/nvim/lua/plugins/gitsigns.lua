-- ~/.config/nvim/lua/plugins/gitsigns.lua
-- Git change markers in the sign column: A added, C changed, D deleted,
-- ~ changed and deleted, ┆ untracked. Watches .git and updates every second.

return {
    "lewis6991/gitsigns.nvim",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
        require("gitsigns").setup({
            signs = {
                add          = { text = 'A' },
                change       = { text = 'C' },
                delete       = { text = 'D' },
                topdelete    = { text = '‾' },
                changedelete = { text = '~' },
                untracked    = { text = '┆' },
            },
            signcolumn = true,
            watch_gitdir = {
                interval = 1000,
                follow_files = true
            },
            attach_to_untracked = true,
        })
    end
}
