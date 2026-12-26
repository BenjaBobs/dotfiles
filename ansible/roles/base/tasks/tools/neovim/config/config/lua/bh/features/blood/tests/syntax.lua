local symbols = require("bh.features.blood.symbols")
local syntax = require("bh.features.blood.syntax")
local api = vim.api

return function(test, eq)
  for _, example in ipairs({
    { "qualified", "std.sys.Stdio.|write_out(bytes)", "std.sys.Stdio.write_out" },
    { "owner", "std.sys.|Stdio.write_out(bytes)", "std.sys.Stdio" },
    { "namespace", "std.|sys.Stdio.write_out(bytes)", "std.sys.Stdio.write_out" },
    { "chain", "std.sys.Stdio.|write_out(bytes).next()", "std.sys.Stdio.write_out" },
    { "separator", "std..|Show" },
    { "generic", "std.|Vec<i32>", "std.Vec" },
    { "unicode-tab", 'let s = "λ";\tstd.|Show', "std.Show" },
    { "empty", "  | " },
    { "incomplete", "std.| " },
    { "local", "let |value = 1" },
    { "prefix", "notstd.|Show" },
    { "comment", "// std.|Show" },
    { "string", '"std.|Show"' },
    { "interpolation", '"result: ${std.|Show}"', "std.Show" },
  }) do
    test("symbol/" .. example[1], function(t)
      t.edit((example[2]:gsub("|", "")))
      t.at(example[2])
      eq(symbols.at_cursor(), example[3])
    end)
  end

  local enum = [[namespace scratch
enum First { Bad { code: i32 } }
enum Second { Bad { code: i32 } }
struct Bad { code: i32 }
fn f(code: i32) fails { Second } {
    fail Second.Bad { code: code }
}]]
  for _, example in ipairs({
    { "enum", "fail |Second", "enum |Second" },
    { "variant", "Second.|Bad", "enum Second { |Bad" },
    { "label", "{ |code: code", "enum Second { Bad { |code" },
    { "value", "code: |code }" },
  }) do
    test("constructor/" .. example[1], function(t)
      t.edit(enum)
      local expected = example[3] and t.at(example[3])
      t.at(example[2])
      eq(syntax.constructor_definition(), expected)
    end)
  end
  test("constructor/shorthand", function(t)
    t.edit((enum:gsub("code: code", "code")))
    local field = t.at("enum Second { Bad { |code")
    t.at("Second.Bad { |code }")
    local pos, _, shorthand = syntax.constructor_definition()
    eq(pos, field)
    eq(shorthand, true)
  end)
  test("constructor/incomplete-neighbor", function(t)
    t.edit(enum .. "\nfn unfinished(")
    local dest = t.at("enum Second { |Bad")
    t.at("Second.|Bad")
    eq(syntax.constructor_definition(), dest)
  end)

  local head = "namespace scratch\nfn greet() {}\nfn caller() {\n"
  for _, example in ipairs({
    { "multiple", "    greet(); greet()", { { 4, 4 }, { 4, 13 } } },
    { "interpolation", '    log("${greet()}")', { { 4, 11 } } },
    { "nested", "    use(greet())", { { 4, 8 } } },
    { "comment-string", '    greet(); log("greet") // greet()', { { 4, 4 } } },
    { "qualified-other", "    greet(); other.greet()", { { 4, 4 } } },
    { "shadow-use", "    let greet = greet(); use(greet)", { { 4, 16 } } },
    { "same-namespace", "    scratch.greet(); other.greet()", { { 4, 12 } } },
    { "shadow", "    greet(); let greet = 1", { { 4, 4 } } },
    { "recursive", "    caller()", { { 4, 4 } }, "caller" },
    { "unicode", '\tlog("λ"); greet()', { { 4, 12 } } },
  }) do
    test("references/" .. example[1], function(t)
      t.edit(head .. example[2] .. "\n}")
      local entry = { name = "scratch.caller", line = 3 }
      eq(syntax.references(t.file, entry, "scratch." .. (example[4] or "greet"), {}), example[3])
    end)
  end
  test("references/shifted", function(t)
    local disk = head .. "    greet()\n}"
    t.edit("\n\n" .. disk, disk)
    local entry = { name = "scratch.caller", line = 3 }
    eq(syntax.references(t.file, entry, "scratch.greet", {}), { { 6, 4 } })
  end, { "dirty" })
  test("references/deleted", function(t)
    t.edit(head .. "}", head .. "    greet()\n}")
    local entries = { { name = "scratch.caller", file = "main.blood", line = 3 } }
    eq(#symbols.callers(t.dir, "scratch.greet", false, entries), 0)
  end, { "dirty" })

  local calls = [[namespace scratch
fn one() fails { First } {}
fn two() fails { Second } {}
fn example() {
    try { %s } catch { failure => {} }
}]]
  for _, example in ipairs({
    { "multiple", "one()?; two()?", { "one() fails { First }", "two() fails { Second }" } },
    { "duplicate", "one()?; one()?", { "one() fails { First }" } },
    { "nested", "one()?; try { two()? } catch { inner => {} }", { "one() fails { First }" } },
  }) do
    test("catch/" .. example[1], function(t)
      t.edit(calls:format(example[2]))
      t.at("|failure =>")
      local binding, failures = syntax.catch_hover()
      eq(binding, "failure")
      eq(failures, example[3])
    end)
  end
  test("catch/shadow", function(t)
    t.edit((calls:format("one()?"):gsub("failure => {}", "failure => { let failure = 1 }")))
    t.at("let |failure")
    eq(syntax.catch_hover(), nil)
  end)
  test("outline/new-symbol", function(t)
    t.edit(head .. "}", "namespace scratch")
    eq(syntax.outline_position(t.file, { name = "scratch.caller" }), { 3, 0 })
  end)
  test("outline/removed-symbol", function(t)
    t.edit("namespace scratch", head .. "}")
    eq(syntax.outline_position(t.file, { name = "scratch.caller" }), nil)
  end, { "dirty" })
end
