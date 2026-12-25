-- Neovim scrolls virtual lines instead of wrapping them with the buffer.
local function wrap(line, width)
  if vim.fn.strdisplaywidth(line) <= width then
    return line
  end

  local rows, row = {}, ""
  for word in line:gmatch("%S+") do
    local next_row = row == "" and word or row .. " " .. word
    if row ~= "" and vim.fn.strdisplaywidth(next_row) > width then
      table.insert(rows, row)
      next_row = word
    end
    row = next_row

    -- Paths and identifiers may be wider than a split. Never split UTF-8 bytes.
    if vim.fn.strdisplaywidth(row) > width then
      local chars = vim.fn.split(row, [[\zs]])
      row = ""
      for _, char in ipairs(chars) do
        if row ~= "" and vim.fn.strdisplaywidth(row .. char) > width then
          table.insert(rows, row)
          row = ""
        end
        row = row .. char
      end
    end
  end
  table.insert(rows, row)
  return table.concat(rows, "\n")
end

local function format(diagnostic)
  local message = diagnostic.message
  if diagnostic.code then
    message = diagnostic.code .. ": " .. message
  end

  -- Virtual lines are shared by all splits showing this buffer. Leave six
  -- cells for Neovim's connector ("└──── ") after the diagnostic anchor.
  local width = math.huge
  for _, win in ipairs(vim.fn.win_findbuf(diagnostic.bufnr)) do
    local info = vim.fn.getwininfo(win)[1]
    local col = vim.fn.virtcol({ diagnostic.lnum + 1, diagnostic.col + 1 }, false, win)
    width = math.min(width, info.width - info.textoff - (col - 1) - 6)
  end
  if width < 2 or width == math.huge then
    return message
  end
  local lines = vim.split(message, "\n", { plain = true })
  for i, line in ipairs(lines) do
    lines[i] = wrap(line, width)
  end
  return table.concat(lines, "\n")
end

-- Neovim caches the formatted lines until diagnostics are shown again.
vim.api.nvim_create_autocmd({ "BufWinEnter", "WinResized" }, {
  callback = function(ev)
    local windows = ev.event == "WinResized" and vim.v.event.windows or { vim.api.nvim_get_current_win() }
    for _, win in ipairs(windows) do
      if vim.api.nvim_win_is_valid(win) then
        local buf = vim.api.nvim_win_get_buf(win)
        if next(vim.diagnostic.count(buf)) then
          vim.diagnostic.show(nil, buf)
        end
      end
    end
  end,
})

return { current_line = true, format = format }
