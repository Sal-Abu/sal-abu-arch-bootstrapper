-- ~/.config/nvim/lua/plugins/lsp.lua
-- Language servers: diagnostics, go-to-definition, hover, rename.
--
--   nvim-lspconfig        ready-made settings for each server
--   The servers come from pacman (packages/nvim-ide.txt): lua-language-server,
--   pyright, bash-language-server.
--
-- Default LSP keys in Neovim 0.11+:
--   K    hover docs           grn  rename          gra  code action
--   grr  references           gri  implementation  gO   document symbols
--   [d ]d  previous/next diagnostic         <C-w>d  diagnostic float
-- Added here: gd = go to definition.
--
-- Needs: the three server packages above on PATH.

return {
    "neovim/nvim-lspconfig",
    event = { "BufReadPre", "BufNewFile" },
    config = function()
        -- lua_ls: know about the globals of Neovim (vim) and Hyprland (hl)
        vim.lsp.config("lua_ls", {
            settings = {
                Lua = {
                    diagnostics = { globals = { "vim", "hl" } },
                },
            },
        })

        vim.lsp.enable({ "lua_ls", "pyright", "bashls" })

        vim.api.nvim_create_autocmd("LspAttach", {
            group = vim.api.nvim_create_augroup("lsp_keys", { clear = true }),
            callback = function(args)
                vim.keymap.set("n", "gd", vim.lsp.buf.definition,
                    { buffer = args.buf, desc = "Go to definition" })
            end,
        })
    end,
}
