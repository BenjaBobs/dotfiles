-- Translate Blood names and compiler results into editor destinations.
-- A file + pos points into the workspace; a name alone is a store snippet.
local syntax = require("bh.features.blood.syntax")
local M = {}

-- Keep the path through the identifier under the cursor, not the rest of a
-- method chain. On the leading "std", use the whole qualified name.
function M.at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local left = line:sub(1, col):match("[%w_.]+$")
  if not left then
    return
  end
  local right = line:sub(col + 1)
  local path = left .. right:match("^[%w_]*")
  -- Namespace components like std.sys have no definition of their own.
  local full = left .. right:match("^[%w_.]*")
  if path == "std" or (path:match("%.[a-z_][%w_]*$") and #full > #path) then
    path = full
  end
  if path:find("..", 1, true) or not syntax.is_code() then
    return
  end
  local qualified = path:match("^std%.[%w_.]*[%w_]")
  if qualified or not vim.b.blood_root then
    return qualified
  end
  -- Store snippets have no attached LSP. Let Blood resolve bare names.
  local word = vim.fn.expand("<cword>")
  if word:match("^[%a_][%w_]*$") then
    return word
  end
end

function M.outline(dir, scope, entries)
  local items = {}
  for _, entry in ipairs(entries) do
    local item = { text = entry.name .. "  " .. entry.sig, name = entry.name }
    if scope ~= "Standard Library" then
      -- Resolve only the previewed or selected file, not the whole workspace.
      item.resolve = function(it)
        local file = vim.fs.joinpath(dir, entry.file)
        it.pos = syntax.outline_position(file, entry)
        if it.pos then
          it.file = file
        end
      end
    end
    table.insert(items, item)
  end
  return items
end

function M.callers(dir, name, impl, entries)
  local items, trees = {}, {}
  for _, entry in ipairs(entries) do
    local file = vim.fs.joinpath(dir, entry.file)
    local label = entry.name .. "  " .. entry.file
    if entry.line == 0 or (vim.startswith(entry.file, "std/") and vim.fn.filereadable(file) == 0) then
      table.insert(items, { text = label, name = entry.name })
    else
      local positions = impl and { { entry.line, 0 } } or syntax.references(file, entry, name, trees)
      for _, pos in ipairs(positions) do
        table.insert(items, { text = label .. ":" .. pos[1], name = entry.name, file = file, pos = pos })
      end
    end
  end
  return items
end

function M.locations(locations, encoding)
  local items = {}
  for _, loc in ipairs(vim.lsp.util.locations_to_items(locations, encoding)) do
    table.insert(items, {
      file = loc.filename,
      pos = { loc.lnum, loc.col - 1 },
      text = loc.filename .. ":" .. loc.lnum .. "  " .. loc.text,
    })
  end
  return items
end

return M
