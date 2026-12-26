local syntax = require("bh.features.blood.syntax")
local M = {}

local function no_sources(err)
  return type(err) == "string" and err:find("no .blood source files", 1, true) ~= nil
end

local function query(dir, args, callback, retry)
  local cmd = vim.list_extend({ "blood" }, args)
  table.insert(cmd, "--json")
  local started, err = pcall(
    vim.system,
    cmd,
    {
      cwd = dir,
      env = { BLOOD_TOOLCHAIN_AUTO = "0", BLOOD_CALLS = "off" },
      text = true,
      timeout = 10000,
    },
    vim.schedule_wrap(function(result)
      local ok, data = pcall(vim.json.decode, result.stdout or "")
      if ok and type(data) == "table" and data.ok ~= false and result.code == 0 then
        callback(data)
      else
        if ok and type(data) == "table" and data.error == "not_found" then
          return callback(nil)
        end
        local message = ok and type(data) == "table" and data.message or result.stderr
        -- Blood requires a source file even for store-only queries. Never
        -- write a user's unsaved buffer or a placeholder into their project.
        if not retry and no_sources(message) and (args[2] == "std" or vim.startswith(args[2], "std.")) then
          local tmp = vim.fn.tempname()
          vim.fn.mkdir(tmp, "p", 448)
          vim.fn.writefile({ 'Package { name: "scratch" }' }, tmp .. "/package.blood")
          vim.fn.writefile({ "namespace scratch" }, tmp .. "/main.blood")
          return query(tmp, args, function(value, failure)
            vim.fn.delete(tmp, "rf")
            callback(value, failure)
          end, true)
        end
        callback(nil, message and message ~= "" and message or "blood " .. args[1] .. " failed")
      end
    end)
  )
  if not started then
    callback(nil, tostring(err))
  end
end

-- Remove the layer lookup when show returns bodies for service operations.
function M.source(dir, name, callback)
  query(dir, { "show", name }, function(data, err)
    local owner, method = ((data and data.name) or name):match("^(.+)%.([%w_]+)$")
    if not (data and data.text and owner and data.text:match(";%s*$")) then
      return callback(data, err)
    end
    query(dir, { "show", owner }, function(service)
      local layer = service and service.text:match("service%s+[%w_.]+%s+default%s+([%w_.]+)")
      if not layer then
        return callback(data)
      end
      query(dir, { "show", layer }, function(impl)
        local body = impl and syntax.layer_method(impl.text, method)
        if body then
          data.text = data.text .. "\n\n// Default implementation: " .. layer .. "\n" .. body
        end
        callback(data)
      end)
    end)
  end)
end

function M.docs(dir, name, callback)
  query(dir, { "show", name, "--sig", "--docs" }, callback)
end

local function overlay(entries, files, target)
  local result = {}
  for _, entry in ipairs(entries) do
    if not files[entry.file] then
      table.insert(result, entry)
    end
  end
  for _, file in pairs(files) do
    for _, entry in ipairs(file) do
      if not target or (entry.kind == "fn" and entry.name:match("^(.+)%.[^.]+$") == target:match("^(.+)%.[^.]+$")) then
        table.insert(result, entry)
      end
    end
  end
  return result
end

function M.callers(dir, name, impl, callback)
  query(dir, { "show", name, "--callers", "--kind", impl and "impls" or "all" }, function(data, err)
    local entries = data and data.callers or {}
    if not impl and not vim.startswith(name, "std.") then
      local files = syntax.modified(dir)
      if next(files) then
        entries = overlay(entries, files, name)
      end
    end
    if no_sources(err) then
      err = nil
    end
    callback(entries, err)
  end)
end

-- map returns an object for signatures and the default outline, but an
-- array for --outline --all. Do not retain snapshots across requests.
function M.symbols(dir, scope, path, callback)
  local args = { "map", "--outline" }
  if scope == "Standard Library" then
    args = { "map", "std", "--sig" }
  elseif scope == "File" then
    vim.list_extend(args, { "--all", "--file", path })
  elseif scope == "Workspace" then
    table.insert(args, "--all")
  end
  query(dir, args, function(data, err)
    local files = scope ~= "Standard Library" and syntax.modified(dir, scope == "File" and path or nil) or {}
    if not data then
      if next(files) and no_sources(err) then
        return callback(overlay({}, files))
      end
      return callback({}, err)
    end
    local entries = scope == "Standard Library" and data.sigs or data.outline or data
    if not vim.islist(entries) then
      return callback({}, "Unexpected blood map response for " .. scope)
    end
    for _, entry in ipairs(entries) do
      if
        type(entry) ~= "table"
        or type(entry.file) ~= "string"
        or type(entry.name) ~= "string"
        or type(entry.sig) ~= "string"
      then
        return callback({}, "Invalid blood map entry for " .. scope)
      end
    end
    if next(files) then
      entries = overlay(entries, files)
    end
    if scope == "Workspace" then
      entries = vim.tbl_filter(function(entry)
        return not vim.startswith(entry.file, "std/")
      end, entries)
    end
    callback(entries)
  end)
end

return M
