local cli = require("bh.features.blood.cli")
local M = {}

function M.still_here()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(win)
  local tick, request = vim.b.changedtick, vim.b.blood_request
  return function()
    return vim.api.nvim_get_current_win() == win
      and vim.api.nvim_get_current_buf() == buf
      and vim.b.blood_request == request
      and vim.b.changedtick == tick
      and vim.deep_equal(pos, vim.api.nvim_win_get_cursor(win))
  end
end

function M.jump(pos)
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, pos)
  vim.cmd("normal! zv")
end

function M.hover(lines)
  vim.lsp.util.open_floating_preview(lines, "markdown", {
    border = "rounded",
    max_width = 88,
    focus_id = "blood-hover",
  })
end

function M.open(dir, name, preview)
  local current = M.still_here()
  local function show(data, err)
    if not current() then
      return
    end
    if not data or not data.text then
      vim.notify(err or "No Blood definition for " .. name, vim.log.levels.WARN)
      return
    end

    local uri = "blood://" .. vim.fn.sha256(dir):sub(1, 12) .. "/" .. (data.name or name)
    local buf = vim.uri_to_bufnr(uri)
    vim.b[buf].blood_root = dir
    vim.bo[buf].buftype = "nofile"
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].swapfile = false
    vim.fn.bufload(buf)
    vim.bo[buf].readonly = false
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(data.text, "\n", { plain = true }))
    vim.bo[buf].modifiable = false
    vim.bo[buf].readonly = true
    vim.lsp.util.show_document({ uri = uri }, "utf-8", { focus = true })
    vim.bo[buf].buflisted = false
    if vim.bo.filetype ~= "blood" then
      vim.bo.filetype = "blood"
    end
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end
  if preview then
    return show(preview)
  end
  cli.source(dir, name, show)
end

-- Map and show use the current project's compiler store. Query on demand,
-- rather than keeping a second index that can outlive a toolchain change.
function M.pick(dir, title, items)
  local preview_item, preview_data
  Snacks.picker.pick({
    title = title,
    items = items,
    format = "text",
    preview = function(ctx)
      preview_item, preview_data = nil, nil
      if ctx.item.file then
        return Snacks.picker.preview.file(ctx)
      end
      ctx.preview:reset()
      ctx.preview:set_lines({ ctx.item.text })
      local function selected()
        return not ctx.picker.closed and ctx.preview.item == ctx.item and ctx.preview.win:valid()
      end
      vim.defer_fn(function()
        if not selected() then
          return
        end
        cli.source(dir, ctx.item.name, function(data)
          if selected() and data and data.text then
            preview_item, preview_data = ctx.item, data
            ctx.preview:set_lines(vim.split(data.text, "\n", { plain = true }))
            ctx.preview:highlight({ ft = "blood" })
          end
        end)
      end, 120)
    end,
    confirm = function(picker, item)
      if item and item.file then
        return Snacks.picker.actions.jump(picker, item, {})
      end
      local data = item == preview_item and preview_data or nil
      local win = picker.main
      picker:close()
      if item then
        -- Let Snacks finish leaving insert mode and restoring the original
        -- window before capturing the cursor for an outstanding lookup.
        vim.schedule(function()
          if not win or vim.api.nvim_get_current_win() == win then
            M.open(dir, item.name, data)
          end
        end)
      end
    end,
  })
end

return M
