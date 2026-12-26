local cli = require("bh.features.blood.cli")
local ui = require("bh.features.blood.ui")
local api = vim.api
local keys = { gd = "definition", K = "hover", gr = "references", gI = "implementation" }

local function fake_client(t, key, scenario)
  local client = { offset_encoding = "utf-16" }
  local requests = {}
  function client:request(method, params, cb)
    assert(method == "textDocument/" .. keys[key], method)
    if key == "gr" then
      assert(params.context.includeDeclaration == false)
    end
    if scenario == "disconnect" then
      return false
    end
    table.insert(requests, cb)
    return true
  end
  t.patch(vim.lsp, "get_clients", function(opts)
    if opts.method == "textDocument/" .. keys[key] then
      return { client }
    end
    return {}
  end)
  t.patch(ui, "hover", function(lines)
    t.hover = lines
  end)
  t.patch(ui, "open", function(_, name)
    t.open = name
  end)
  t.patch(cli, "docs", function(_, _, cb)
    cb({ sig = "fallback" })
  end)
  t.patch(cli, "callers", function(_, _, _, cb)
    cb({ { name = "fallback", line = 0, file = "std/demo.blood" } })
  end)
  return requests
end

local function answer(key)
  if key == "K" then
    return { contents = { kind = "markdown", value = "native std.Show" } }
  end
  local pos = { line = 0, character = 0 }
  local loc = { uri = vim.uri_from_bufnr(0), range = { start = pos, ["end"] = pos } }
  return key == "gd" and loc or { loc }
end

return function(test, eq)
  for key in pairs(keys) do
    for _, scenario in ipairs({
      "native",
      "empty",
      "unsupported",
      "cancel",
      "disconnect",
      "error",
      "closed",
      "away-back",
      "moved",
      "edited",
      "switched",
      "superseded",
      "malformed",
    }) do
      test("provider/" .. key .. "/" .. scenario, function(t)
        t.edit("namespace scratch\nfn f(x: std.Show) {}")
        t.at("std.|Show")
        local requests = fake_client(t, key, scenario)
        if scenario == "unsupported" then
          t.patch(vim.lsp, "get_clients", function()
            return {}
          end)
        end
        t.press(key)
        local reply = requests[1]
        if vim.tbl_contains({ "empty", "unsupported", "malformed", "disconnect", "error" }, scenario) then
          if reply then
            reply(
              scenario == "error" and { code = -32603 } or nil,
              scenario == "malformed" and { unexpected = true } or {}
            )
          end
          if key == "gd" then
            eq(t.open, "std.Show")
          elseif key == "K" then
            eq(t.hover[2], "fallback")
          else
            assert(t.picked and t.picked.items[1], "expected compiler fallback")
            eq(t.picked.items[1].name, "fallback")
          end
          return
        end
        if scenario == "native" then
          reply(nil, answer(key))
          if key == "gd" then
            eq(api.nvim_win_get_cursor(0), { 1, 0 })
            eq(t.open, nil)
          elseif key == "K" then
            eq(t.hover[1], "native std.Show")
          else
            eq(t.picked.items[1].file, t.file)
            eq(t.picked.items[1].pos, { 1, 0 })
            eq(t.picked.title, key == "gr" and "References" or "Implementations")
          end
          return
        end
        local result = answer(key)
        if scenario == "edited" then
          api.nvim_buf_set_lines(0, -1, -1, false, { "// changed" })
        end
        if scenario == "moved" then
          t.at("fn |f")
        end
        if scenario == "closed" then
          api.nvim_buf_delete(t.buf, { force = true })
        end
        if scenario == "away-back" then
          t.at("fn |f")
          vim.cmd("doautocmd <nomodeline> CursorMoved")
          t.at("std.|Show")
        end
        if scenario == "switched" then
          api.nvim_set_current_buf(api.nvim_create_buf(false, true))
        end
        if scenario == "superseded" then
          t.press(key)
          eq(#requests, 2)
        end
        local before = api.nvim_get_current_buf()
        local cursor = api.nvim_win_get_cursor(0)
        local err = scenario == "cancel" and { code = vim.lsp.protocol.ErrorCodes.RequestCancelled } or nil
        reply(err, result)
        eq(api.nvim_get_current_buf(), before)
        eq(api.nvim_win_get_cursor(0), cursor)
        assert(not (t.open or t.picked or t.hover or t.notice), "stale response changed the UI")
      end)
    end
  end

  for _, key in ipairs({ "gd", "gr", "gI" }) do
    test("provider/" .. key .. "/multiple", function(t)
      t.edit("namespace scratch\nfn f(x: std.Show) {}")
      t.at("std.|Show")
      local requests = fake_client(t, key)
      t.press(key)
      local first = answer("gd")
      local second = vim.deepcopy(first)
      second.range.start = { line = 1, character = 3 }
      second.range["end"] = second.range.start
      requests[1](nil, { first, second })
      eq(#t.picked.items, 2)
      eq(t.picked.items[1].pos, { 1, 0 })
      eq(t.picked.items[2].pos, { 2, 3 })
    end)
  end

  test("provider/gd/restart", function(t)
    t.edit("namespace scratch\nfn f(x: std.Show) {}")
    t.at("std.|Show")
    local old = fake_client(t, "gd")
    t.press("gd")
    local fresh = fake_client(t, "gd")
    t.press("gd")
    fresh[1](nil, {})
    eq(t.open, "std.Show")
    old[1](nil, answer("gd"))
    eq(api.nvim_win_get_cursor(0), { 2, 12 })
  end)

  test("provider/gd/no-parser", function(t)
    t.edit("namespace scratch\nfn f(x: std.Show) {}")
    t.at("std.|Show")
    local requests = fake_client(t, "gd")
    t.patch(vim.treesitter, "get_parser", function()
      return nil, "missing parser"
    end)
    t.press("gd")
    requests[1](nil, answer("gd"))
    eq(api.nvim_win_get_cursor(0), { 1, 0 })
  end)

  test("provider/gr/text-only", function(t)
    t.edit("namespace scratch\nfn f(x: std.Show) {}")
    t.at("std.|Show")
    local requests = fake_client(t, "gr")
    t.patch(cli, "callers", function(_, _, _, cb)
      cb({})
    end)
    t.press("gr")
    requests[1](nil, {})
    eq(t.picked.title, "Blood usages (text matches)")
    eq(t.picked.cwd, t.dir)
    eq(t.picked.glob, "*.blood")
  end)

  -- Synchronous transport stub keeps malformed replies and exceptions in
  -- this case's protected call instead of leaking into the next test.
  for _, case in ipairs({
    { "not-found", 1, '{"ok":false,"error":"not_found"}', false },
    { "invalid-json", 0, "[", true },
    { "timeout", 124, "", true },
    { "nonzero", 1, "{}", true },
    { "missing-file", 0, '[{"name":"scratch.f"}]', true },
    { "wrong-schema", 0, '{"other":true}', true },
    { "missing-executable", nil, nil, true },
  }) do
    test("cli/" .. case[1], function(t)
      t.patch(vim, "schedule_wrap", function(cb)
        return cb
      end)
      t.patch(vim, "system", function(cmd, opts, cb)
        assert(opts.cwd == t.dir and opts.timeout > 0 and cmd[#cmd] == "--json")
        eq(opts.env.BLOOD_TOOLCHAIN_AUTO, "0")
        if not case[2] then
          error("ENOENT")
        end
        cb({ code = case[2], stdout = case[3], stderr = "" })
      end)
      local calls = 0
      cli.symbols(t.dir, "Workspace", nil, function(items, err)
        calls = calls + 1
        eq(#items, 0)
        eq(not not err, case[4])
      end)
      eq(calls, 1)
    end, { "transport" })
  end

  test("async/closed-preview", function(t)
    local deferred, request
    t.patch(vim, "defer_fn", function(fn)
      deferred = fn
    end)
    t.patch(cli, "source", function(_, _, cb)
      request = cb
    end)
    ui.pick(t.dir, "preview", { { name = "std.Show", text = "std.Show" } })
    local item = t.picked.items[1]
    local renders = 0
    local preview = {
      item = item,
      reset = function() end,
      set_lines = function()
        renders = renders + 1
      end,
      win = {
        valid = function()
          return true
        end,
      },
      highlight = function() end,
    }
    local picker = {}
    t.picked.preview({ preview = preview, item = item, picker = picker })
    deferred()
    picker.closed = true
    request({ text = "stale" })
    eq(renders, 1)
  end, { "ui" })
  test("async/out-of-order-preview", function(t)
    local pending = {}
    t.patch(vim, "defer_fn", function(fn)
      fn()
    end)
    t.patch(cli, "source", function(_, name, cb)
      pending[name] = cb
    end)
    ui.pick(t.dir, "preview", {})
    local result
    local preview = {
      reset = function() end,
      win = {
        valid = function()
          return true
        end,
      },
      set_lines = function(_, lines)
        result = lines[1]
      end,
      highlight = function() end,
    }
    for _, name in ipairs({ "first", "second" }) do
      preview.item = { name = name, text = name }
      t.picked.preview({ preview = preview, item = preview.item, picker = {} })
    end
    pending.second({ text = "new" })
    pending.first({ text = "old" })
    eq(result, "new")
  end, { "ui" })
end
