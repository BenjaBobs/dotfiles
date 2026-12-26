# Blood navigation

Run from `lua/bh/features/blood/` in your Neovim config. These headless
scripts use temporary projects and `blood` on PATH. None runs at startup.
The matrix and regression suite need the Blood Tree-sitter parser in
Neovim's data `site` directory or on `runtimepath` (add `--cmd 'set
rtp^=/path/to/runtime'` before `-l` for a runtime containing `parser/blood.so`).

```sh
nvim --clean -l tests/run.lua
nvim --clean -l tests/run.lua /dirty
nvim --clean -l tests/run.lua live/references
```

The optional filter is a literal substring of the case ID. No matches or
any failure gives a nonzero exit. `known-failures.txt` lists outstanding failures, one case ID per line.
An empty file means every case is expected to pass. `FAIL` is still failing, `NEW FAIL` is
outside that list, and `FIXED` passed despite being listed. Counts apply to
the selected cases. Review the error text too: IDs cannot detect a different
failure within an already failing case. Remove IDs after confirming a fix;
don't regenerate the list to make regressions disappear.

## Matrix contract

Editor cases run against a saved file, a modified file with different disk
contents (`dirty`), and a named buffer with no file (`new`). Expect the same
live destination or content in all three. If a provider cannot answer, a
miss is safer than a stale jump, but still fails a positive lookup test.
Disk format, edit-only transitions, transport and preview cases run only in
the states relevant to them.

| Suite | Coverage |
| --- | --- |
| `syntax.lua` | Qualified names, constructors, shadowing, catch scopes, precise reference sites and outline positions |
| `providers.lua` | Simulated LSP precedence, cancellation, stale replies, malformed responses, CLI errors, preview ordering and closure |
| `integration.lua` | Project roots, paths with spaces, multiple buffers, actual mappings, live LSP and CLI, Code Find and source bodies |

Snacks is captured at the picker boundary, not rendered. These tests are not
UI or latency benchmarks. Synthetic provider responses isolate fallback
policy from the installed compiler's capabilities.

## Companion checks

- `nvim --clean --headless -c 'luafile tests/picker.lua'` uses the real Snacks
  picker and insert-mode Enter to check that Code Find opens the previewed
  `std.Box` source read-only in the original window. It needs Snacks on
  `runtimepath` or installed under Neovim's data `lazy/snacks.nvim` directory.

- `nvim --clean -l tests/blood-navigation.lua` checks the mapped behavior with a
  real compiler, LSP and installed Blood parser. It captures Snacks picker inputs
  instead of opening the UI. Simulated native replies cover precedence, empty
  results, cancellation and cursor movement.
- `nvim --clean -l tests/blood-navigation.lua --probe` tests the raw LSP and CLI,
  without the plugin or parser. Missing capabilities are observations, not test
  failures. REVIEW means a destination was returned but needs manual inspection.

## Retiring fallbacks

After upgrading Blood, compare the probe with the behavior suite. A PASS on
one fixture is a reason to try removing a fallback, not proof it is redundant.
Keep the behavior check; adjust assertions that assume a particular provider.

| Native behavior to verify | Code to revisit in `lua/bh/features/blood/` |
| --- | --- |
| Correct enum variant, field and shorthand destinations | `resolve.enum_fix` and `syntax.constructor_definition` |
| Correct catch type and operation documentation | `syntax.catch_hover` and the member check in `resolve.hover` |
| Definitions include browsable stdlib source | CLI branch of `resolve.definition`; keep store browsing for Code Find |
| Service operations include the default body | Layer lookup in `cli.source` and `syntax.layer_method` |
| References and implementations work for project and library symbols | Compiler and text fallbacks in `resolve.related` |
| CLI can inspect live buffers | `syntax.modified` and the overlay in `cli.lua` |
| Store queries work without a saved project source | Temporary package retry in `cli.query` |
| CLI caller locations point to uses, not enclosing functions | `syntax.references` and its call in `symbols.callers` |

The file, workspace and standard library searches are explicit compiler
browsers. They do not depend on LSP capability flags.
