-- nvim --clean -l tests/run.lua [literal case filter]
local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
vim.opt.rtp:prepend(assert(vim.fs.root(here, "lazy-lock.json")))
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site")
assert(vim.fn.executable("blood") == 1, "blood not on PATH")
assert(vim.treesitter.language.add("blood"), "Blood parser not installed")
local api = vim.api
local blood = require("bh.features.blood")
-- Do not let :edit reuse the runner buffer for the first temporary file.
api.nvim_buf_set_name(0, "blood-test-runner://root")
local cases = {}
local function test(name, fn, modes)
  for _, mode in ipairs(modes or { "saved", "dirty", "new" }) do
    local id = name .. "/" .. mode
    assert(not cases[id], "duplicate " .. id)
    cases[id] = { fn = fn, mode = mode }
  end
end

local function eq(actual, expected)
  if not vim.deep_equal(actual, expected) then
    error("expected " .. vim.inspect(expected) .. " got " .. vim.inspect(actual), 2)
  end
end
local function wait(label, ready)
  assert(vim.wait(4000, ready, 10), "timeout: " .. label)
end
local function lines(text)
  return vim.split(text, "\n", { plain = true })
end

local function run(case)
  local dir = vim.fn.tempname() .. " blood project"
  vim.fn.mkdir(dir, "p")
  local restore = {}
  local initial = api.nvim_get_current_win()
  local oldbuf = api.nvim_get_current_buf()
  local t = { dir = dir, mode = case.mode, here = here }
  function t.patch(obj, k, v)
    local prior = obj[k]
    table.insert(restore, 1, function()
      obj[k] = prior
    end)
    obj[k] = v
  end
  function t.write(path, text)
    local file = dir .. "/" .. path
    vim.fn.mkdir(vim.fs.dirname(file), "p")
    assert(vim.fn.writefile(lines(text), file) == 0)
    return file
  end
  function t.edit(text, saved, path)
    path = path or "main.blood"
    local file = dir .. "/" .. path
    if case.mode ~= "new" then
      t.write(path, case.mode == "dirty" and (saved or text .. "\n// prior version") or text)
    end
    vim.cmd.edit(vim.fn.fnameescape(file))
    local buf = api.nvim_get_current_buf()
    if case.mode ~= "saved" then
      api.nvim_buf_set_lines(buf, 0, -1, false, lines(text))
      assert(vim.bo.modified)
    end
    vim.bo.filetype = "blood"
    blood.attach(buf)
    t.file, t.buf = file, buf
    return buf
  end
  function t.at(marker)
    local left, right = marker:match("^(.-)|(.*)$")
    assert(left, "missing | cursor marker")
    for row, text in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
      local start = text:find(left .. right, 1, true)
      if start then
        local pos = { row, start - 1 + #left }
        api.nvim_win_set_cursor(0, pos)
        return pos
      end
    end
    error("missing marker " .. marker)
  end
  function t.press(key)
    local map = vim.fn.maparg(key, "n", false, true)
    assert(map.buffer == 1 and map.callback, "missing buffer map " .. key)
    map.callback()
  end
  function t.start()
    local id = assert(vim.lsp.start({ name = "blood", cmd = { "blood", "lsp" }, root_dir = dir }))
    local client = vim.lsp.get_client_by_id(id)
    table.insert(restore, function()
      client:stop(true)
    end)
    wait("blood lsp", function()
      return client.initialized
    end)
  end
  local original = api.nvim_list_bufs()
  local ok, err = xpcall(function()
    t.write("package.blood", 'Package { name: "scratch" }')
    local function capture(opts)
      t.picked = opts
    end
    t.patch(_G, "Snacks", { picker = { pick = capture, grep_word = capture } })
    t.patch(vim, "notify", function(msg)
      t.notice = msg
    end)
    case.fn(t)
  end, debug.traceback)
  for _, reset in ipairs(restore) do
    reset()
  end
  api.nvim_set_current_win(initial)
  api.nvim_set_current_buf(oldbuf)
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if not vim.tbl_contains(original, buf) and api.nvim_buf_is_valid(buf) then
      api.nvim_buf_delete(buf, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
  return ok, err
end

for _, suite in ipairs({ "syntax", "providers", "integration" }) do
  dofile(here .. "/" .. suite .. ".lua")(test, eq, wait)
end
local known = {}
for _, id in ipairs(vim.fn.readfile(here .. "/known-failures.txt")) do
  assert(cases[id] and not known[id], "unknown or duplicate baseline case: " .. id)
  known[id] = true
end
local count, failed, regressions, fixed = 0, 0, 0, 0
for _, id in ipairs(vim.fn.sort(vim.tbl_keys(cases))) do
  if not arg[1] or id:find(arg[1], 1, true) then
    count = count + 1
    local ok, err = run(cases[id])
    if not ok then
      failed = failed + 1
      if not known[id] then
        regressions = regressions + 1
      end
      local message = err:match("^(.-)\nstack traceback:") or err
      print((known[id] and "FAIL " or "NEW FAIL ") .. id .. "  " .. message:gsub("\n", " "))
    elseif known[id] then
      fixed = fixed + 1
      print("FIXED " .. id)
    else
      print("PASS " .. id)
    end
  end
end
assert(count > 0, "No matching tests")
print(("%d passed, %d failed, %d total"):format(count - failed, failed, count))
print(("%d known failures, %d new failures, %d fixed"):format(failed - regressions, regressions, fixed))
if failed > 0 then
  vim.cmd("cquit 1")
end
