-- ~/.config/nvim/lua/plugins/treesitter.lua
-- Tree-sitter: syntax highlighting based on real parsing instead of regexes.
-- Uses the `main` branch of nvim-treesitter, which compiles parsers locally.
-- Needs: tree-sitter-cli, a C compiler (base-devel)
--
-- Markdown is left out on purpose: vim-markdown provides its highlighting,
-- and starting tree-sitter on a buffer turns regex highlighting off.

-- Parsers to install. Kept in vim.g so install.sh can install them up front:
--   nvim --headless "+lua require('nvim-treesitter').install(vim.g.treesitter_parsers):wait(600000)" +qa
vim.g.treesitter_parsers = {
    "bash", "lua", "luadoc", "python", "javascript", "typescript",
    "html", "css", "json", "toml", "yaml", "vim", "vimdoc", "query",
}

return {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false,
    build = ":TSUpdate",
    config = function()
        -- Install missing parsers in the background (a no-op once they exist).
        -- Skipped in headless runs, where install.sh waits for them instead.
        if not vim.tbl_contains(vim.v.argv, "--headless") then
            require("nvim-treesitter").install(vim.g.treesitter_parsers)
        end

        -- Start highlighting for any buffer whose parser is installed
        vim.api.nvim_create_autocmd("FileType", {
            group = vim.api.nvim_create_augroup("treesitter_start", { clear = true }),
            callback = function(args)
                if vim.bo[args.buf].filetype ~= "markdown" then
                    pcall(vim.treesitter.start, args.buf)
                end
            end,
        })
    end,
}
