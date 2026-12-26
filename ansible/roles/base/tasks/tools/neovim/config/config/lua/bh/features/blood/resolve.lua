local cli = require("bh.features.blood.cli")
local syntax = require("bh.features.blood.syntax")
local symbols = require("bh.features.blood.symbols")
local ui = require("bh.features.blood.ui")
local M = {}

-- A workspace takes precedence over its individual member packages.
function M.project_root(buf)
  return vim.fs.root(buf, "workspace.blood") or vim.fs.root(buf, "package.blood")
end

local function root()
  return vim.b.blood_root or M.project_root(0) or vim.fn.getcwd()
end

-- Check the response as well as the advertised capability. An empty
-- result should not disable the compiler fallback on a new Blood release.
local function native(method, callback)
  local current = ui.still_here()
  local client = vim.lsp.get_clients({ bufnr = 0, method = method })[1]
  if not client then
    return callback(nil)
  end
  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  if method == "textDocument/references" then
    params.context = { includeDeclaration = false }
  end
  local sent = client:request(method, params, function(err, result)
    if not current() then
      return
    end
    if err and err.code == vim.lsp.protocol.ErrorCodes.RequestCancelled then
      return
    end
    if err or type(result) ~= "table" or not next(result) then
      result = nil
    end
    callback(result, client.offset_encoding)
  end, 0)
  if not sent then
    callback(nil)
  end
end

local function locations(result)
  if not result then
    return {}
  end
  local list = (result.uri or result.targetUri) and { result } or result
  if not vim.islist(list) then
    return {}
  end
  for _, loc in ipairs(list) do
    if type(loc) ~= "table" then
      return {}
    end
    local range = loc.targetSelectionRange or loc.range
    if
      type(loc.targetUri or loc.uri) ~= "string"
      or type(range) ~= "table"
      or type(range.start) ~= "table"
      or type(range.start.line) ~= "number"
      or type(range.start.character) ~= "number"
    then
      return {}
    end
  end
  return list
end

-- Remove when native definition distinguishes the variant and field from
-- the enclosing enum and resolves shorthand labels to their fields.
local function enum_fix(location, encoding)
  local pos, owner, shorthand = syntax.constructor_definition()
  if not pos or not location or shorthand then
    return pos
  end
  local range = location.targetSelectionRange or location.range
  if
    owner
    and range
    and (location.targetUri or location.uri) == vim.uri_from_bufnr(0)
    and range.start.line == owner[1] - 1
    and vim.str_byteindex(vim.fn.getline(owner[1]), encoding, range.start.character, false) == owner[2]
  then
    return pos
  end
end

function M.definition()
  local name = symbols.at_cursor()
  native("textDocument/definition", function(result, encoding)
    local targets = locations(result)
    if #targets > 1 then
      return ui.pick(root(), "Definitions", symbols.locations(targets, encoding))
    end
    local pos = enum_fix(targets[1], encoding)
    if pos then
      return ui.jump(pos)
    end
    if targets[1] and vim.lsp.util.show_document(targets[1], encoding, { focus = true }) then
      return
    end
    if name then
      return ui.open(root(), name)
    end
    local fn = syntax.function_definition()
    if fn then
      return ui.jump(fn)
    end
    vim.notify("No Blood definition found")
  end)
end

function M.hover()
  local name, current = symbols.at_cursor(), ui.still_here()
  native("textDocument/hover", function(result)
    local lines = result and result.contents and vim.lsp.util.convert_input_to_markdown_lines(result.contents) or {}
    -- 0.0.23 describes the service instead of the selected operation. Retire
    -- this check when hover includes the requested member in its signature.
    local member = name and name:match("([%w_]+)$")
    if
      vim.trim(table.concat(lines, " ")) ~= ""
      and (not member or table.concat(lines, "\n"):find("%f[%w_]" .. member .. "%f[^%w_]"))
    then
      return ui.hover(lines)
    end
    if not name then
      -- A catch variable has no native hover yet. Show declared failures,
      -- not a guessed type, only until the LSP can describe the binding.
      local binding, failures, unresolved = syntax.catch_hover()
      if not binding then
        return vim.notify("No Blood documentation found")
      end
      local function show()
        local docs = { "**Caught error** `" .. binding .. "`" }
        for _, failure in ipairs(failures) do
          table.insert(docs, "- `" .. failure .. "`")
        end
        if #failures == 0 then
          table.insert(docs, "Binds the error propagated into this catch arm.")
        end
        ui.hover(docs)
      end
      if not next(unresolved) then
        return show()
      end
      local ns = syntax.namespace()
      cli.symbols(root(), "Project", nil, function(entries)
        if not current() then
          return
        end
        for _, entry in ipairs(entries) do
          local owner, fn = entry.name:match("^(.+)%.([^.]+)$")
          if
            entry.kind == "fn"
            and (unresolved[entry.name] or (ns == owner and unresolved[fn]))
            and entry.sig:find("fails%s*{")
          then
            table.insert(failures, entry.sig)
          end
        end
        show()
      end)
      return
    end
    cli.docs(root(), name, function(data, err)
      if not current() then
        return
      end
      if not data or not data.sig then
        if #lines > 0 then
          return ui.hover(lines)
        end
        return vim.notify(err or "No documentation for " .. name, vim.log.levels.WARN)
      end
      local docs = { "```blood", data.sig, "```", "" }
      vim.list_extend(docs, vim.split(data.doc or "", "\n", { plain = true }))
      ui.hover(docs)
    end)
  end)
end

local function resolve_name(dir, current, lookup)
  local qualified = symbols.at_cursor()
  if qualified then
    return lookup(qualified)
  end
  local word = vim.fn.expand("<cword>")
  if not word:match("^[%a_][%w_]*$") then
    return
  end
  cli.symbols(dir, "Project", nil, function(entries, err)
    if not current() then
      return
    end
    if err then
      return vim.notify(err, vim.log.levels.WARN)
    end
    local matches = {}
    for _, entry in ipairs(entries) do
      if entry.name:match("[^.]+$") == word then
        table.insert(matches, entry.name)
      end
    end
    if #matches > 1 then
      vim.ui.select(matches, { prompt = "Blood symbol" }, function(name)
        if name and current() then
          lookup(name)
        end
      end)
    else
      lookup(matches[1] or word)
    end
  end)
end

function M.related(impl)
  local dir, current = root(), ui.still_here()
  local method = impl and "textDocument/implementation" or "textDocument/references"
  native(method, function(result, encoding)
    local targets = locations(result)
    if #targets > 0 then
      return ui.pick(dir, impl and "Implementations" or "References", symbols.locations(targets, encoding))
    end
    resolve_name(dir, current, function(name)
      cli.callers(dir, name, impl, function(entries, err)
        if not current() then
          return
        end
        if err then
          return vim.notify(err, vim.log.levels.WARN)
        end
        local items = symbols.callers(dir, name, impl, entries)
        if #items > 0 then
          local title = impl and "Implementations of " or "Callers of "
          return ui.pick(dir, title .. name, items)
        end
        -- Ordinary functions have no impl edges. Their definition is the body.
        if impl then
          return M.definition()
        end
        Snacks.picker.grep_word({ cwd = dir, glob = "*.blood", title = "Blood usages (text matches)" })
      end)
    end)
  end)
end

function M.search(scope)
  local dir, current = root(), ui.still_here()
  local path = vim.fs.relpath(dir, vim.api.nvim_buf_get_name(0))
  if scope == "File" and (vim.b.blood_root or not path) then
    return Snacks.picker.treesitter()
  end
  cli.symbols(dir, scope, path, function(entries, err)
    if not current() then
      return
    end
    if err then
      return vim.notify(err, vim.log.levels.WARN)
    end
    ui.pick(dir, "Blood " .. scope, symbols.outline(dir, scope, entries))
  end)
end

return M
