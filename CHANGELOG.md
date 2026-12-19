# Changelog

All notable changes to sidecar.nvim are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project follows
[Semantic Versioning](https://semver.org/). The public surface is the Lua API in `require("sidecar")`, the
`:Sidecar` commands, the `<Plug>` mappings, the configuration keys, and the `comments.json` format the agent skill
writes.

## [Unreleased]

## [0.1.0] - Unreleased

First public release. Requires Neovim 0.11+ and `git`.

### Added

- `:Sidecar review` to review uncommitted changes, `:Sidecar review {rev}` to review everything since a commit, and
  `:Sidecar review pick` to choose that commit.
- A checklist of changed files in a sidebar, the quickfix list, trouble.nvim, or the snacks.nvim picker. Reviewed
  marks stay until a file's content changes, and can optionally stage the file.
- An inline diff that shows every hunk of a file at once, with deleted lines as virtual lines.
- `:Sidecar search` to find changed files by path or grep every changed line, removed lines included.
- Review comments with `major`, `minor`, `nit`, and `private` severities, an overall review summary, and
  `:Sidecar export` to copy them as feedback for the agent.
- The `sidecar-comments` agent skill, which lets a coding agent leave its review as sidecar comments.
- `<Plug>` mappings for every command, `require("sidecar").status()` for statuslines, and `:checkhealth sidecar`.

[Unreleased]: https://github.com/skarchr/sidecar.nvim/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/skarchr/sidecar.nvim/releases/tag/v0.1.0
