-- Run with --headless -c 'luafile tests/picker.lua' so input goes through
-- the real insert-mode mapping and Neovim's event loop.
local api = vim.api
local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
vim.opt.rtp:prepend(assert(vim.fs.root(here, "lazy-lock.json")))
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/site")
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/snacks.nvim")
vim.o.columns, vim.o.lines = 160, 42
local dir = vim.fn.tempname()
local function finish(err)
  vim.fn.delete(dir, "rf")
  if err then
    print(err)
    vim.cmd("cquit 1")
  end
  print("Blood picker Enter passed")
  vim.cmd("qa!")
end

local function start()
  require("snacks").setup({ picker = { enabled = true } })
  vim.fn.mkdir(dir)
  vim.fn.writefile({ 'Package { name: "scratch" }' }, dir .. "/package.blood")
  vim.fn.writefile({ "namespace scratch", "struct Node { value: i32 }" }, dir .. "/main.blood")
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/main.blood"))
  vim.bo.filetype = "blood"
  require("bh.features.blood").attach(api.nvim_get_current_buf())
  api.nvim_win_set_cursor(0, { 2, 8 })
  api.nvim_input(vim.keycode("<leader>cf"))
  local win = api.nvim_get_current_win()
  local preview, typed
  local stage = "opening Code Find"
  local function check()
    if preview then
      if not vim.endswith(api.nvim_buf_get_name(0), "/std.Box") then
        return
      end
      assert(api.nvim_get_current_win() == win)
      assert(vim.deep_equal(api.nvim_buf_get_lines(0, 0, -1, false), preview), "source differs from preview")
      assert(vim.bo.readonly and not vim.bo.modifiable, "source is not read-only")
      return true
    end
    local picker = Snacks.picker.get()[1]
    if not picker or vim.fn.mode() ~= "i" then
      return
    end
    if not typed then
      typed = true
      stage = "previewing std.Box"
      api.nvim_input("std.box")
      return
    end
    if not picker:current() or picker:current().name ~= "std.Box" or not picker.preview.win:valid() then
      return
    end
    local lines = api.nvim_buf_get_lines(picker.preview.win.buf, 0, -1, false)
    if #lines < 2 or not table.concat(lines, "\n"):find("struct std.Box<T>", 1, true) then
      return
    end
    preview = lines
    stage = "opening std.Box with Enter"
    api.nvim_input("<CR>")
  end
  local function step()
    local ok, done = pcall(check)
    if not ok then
      return finish(done)
    end
    if done then
      return finish()
    end
    vim.defer_fn(step, 25)
  end
  vim.defer_fn(function()
    finish("Timed out " .. stage .. ": " .. api.nvim_buf_get_name(0) .. " " .. vim.v.errmsg)
  end, 8000)
  step()
end
local ok, err = pcall(start)
if not ok then
  finish(err)
end
