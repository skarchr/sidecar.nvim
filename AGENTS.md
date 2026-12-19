# AGENTS.md

Guidance for AI coding agents (and humans) working on `sidecar.nvim`.

This repository follows the conventions of
[nvim-best-practices-plugin-template](https://github.com/ColinKennedy/nvim-best-practices-plugin-template)
and [nvim-best-practices](https://github.com/lumen-oss/nvim-best-practices). When in doubt, match
the existing code.

## Project layout

```
plugin/sidecar.lua              -- Runs at startup. Registers :Sidecar and <Plug> mappings only.
lua/sidecar/init.lua            -- Public API. Everything else is private.
lua/sidecar/types.lua           -- LuaCATS annotations (@meta). Never required at runtime.
lua/sidecar/health.lua          -- :checkhealth sidecar
lua/sidecar/_core/              -- Private helpers (configuration, shared utilities).
lua/sidecar/_commands/{name}/   -- One folder per subcommand. Implementation lives here.
spec/                           -- busted unit tests. spec/minimal_init.lua is the test bootstrap.
doc/sidecar.txt                 -- Vim help (:help sidecar).
agents/skills/sidecar-comments/ -- Agent skill for users' agents: write review comments to comments.json.
```

Modules whose names start with `_` are private. Users must only rely on `require("sidecar")`.

## Verifying changes

Run these before considering a task done:

```sh
make test          # busted unit tests (needs: luarocks install busted)
make luacheck      # lint
make check-stylua  # formatting (use `make stylua` to fix)
make llscheck      # type check (needs llscheck + lua-language-server)
```

- Never disable, skip, or delete a failing test to make a run pass. Fix the code or the test.
- If a tool is not installed, say so in your report instead of claiming the check passed.
- Every behavior change needs a test in `spec/`.

## Startup and loading

- **Keep `plugin/sidecar.lua` tiny.** It runs on every Neovim startup. Only define commands,
  `<Plug>` mappings, and autocommands there. `require` implementation modules *inside* callbacks
  so they load on first use.
- **Guard against double-loading** with `vim.g.loaded_sidecar`.
- **Don't require a `setup()` call.** The plugin must work with zero configuration. `setup()` is
  optional and only overrides settings.
- **Don't make users lazy-load the plugin.** Lazy loading is the plugin's job, not the plugin
  manager's.

## Configuration

- Users configure the plugin with `vim.g.sidecar_configuration` (read on first use) or
  `require("sidecar").setup({...})`. Both go through `lua/sidecar/_core/configuration.lua`.
- Add every new option to `M.DEFAULTS` in `configuration.lua`, to the `sidecar.Configuration*`
  classes in `types.lua`, and to `doc/sidecar.txt`.
- Merge user settings over defaults with `vim.tbl_deep_extend("force", ...)`. User values win;
  missing keys fall back to defaults.
- Call `configuration.initialize_data_if_needed()` before reading `configuration.DATA`.
- Validate options in `health.lua` (`M.get_issues`) so `:checkhealth sidecar` reports mistakes.
  Add a spec for each new validation rule.

## Commands

- **One top-level command with subcommands** (`:Sidecar {subcommand} ...`), not a separate
  `:SidecarFoo` per feature. This keeps the command namespace clean and discoverable.
- Every subcommand provides completion when it takes arguments.
- Unknown subcommands and bad arguments report an error with `vim.notify(..., vim.log.levels.ERROR)`
  that names the command and the bad input.

To add a subcommand `foo`:

1. Create `lua/sidecar/_commands/foo/runner.lua` with the implementation.
1. Expose it in `lua/sidecar/init.lua` (e.g. `M.run_foo(...)`) so it is usable from Lua.
1. Register it in the `_SUBCOMMANDS` table in `plugin/sidecar.lua`, calling the public API.
1. Add any options to the configuration (see above).
1. Document it under `COMMANDS` in `doc/sidecar.txt` with a `*:Sidecar-foo*` tag.
1. Add specs for the API function and the `:Sidecar foo` command.

## Keymaps

- **Never create default key mappings** that users did not ask for. Provide `<Plug>(SidecarXxx)`
  mappings and document how to bind them.
- Give every mapping a `desc`.
- Buffer-local mappings (e.g. inside a plugin window) must use `buffer = bufnr`.

## Public API

- Only `lua/sidecar/init.lua` is public. Keep it small and stable.
- Commands and `<Plug>` mappings call the public API; they must not reach into private modules.
- Treat any change to the public API, commands, mappings, or configuration keys as a
  potential breaking change. Follow [Semantic Versioning](https://semver.org/).
- Note every user-visible change under `## [Unreleased]` in `CHANGELOG.md`, and mark breaking
  changes as such.

## Agent skill

- `agents/skills/sidecar-comments/SKILL.md` is for users' agents, not for working on this repository. It tells
  them to write `<git-dir>/sidecar/comments.json` directly, so that file's format is a public contract.
- Any change to the format of `comments.json` must update SKILL.md (its schema and its ```json example) and keep
  `spec/sidecar/skill_spec.lua` passing. Treat it as a potentially breaking change.
- Keep the skill valid under the [Agent Skills specification](https://agentskills.io/specification): `name` matches
  the directory, `description` says what it does and when to use it, and SKILL.md stays under 500 lines.

## Lua style

- Formatting is enforced by `stylua` (`.stylua.toml`): 4-space indent, 120 columns, double quotes,
  parentheses on every call.
- Annotate every function with [LuaCATS](https://luals.github.io/wiki/annotations/) (`---@param`,
  `---@return`) and a one-line `---` summary. Shared classes go in `lua/sidecar/types.lua`
  under the `sidecar.` prefix.
- Every module returns a local table `M`. No globals, no side effects at require time.
- Module-level constants are `UPPER_CASE`; private module-level values start with `_`.
- Prefer `vim.api.*` and `vim.fn.*` over `vim.cmd` strings.
- Prefer the boring solution. Avoid abstractions until there are at least two callers.

## Error handling

- Fail fast with messages that say what went wrong and include the offending value.
- Report user-facing errors with `vim.notify` and an explicit `vim.log.levels.*`. Don't use
  `print` or `error()` for problems the user caused.
- Don't swallow errors. If you `pcall`, handle or report the failure.

## Testing

- Tests use [busted](https://lunarmodules.github.io/busted/) run inside Neovim
  (`.busted` sets `lua = "nvim -u NONE -U NONE -N -i NONE -l"`), so the full `vim` API is available.
- Put specs in `spec/sidecar/*_spec.lua`.
- Reset shared state in `before_each` (`configuration.reset()`, `vim.g.sidecar_configuration = nil`).
- When you stub a `vim.*` function (e.g. `vim.notify`), restore it in `after_each`.
- Test through the public surface: the API in `init.lua`, `:Sidecar` commands, and `<Plug>`
  mappings.

## Documentation

- Every command, mapping, public function, and configuration option is documented in
  `doc/sidecar.txt` with a help tag. Check tags with `nvim --headless -c "helptags doc" -c q`
  (then delete the generated `doc/tags`; it is git-ignored).
- Keep `README.md` in sync: installation, a usage table, and development commands.
- Don't link to help tags that don't exist.

## Health checks

- `:checkhealth sidecar` must report configuration problems and missing external dependencies
  (executables, optional plugins, minimum Neovim version) with `vim.health.error` or
  `vim.health.warn`.
- Keep health checks side-effect free and fast.

## Releasing

Pushing a `v*` tag runs `.github/workflows/release.yml`. It runs the tests and lint, then publishes a GitHub release
whose notes are that version's section of `CHANGELOG.md`. The workflow fails if that section is missing.

1. In `CHANGELOG.md`, rename `## [Unreleased]` to `## [X.Y.Z] - YYYY-MM-DD`, add an empty `## [Unreleased]` above
   it, and update the link references at the bottom.
1. Commit that change on `main` and push it.
1. Tag that commit and push the tag: `git tag vX.Y.Z && git push origin vX.Y.Z`.
