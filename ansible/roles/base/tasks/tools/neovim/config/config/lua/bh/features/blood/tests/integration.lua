local api = vim.api
local resolve = require("bh.features.blood.resolve")
local symbols = require("bh.features.blood.symbols")
local blood = require("bh.features.blood")

return function(test, eq, wait)
  local fixture = [[namespace scratch
pub fn greet() -> str { "hi" }
pub fn caller() -> str { greet() }]]
  test("project/workspace-root", function(t)
    t.write("workspace.blood", 'Workspace { members: ["app"] }')
    t.write("app/package.blood", 'Package { name: "scratch" }')
    t.edit(fixture, nil, "app/main.blood")
    eq(resolve.project_root(t.buf), t.dir)
  end)
  test("project/no-manifest", function(t)
    vim.fn.delete(t.dir .. "/package.blood")
    t.edit(fixture)
    eq(resolve.project_root(t.buf), nil)
  end)
  test("project/reattach", function(t)
    t.edit(fixture)
    blood.attach(t.buf)
    local keys = vim.b.lsp_keymap_overrides
    for _, k in ipairs({ "gd", "gI", "K", "gr", "<leader>fs", "<leader>fS", "<leader>cf" }) do
      assert(keys[k] and vim.fn.maparg(k, "n", false, true).buffer == 1, k)
    end
    api.nvim_set_current_buf(api.nvim_create_buf(false, true))
    eq(vim.b.lsp_keymap_overrides, nil)
  end)
  test("project/crlf", function(t)
    t.write("main.blood", fixture:gsub("\n", "\r\n") .. "\r")
    vim.cmd.edit(vim.fn.fnameescape(t.dir .. "/main.blood"))
    eq(vim.bo.fileformat, "dos")
    eq(
      require("bh.features.blood.syntax").outline_position(t.dir .. "/main.blood", { name = "scratch.caller" }),
      { 3, 0 }
    )
  end, { "saved" })
  test("project/other-file", function(t)
    local path = t.write("other.blood", "namespace scratch\nfn another() -> str { greet() }")
    t.edit(fixture)
    local items =
      symbols.callers(t.dir, "scratch.greet", false, { { file = "other.blood", line = 2, name = "scratch.another" } })
    eq(items[1].file, path)
    eq(items[1].pos, { 2, 22 })
  end)
  test("project/live-other-buffer", function(t)
    t.edit("\n" .. fixture, fixture, "other.blood")
    local other = t.file
    t.edit("namespace scratch\nfn main() { caller() }")
    local items = symbols.callers(t.dir, "scratch.greet", false, {
      { file = "other.blood", line = t.mode == "saved" and 4 or 3, name = "scratch.caller" },
    })
    eq(#items, 1)
    eq(items[1].file, other)
    eq(items[1].pos, { 4, 25 })
  end)
  test("project/ambiguous-name", function(t)
    t.edit(fixture)
    local cli = require("bh.features.blood.cli")
    local choices
    t.patch(cli, "symbols", function(_, _, _, cb)
      cb({ { name = "a.greet" }, { name = "b.greet" } })
    end)
    t.patch(vim.ui, "select", function(items, _, cb)
      choices = items
      cb(nil)
    end)
    t.at("{ |greet()")
    t.press("gr")
    eq(choices, { "a.greet", "b.greet" })
    eq(t.picked, nil)
  end)

  local sample =
    table.concat(vim.fn.readfile(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)) .. "/navigation.blood"), "\n")
  for _, case in ipairs({
    { "variant", "gd", "AdmissionError.|InvalidAge", "    |InvalidAge { invalidAge: i32" },
    { "label", "gd", "InvalidAge { |invalidAge: age", "    InvalidAge { |invalidAge: i32" },
    { "shorthand", "gd", "TooYoung { |age }", "    TooYoung { |age: i32" },
    { "function-body", "gI", "    |print_greeting()?", "fn |print_greeting" },
  }) do
    test("live/" .. case[1], function(t)
      t.edit("\n" .. sample, sample)
      t.start()
      local dest = t.at(case[4])
      local start = t.at(case[3])
      t.press(case[2])
      wait(case[1], function()
        return t.notice or t.picked or not vim.deep_equal(api.nvim_win_get_cursor(0), start)
      end)
      eq(api.nvim_get_current_buf(), t.buf)
      eq(api.nvim_win_get_cursor(0), dest)
    end)
  end
  for _, case in ipairs({
    { "catch", "|err =>", "AdmissionError", "enter" },
    { "operation", "Stdio.|write_out", "write_out", "Writes all" },
    { "local", "write_out(|greet", "greet", "str" },
  }) do
    test("live/hover-" .. case[1], function(t)
      t.edit(sample, "namespace scratch")
      t.start()
      t.patch(require("bh.features.blood.ui"), "hover", function(lines)
        t.hover = table.concat(lines, "\n")
      end)
      t.at(case[2])
      t.press("K")
      wait(case[1], function()
        return t.hover or t.notice
      end)
      assert(t.hover and t.hover:find(case[3], 1, true) and t.hover:find(case[4], 1, true), t.hover or t.notice)
    end)
  end
  test("live/cross-file-catch", function(t)
    t.write("other.blood", "namespace scratch\nenum Trouble { Broken }\npub fn other() fails { Trouble } {}")
    t.edit("namespace scratch\nfn example() { try { other()? } catch { failure => {} } }")
    t.start()
    t.patch(require("bh.features.blood.ui"), "hover", function(lines)
      t.hover = table.concat(lines, "\n")
    end)
    t.at("|failure =>")
    t.press("K")
    wait("cross-file failure", function()
      return t.hover or t.notice
    end)
    assert(t.hover and t.hover:find("Trouble", 1, true), t.hover or t.notice)
  end)
  test("live/other-signature", function(t)
    t.edit(
      "namespace scratch\npub fn other() fails { Trouble } {}",
      "namespace scratch\npub fn other() {}",
      "other.blood"
    )
    t.edit("namespace scratch\nenum Trouble { Broken }")
    local entries
    require("bh.features.blood.cli").symbols(t.dir, "Project", nil, function(result)
      entries = result
    end)
    wait("signatures", function()
      return entries
    end)
    for _, entry in ipairs(entries) do
      if entry.name == "scratch.other" then
        assert(entry.sig:find("fails { Trouble }", 1, true), entry.sig)
        return
      end
    end
    error("missing current signature")
  end)
  test("live/service-body", function(t)
    t.edit(sample)
    t.at("Stdio.|write_out")
    t.press("gd")
    wait("service", function()
      return t.notice or api.nvim_get_current_buf() ~= t.buf
    end)
    eq(vim.bo.buftype, "nofile")
    eq(vim.bo.modifiable, false)
    local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert(text:find("std.sys.SystemStdio", 1, true) and text:find("write_stdio(.Stdout", 1, true))
  end)
  test("live/code-find", function(t)
    t.edit(fixture)
    t.press("<leader>cf")
    wait("stdlib", function()
      return t.picked or t.notice
    end)
    assert(t.picked, t.notice)
    for _, item in ipairs(t.picked.items) do
      if item.name == "std.Show" then
        t.picked.confirm({ close = function() end }, item)
        wait("trait", function()
          return t.notice or api.nvim_get_current_buf() ~= t.buf
        end)
        eq(vim.bo.modifiable, false)
        assert(vim.fn.search("trait std\\.Show", "nw") > 0)
        return
      end
    end
    error("missing std.Show")
  end)
  test("live/definition", function(t)
    t.edit(fixture, "namespace scratch\nfn previous() {}")
    t.start()
    t.at("{ |greet()")
    t.press("gd")
    wait("local definition", function()
      return vim.fn.line(".") == 2 or t.notice
    end)
    eq(vim.fn.line("."), 2)
    eq(vim.fn.expand("<cword>"), "greet")
  end)
  test("live/references", function(t)
    t.edit("\n\n" .. fixture, fixture)
    t.at("fn |greet")
    t.press("gr")
    wait("callers", function()
      return t.picked or t.notice
    end)
    assert(t.picked and t.picked.items, t.notice or "no live callers")
    eq(#t.picked.items, 1)
    eq(t.picked.items[1].file, t.file)
    eq(t.picked.items[1].pos, { 5, 25 })
  end)
  for _, key in ipairs({ "fs", "fS" }) do
    test("live/" .. key .. "-renamed", function(t)
      t.edit(fixture, (fixture:gsub("caller", "previous")))
      t.press("<leader>" .. key)
      wait("outline", function()
        return t.picked or t.notice
      end)
      assert(t.picked and t.picked.items, t.notice or "no live outline")
      local names = {}
      for _, item in ipairs(t.picked.items) do
        names[item.name] = true
      end
      assert(names["scratch.caller"], "current declaration missing")
      assert(not names["scratch.previous"], "stale declaration still listed")
    end)
  end
end
