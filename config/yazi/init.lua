-- ~/.config/yazi/init.lua
-- Plugin setup for yazi.

-- yafg: fuzzy search file contents with ripgrep + fzf (keys F F, see
-- keymap.toml). Open matches in Neovim at the matching line.
require("yafg"):setup({
    editor = "nvim",
    file_arg_format = "+{row} {file}",
})
