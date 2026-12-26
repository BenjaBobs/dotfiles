-- nvim --clean -l tests/blood-navigation.lua (requires blood and its installed parser)
-- Append --probe to inspect native capabilities without the plugin or parser.
local probe = arg[1] == "--probe"
local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
vim.opt.rtp:prepend(assert(vim.fs.root(here, "lazy-lock.json"), "Neovim config root not found"))
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site")
local dir = vim.fn.tempname()
vim.fn.mkdir(dir)
local function wait(label, check)
  assert(
    vim.wait(4000, check, 10),
    label .. ": " .. vim.api.nvim_buf_get_name(0) .. " " .. vim.api.nvim_get_current_line()
  )
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), "mx", false)
end

local function at(line, word)
  local text = vim.api.nvim_buf_get_lines(0, line - 1, line, false)[1]
  vim.api.nvim_win_set_cursor(0, { line, assert(text:find(word, 1, true)) - 1 })
end

local function run()
  vim.fn.writefile({ 'Package { name: "scratch", entry: "scratch.main" }' }, dir .. "/package.blood")
  vim.fn.writefile(vim.fn.readfile(here .. "/navigation.blood"), dir .. "/main.blood")
  local result = vim.system({ "blood", "check" }, { cwd = dir }):wait()
  assert(result.code == 0, result.stderr)
  vim.cmd.edit(dir .. "/main.blood")
  vim.bo.filetype = "blood"
  local id = vim.lsp.start({ name = "blood", cmd = { "blood", "lsp" }, root_dir = dir })
  wait("LSP startup", function()
    return vim.lsp.get_client_by_id(id).initialized
  end)
  local client = vim.lsp.get_client_by_id(id)
  if probe then
    dofile(here .. "/blood-probe.lua")(client, at)
    client:stop(true)
    return
  end
  assert(vim.treesitter.get_parser(0, "blood"), "Missing Blood parser")
  local blood = require("bh.features.blood")
  vim.api.nvim_create_autocmd("FileType", {
    pattern = "blood",
    callback = function(ev)
      blood.attach(ev.buf)
    end,
  })
  local main = vim.api.nvim_get_current_buf()
  blood.attach(main)
  local function jump(key, line, word, dest, expression)
    at(line, expression or word)
    press(key)
    wait(key .. " " .. word, function()
      return vim.api.nvim_get_current_buf() == main and vim.fn.line(".") == dest and vim.fn.expand("<cword>") == word
    end)
  end
  -- Exercise the buffer-local maps without depending on a particular picker UI.
  local picked
  _G.Snacks = {
    picker = {
      pick = function(opts)
        picked = opts
      end,
      grep_word = function(opts)
        picked = opts
      end,
    },
  }
  local function picker(keys)
    picked = nil
    press(keys)
    wait(keys, function()
      return picked ~= nil
    end)
    return picked
  end
  local function find(opts, name)
    for _, item in ipairs(opts.items) do
      if item.name == name then
        return item
      end
    end
    error(name .. " not in " .. opts.title)
  end

  -- Simulate a future references implementation. A valid answer wins,
  -- cancellation is silent, and an empty answer must still reach the CLI.
  at(8, "greet")
  local request = client.request
  local fake = { line = 2, character = 7 }
  local original_refs = client.server_capabilities.referencesProvider
  client.server_capabilities.referencesProvider = true
  local response = { { uri = vim.uri_from_bufnr(main), range = { start = fake, ["end"] = fake } } }
  local failure
  client.request = function(self, method, params, callback, buf)
    if method ~= "textDocument/references" then
      return request(self, method, params, callback, buf)
    end
    assert(not params.context.includeDeclaration)
    callback(failure, response)
    return true
  end
  local native = picker("gr")
  assert(native.title == "References" and native.items[1].pos[1] == 3)
  picked, failure = nil, { code = vim.lsp.protocol.ErrorCodes.RequestCancelled }
  press("gr")
  assert(not picked)
  failure = nil
  local immediate, pending = client.request, nil
  client.request = function(_, _, _, callback)
    pending = callback
    return true
  end
  press("gr")
  at(8, "write_out")
  pending(nil, response)
  assert(not picked, "a stale request opened a picker")
  client.request = immediate
  at(8, "greet")
  response = {}
  local caller = find(picker("gr"), "scratch.print_greeting")
  assert(caller.pos[1] == 8 and caller.pos[2] == vim.fn.getline(8):find("greet") - 1)
  client.request = request
  client.server_capabilities.referencesProvider = original_refs
  at(8, "write_out")
  assert(picker("gr").title:find("text matches"))
  for _, key in ipairs({ "<leader>fs", "<leader>fS" }) do
    local item = find(picker(key), "scratch.enter")
    item.resolve(item)
    assert(item.pos[1] == 38)
  end
  local std = picker("<leader>cf")
  local show = find(std, "std.Show")
  assert(find(std, "std.meta.derive_show"))
  std.confirm({ close = function() end }, show)
  wait("std.Show", function()
    return vim.fn.search("trait std.Show", "nw") > 0
  end)
  at(vim.fn.search("std.Show", "nw"), "Show")
  assert(#picker("gI").items > 0)
  at(vim.fn.search("derive_show", "nw"), "derive_show")
  press("gd")
  wait("recursive definition", function()
    return vim.fn.search("fn std.meta.derive_show", "nw") > 0
  end)
  vim.api.nvim_set_current_buf(main)
  jump("gd", 39, "AdmissionError", 23)
  jump("gd", 39, "InvalidAge", 25)
  jump("gd", 39, "invalidAge", 25)
  jump("gd", 40, "TooYoung", 24)
  jump("gd", 40, "age", 24, "age }")
  jump("gI", 12, "print_greeting", 7)
  local function hover(line, word, first, second)
    at(line, word)
    press("K")
    wait("hover " .. word, function()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(win).relative ~= "" then
          local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), " ")
          if text:find(first, 1, true) and text:find(second, 1, true) then
            vim.api.nvim_win_close(win, true)
            return true
          end
        end
      end
    end)
  end
  hover(16, "err", "AdmissionError", "enter")
  hover(8, "write_out", "write_out", "Writes all")
  hover(8, "greet", "greet", "str")
  at(8, "write_out")
  press("gd")
  wait("default layer body", function()
    return vim.bo.buftype == "nofile"
      and not vim.bo.modifiable
      and vim.fn.search("Default implementation: std.sys.SystemStdio", "nw") > 0
      and vim.fn.search("write_stdio(.Stdout", "nw") > 0
  end)
  at(vim.fn.search("IoError", "nw"), "IoError")
  press("gd")
  wait("bare error type", function()
    return vim.endswith(vim.api.nvim_buf_get_name(0), "/std.sys.IoError")
      and vim.fn.search("struct std.sys.IoError", "nw") > 0
  end)
  press("<C-o>")
  assert(vim.fn.search("write_stdio", "nw") > 0)
  vim.lsp.get_client_by_id(id):stop(true)
end
local ok, err = xpcall(run, debug.traceback)
vim.fn.delete(dir, "rf")
assert(ok, err)
if not probe then
  print("Blood navigation passed")
end
