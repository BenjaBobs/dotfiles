-- Called by blood-navigation.lua --probe. Do not load any bh modules here:
-- these checks must report the installed server's behavior without fallbacks.
return function(client, at)
  print(vim.trim(vim.system({ "blood", "--version" }):wait().stdout))
  local function probe(label, method, line, word, expected)
    method = "textDocument/" .. method
    if not client:supports_method(method, 0) then
      print("UNSUPPORTED", label)
      return
    end
    at(line, word)
    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    if method == "textDocument/references" then
      params.context = { includeDeclaration = false }
    end
    local reply, err = client:request_sync(method, params, 3000, 0)
    if not reply or reply.err then
      print("ERROR", label, err or reply.err.message)
      return
    end
    local result = reply.result
    if type(result) ~= "table" or not next(result) then
      print("EMPTY", label)
      return
    end
    if result.contents then
      local text = table.concat(vim.lsp.util.convert_input_to_markdown_lines(result.contents), "\n")
      print(text:find(expected, 1, true) and "PASS" or "INCOMPLETE", label)
      return
    end
    local loc = result[1] or result
    local range = loc.targetSelectionRange or loc.range
    local uri = loc.targetUri or loc.uri
    if not expected then
      print("REVIEW", label, uri or "unknown destination")
      return
    end
    local row = range and range.start.line + 1
    local text = row and vim.fn.getline(row) or ""
    local col = row and vim.str_byteindex(text, client.offset_encoding, range.start.character, false)
    local correct = uri == vim.uri_from_bufnr(0)
      and row == expected
      and text:sub(col + 1):match("^[%w_]+") == word:match("^[%w_]+")
    print(correct and "PASS" or "INCOMPLETE", label, "line", row)
  end

  probe("local function", "definition", 12, "print_greeting", 7)
  probe("stdlib operation", "definition", 8, "write_out")
  probe("enum variant", "definition", 39, "InvalidAge", 25)
  probe("variant field", "definition", 39, "invalidAge", 25)
  probe("shorthand field", "definition", 40, "age }", 24)
  probe("catch hover", "hover", 16, "err", "AdmissionError")
  probe("operation hover", "hover", 8, "write_out", "write_out")
  probe("references", "references", 3, "greet", 8)
  probe("implementation", "implementation", 12, "print_greeting", 7)
  print(client:supports_method("textDocument/formatting", 0) and "ADVERTISED" or "UNSUPPORTED", "formatting")
  local result = vim.system({ "blood", "show", "std.sys.Stdio.write_out", "--json" }, { cwd = client.root_dir }):wait()
  local data = result.code == 0 and vim.json.decode(result.stdout)
  print(
    data and data.text and data.text:find("write_stdio", 1, true) and "PASS" or "INCOMPLETE",
    "CLI default layer body"
  )
end
