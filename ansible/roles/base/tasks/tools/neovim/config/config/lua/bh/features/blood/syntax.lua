local M = {}

local function cursor_node()
  local parser = vim.treesitter.get_parser(0, "blood")
  if parser then
    parser:parse()
    return vim.treesitter.get_node()
  end
end

local function ancestor(node, kind)
  while node and node:type() ~= kind do
    node = node:parent()
  end
  return node
end

function M.is_code()
  local node = cursor_node()
  while node do
    local kind = node:type()
    if kind == "interpolation_expression" then
      return true
    end
    if kind == "string" or kind:match("comment$") then
      return false
    end
    if kind == "ERROR" then
      -- A fragment outside a declaration may have no string node yet.
      local prefix = vim.api.nvim_get_current_line():sub(1, vim.fn.col(".") - 1)
      local _, quotes = prefix:gsub('\\"', ""):gsub('"', "")
      return quotes % 2 == 0 or prefix:match("%$%{[^}]*$") ~= nil
    end
    node = node:parent()
  end
  return true
end

local function named(parent, kind, name, source)
  if not parent then
    return
  end
  for child in parent:iter_children() do
    if child:type() == kind then
      local id = child:field("name")[1]
      if id and vim.treesitter.get_node_text(id, source or 0) == name then
        return child, id
      end
    end
  end
end

function M.layer_method(text, method)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, "blood")
  if not ok or not parser then
    return
  end
  local layer = parser:parse()[1]:root()
  for node in layer:iter_children() do
    if node:type() == "layer_item" then
      local fn = named(node, "fn_item", method, text)
      if fn and fn:field("body")[1] then
        return vim.treesitter.get_node_text(fn, text)
      end
    end
  end
end

local function position(node)
  if not node then
    return
  end
  local row, col = node:start()
  return { row + 1, col }
end

function M.function_definition()
  local node = cursor_node()
  if not node then
    return nil
  end
  local _, id = named(node:tree():root(), "fn_item", vim.fn.expand("<cword>"))
  return position(id)
end

-- Blood's LSP returns the enum for every part of Enum.Variant { field: value }.
-- Only override it for the constructor path and field labels, never the values.
function M.constructor_definition()
  local node = cursor_node()
  local ctor = ancestor(node, "construct_expr")
  if not ctor or node:type() ~= "identifier" then
    return nil
  end
  local path = ctor:named_child(0)
  if not path or path:type() ~= "member_expr" then
    return nil
  end
  local owner = path:field("object")[1]
  local prop = path:field("property")[1]
  if not owner or not prop then
    return nil
  end
  local enum, id = named(ctor:tree():root(), "enum_item", vim.treesitter.get_node_text(owner, 0))
  if not enum then
    return nil
  end
  if ancestor(node, "member_expr") == path and node ~= prop then
    return position(id)
  end
  local variant, tag = named(enum, "variant", vim.treesitter.get_node_text(prop, 0))
  if node == prop then
    return position(tag), position(id)
  end
  local field = node:parent()
  if field:type() == "field_initializer" and field:parent() == ctor and field:field("name")[1] == node then
    local _, label = named(variant, "field", vim.treesitter.get_node_text(node, 0))
    -- Shorthand { age } is both a label and a value; native gd may
    -- resolve the parameter. Prefer the variant field in this context.
    local shorthand = not field:field("value")[1]
    return position(label), position(id), shorthand
  end
  return nil
end

-- A let binding shadows subsequent uses, but not its own initializer.
local function shadowed(node, boundary, name, source)
  local offset = select(3, node:start())
  local scope = node:parent()
  while scope and scope ~= boundary do
    if scope:type() == "block" then
      for stmt in scope:iter_children() do
        if select(3, stmt:start()) > offset then
          break
        end
        local decl = stmt:named_child(0)
        if decl and decl:type() == "let_statement" then
          local pattern = decl:field("pattern")[1]
          if
            pattern
            and vim.treesitter.get_node_text(pattern, source) == name
            and (offset < select(3, pattern:end_()) or offset >= select(3, decl:end_()))
          then
            return true
          end
        end
      end
    end
    scope = scope:parent()
  end
  return false
end

-- A catch binding is not a global symbol. Describe the declared failures
-- of direct, propagated calls in this try, excluding nested catch scopes.
function M.catch_hover()
  local node = cursor_node()
  local arm = ancestor(node, "catch_arm")
  if not arm then
    return
  end
  local pattern = arm:field("pattern")[1]
  if not pattern then
    return
  end
  local binding = vim.treesitter.get_node_text(pattern, 0)
  if binding ~= vim.fn.expand("<cword>") then
    return
  end
  if shadowed(node, arm, binding, 0) then
    return
  end
  local block = arm:parent()
  local body = block:field("body")[1] or block:field("value")[1]
  if not body then
    return
  end
  local failures, seen, unresolved = {}, {}, {}
  local calls = vim.treesitter.query.parse("blood", "(question_expr (call_expr function: (_) @callee))")
  for _, callee in calls:iter_captures(body, 0) do
    if ancestor(callee, "try_expr") == block then
      local name = vim.treesitter.get_node_text(callee, 0)
      local fn = named(block:tree():root(), "fn_item", name)
      if not fn then
        unresolved[name] = true
      end
      if fn and not seen[name] then
        seen[name] = true
        for clause in fn:iter_children() do
          if clause:type() == "fails_clause" then
            table.insert(failures, name .. "() " .. vim.treesitter.get_node_text(clause, 0))
          end
        end
      end
    end
  end
  return binding, failures, unresolved
end

local function short(name)
  return name:match("[^.]+$")
end

-- Caller lines point at declarations, not references. Parse each relevant
-- file once per lookup. Never trust a disk line as a live destination.
local function source_tree(file)
  local buf = vim.fn.bufnr(file)
  local source
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    source = buf
  else
    source = table.concat(vim.fn.readfile(file), "\n")
  end
  local parser = type(source) == "number" and vim.treesitter.get_parser(source, "blood")
    or vim.treesitter.get_string_parser(source, "blood")
  return { root = parser:parse()[1]:root(), source = source }
end

local function declaration(tree, entry)
  if not tree.declarations then
    tree.declarations = {}
    for node in tree.root:iter_children() do
      local id = node:field("name")[1]
      if id then
        local name = vim.treesitter.get_node_text(id, tree.source):gsub('"', "")
        -- Don't guess between ambiguous declarations in incomplete code.
        if tree.declarations[name] == nil then
          tree.declarations[name] = node
        else
          tree.declarations[name] = false
        end
      end
    end
  end
  return tree.declarations[short(entry.name)] or nil
end

local function namespace(tree)
  for node in tree.root:iter_children() do
    if node:type() == "namespace_item" then
      local text = vim.treesitter.get_node_text(node, tree.source)
      return text:match("namespace%s+([%w_.]+)")
    end
  end
end

function M.namespace()
  local node = cursor_node()
  return node and namespace({ root = node:tree():root(), source = 0 })
end

local function live_outline(tree, file)
  local entries = {}
  local ns = namespace(tree)
  for node in tree.root:iter_children() do
    local id = node:field("name")[1]
    if id and node:type():match("_item$") then
      local name = vim.treesitter.get_node_text(id, tree.source):gsub('"', "")
      local row, col = node:start()
      local body = node:field("body")[1]
      local sig
      if body then
        local last, stop = body:start()
        sig = table.concat(vim.api.nvim_buf_get_text(tree.source, row, col, last, stop, {}), " ")
      else
        sig = vim.api.nvim_buf_get_lines(tree.source, row, row + 1, false)[1]
      end
      table.insert(entries, {
        file = file,
        name = ns and ns .. "." .. name or name,
        sig = vim.trim(sig),
        kind = node:type():gsub("_item$", ""),
        line = node:start() + 1,
      })
    end
  end
  return entries
end

-- The CLI only sees saved files. Replace their entries, rather than
-- appending to a stale outline and retaining deleted declarations.
function M.modified(dir, path)
  local files = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and vim.bo[buf].filetype == "blood" then
      local file = vim.api.nvim_buf_get_name(buf)
      local relative = vim.fs.relpath(dir, file)
      if relative and file:match("%.blood$") and (not path or relative == path) then
        local ok, tree = pcall(source_tree, file)
        files[relative] = ok and live_outline(tree, relative) or {}
      end
    end
  end
  return files
end

function M.outline_position(file, entry)
  local ok, tree = pcall(source_tree, file)
  return ok and position(declaration(tree, entry)) or nil
end

-- Remove this refinement once --callers supplies use-site ranges.
function M.references(file, entry, target, trees)
  if trees[file] == nil then
    local ok, tree = pcall(source_tree, file)
    trees[file] = ok and tree or false
  end
  local tree = trees[file]
  local node = tree and declaration(tree, entry)
  local positions = {}
  if node then
    local ids = vim.treesitter.query.parse("blood", "(identifier) @id")
    local name = short(target)
    local param = named(node:field("parameters")[1], "parameter", name, tree.source)
    for _, id in ids:iter_captures(node, tree.source) do
      if vim.treesitter.get_node_text(id, tree.source) == name and id ~= node:field("name")[1] then
        local parent = id:parent()
        local qualified = parent:type() == "member_expr" and parent:field("property")[1] == id
        if qualified then
          if vim.treesitter.get_node_text(parent, tree.source) == target then
            table.insert(positions, position(id))
          end
        elseif not param and not shadowed(id, node, name, tree.source) then
          table.insert(positions, position(id))
        end
      end
    end
  end
  return positions
end

return M
