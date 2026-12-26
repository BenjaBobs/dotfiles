local resolve = require("bh.features.blood.resolve")
local M = {}

function M.attach(buf)
  local owned = {}
  local function invalidate()
    vim.b[buf].blood_request = (vim.b[buf].blood_request or 0) + 1
  end
  if not vim.b[buf].blood_tracking then
    vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufLeave", "WinLeave" }, {
      buffer = buf,
      callback = invalidate,
    })
    vim.b[buf].blood_tracking = true
  end
  local function map(key, fn, desc)
    owned[key] = true
    vim.keymap.set("n", key, function()
      invalidate()
      fn()
    end, { buffer = buf, silent = true, desc = desc })
  end
  map("gd", resolve.definition, "Go to Blood definition")
  map("K", resolve.hover, "Blood documentation")
  map("gr", function()
    resolve.related(false)
  end, "Find Blood callers")
  map("gI", function()
    resolve.related(true)
  end, "Find Blood implementations")
  map("<leader>cf", function()
    resolve.search("Standard Library")
  end, "[C]ode [F]ind: Blood standard library")
  map("<leader>fs", function()
    resolve.search("File")
  end, "Find Blood file symbols")
  map("<leader>fS", function()
    resolve.search("Workspace")
  end, "Find Blood workspace symbols")
  vim.b[buf].lsp_keymap_overrides = owned
end

return M
