-- ~/.config/nvim/lua/plugins/yazi.lua
-- Opens the yazi file manager in a floating window.
-- Ctrl+f: yazi at the current file.  <leader>cw: yazi in the working directory.
-- Also replaces netrw when opening a directory (nvim .).

return {
    "mikavilpas/yazi.nvim",
    event = "VeryLazy",
    keys = {
        {
            "<C-f>",
            "<cmd>Yazi<cr>",
            desc = "Open yazi at the current file",
        },
        {
            "<leader>cw",
            "<cmd>Yazi cwd<cr>",
            desc = "Open the file manager in nvim's working directory",
        },
    },
    opts = {
        open_for_directories = true,
        keymaps = {
            show_help = '<f1>',
        },
    },
}
