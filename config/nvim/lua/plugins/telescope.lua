-- ~/.config/nvim/lua/plugins/telescope.lua
-- Fuzzy finder for files, text, buffers and help.
-- telescope-fzf-native is a compiled sorter (built with `make` at install).
-- Needs: ripgrep (live grep), fd (faster file search), make

return {
    "nvim-telescope/telescope.nvim",
    dependencies = {
        "nvim-lua/plenary.nvim",
        { "nvim-telescope/telescope-fzf-native.nvim", build = "make" },
    },
    cmd = "Telescope",
    keys = {
        { "<leader>ff", "<cmd>Telescope find_files<cr>", desc = "Find files" },
        { "<leader>fg", "<cmd>Telescope live_grep<cr>",  desc = "Search text in project" },
        { "<leader>fb", "<cmd>Telescope buffers<cr>",    desc = "Open buffers" },
        { "<leader>fh", "<cmd>Telescope help_tags<cr>",  desc = "Help pages" },
    },
    config = function()
        local telescope = require("telescope")
        telescope.setup({})
        pcall(telescope.load_extension, "fzf")
    end,
}
