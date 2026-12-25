return {
  "anomalyco/blood",
  branch = "dev",
  commit = "90f718ef720d141d7472eb4b6768d8faf1393414",
  cond = function()
    return vim.fn.executable("blood") == 1
  end,
  dependencies = { "nvim-treesitter/nvim-treesitter" },
  config = function(plugin)
    local editors = plugin.dir .. "/editors"
    vim.opt.rtp:prepend(editors .. "/nvim")
    dofile(editors .. "/nvim/ftdetect/blood.lua")

    -- Generate from the same revision as the Neovim queries and indentation rules.
    vim.api.nvim_create_autocmd("User", {
      pattern = "TSUpdate",
      callback = function()
        require("nvim-treesitter.parsers").blood = {
          install_info = {
            path = editors .. "/tree-sitter",
            revision = plugin.commit,
            generate = true,
            generate_from_json = false,
          },
        }
      end,
    })
    require("nvim-treesitter").install({ "blood" })

    vim.api.nvim_create_autocmd("FileType", {
      pattern = "blood",
      callback = function(ev)
        if vim.treesitter.highlighter.active[ev.buf] then
          vim.wo[0][0].foldmethod = "expr"
          vim.wo[0][0].foldexpr = "v:lua.vim.treesitter.foldexpr()"
          vim.wo[0][0].foldlevel = 99
        end
      end,
    })

    vim.lsp.config("blood", {
      cmd = { "blood", "lsp" },
      cmd_env = { BLOOD_TOOLCHAIN_AUTO = "0", BLOOD_CALLS = "off" },
      filetypes = { "blood" },
      -- Prefer the enclosing workspace over an individual member package.
      root_markers = { "workspace.blood", "package.blood", ".git" },
    })
    vim.lsp.enable("blood")
  end,
}
