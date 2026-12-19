# sidecar.nvim

Review an AI agent's changes without leaving Neovim.

![A review in progress: the checklist of changed files in the sidebar on the right, the inline diff of the current
file, a saved comment drawn under the code, and the editor of a new comment.](docs/screenshots/sidebar.png)

- **Checklist**: every changed, added, deleted, renamed and untracked file in a sidebar (or the quickfix list,
  [trouble.nvim](https://github.com/folke/trouble.nvim), or the [snacks.nvim](https://github.com/folke/snacks.nvim)
  picker). Reviewed files stay checked until their content changes.
- **Inline diff**: every hunk of a file at once. Deleted lines show as virtual lines above the new code and stay
  visible while you move.
- **Search**: find changed files by path, or grep every line of them as plain text, including the lines that were
  removed and the lines of deleted files.
- **Comments**: notes attached to a file, a line range and a column, drawn in a box under the code with a `c` in the
  sign column. Rate them `major` (red border), `minor` (yellow), or `nit` (the default), and group them by severity in
  the sidebar. Export them all as one block to paste into the agent. Mark a comment `private` to keep it as a reminder
  for yourself: it is never exported.
- **Branch review**: compare with any commit instead of `HEAD`, e.g. `:Sidecar review main` to review a whole feature
  branch, committed or not.

Changes are compared to `HEAD` (staged, unstaged and untracked). Review data is stored in the repository's git
directory, so it never shows up in `git status` and every worktree has its own.

## Requirements

- Neovim 0.11+
- `git`
- Optional:
  - [mini.icons](https://github.com/echasnovski/mini.icons) or
    [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons) for file icons in the sidebar
  - [trouble.nvim](https://github.com/folke/trouble.nvim) or [snacks.nvim](https://github.com/folke/snacks.nvim) to
    show the checklist there instead of the sidebar
  - [gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim) (recommended) to stage changes hunk by hunk as you
    review them. sidecar works without it.

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "skarchr/sidecar.nvim" }
```

With `vim.pack` (Neovim 0.12+):

```lua
vim.pack.add({ "https://github.com/skarchr/sidecar.nvim" })
```

No `setup()` call is needed, and the plugin loads itself lazily. Run `:checkhealth sidecar` to check the install, and
see `:help sidecar` for the full manual.

## Quick start

1. Let your agent make its changes, then run `:Sidecar review`. The checklist opens in a sidebar, and the first
   changed file opens with its inline diff.
2. Run `:Sidecar next` when you are done with a file: it marks the file reviewed and opens the next one. `:Sidecar skip`
   opens the next one and leaves the current file for later.
3. Run `:Sidecar comment` on a line or a visual selection to leave a note on it.
4. Run `:Sidecar done` to end the review. It offers to write an overall summary.
5. Run `:Sidecar export` and paste the comments into the agent.

Bind the commands you use often to keys: see [Keymaps](#keymaps).

## Configuration

sidecar works without configuration. To change a setting, set `vim.g.sidecar_configuration` before the plugin is
used, or call `require("sidecar").setup()` at any time. Both take the same table, and missing keys keep their
defaults. Invalid settings are reported with a warning when they are read, and again by `:checkhealth sidecar`. See
`:help sidecar-configuration` for details on each option.

<details><summary>Default Options</summary>

```lua
{
    checklist = {
        -- Where lists are shown: "sidebar", "quickfix", "trouble", or "snacks".
        provider = "sidebar",
        -- Stage a file when you mark it reviewed, unstage it when you clear the mark.
        stage_reviewed = false,
        -- How similar, in percent, a moved file must be to count as renamed.
        -- A repository overrides it with `git config sidecar.renameThreshold`.
        rename_threshold = 50,
        sidebar = {
            -- "left" or "right".
            position = "right",
            width = 40,
            -- Where the reviewed mark goes: "left" (before the file) or "right" (window edge).
            mark_position = "right",
            -- The mark of a file still to review: "dash" (`—`), "hunks" (`4`), or "progress" (`2/4`).
            pending_mark = "dash",
            -- A key, a list of keys, or `false` to remove the action.
            keys = {
                down = { "j", "<Down>" },
                up = { "k", "<Up>" },
                open = { "<CR>", "l", "<Right>" },
                collapse = { "h", "<Left>" },
                toggle_collapse_all = "Z", -- Fold every folder, or unfold them all.
                toggle_reviewed = "<Space>",
                delete = "d", -- Delete the comment under the cursor.
                sort = "s", -- Comments in file order or by severity.
                refresh = "R",
                search = "/", -- Search the changes, or go back to the search input.
                close = "q", -- Close the sidebar, or leave the search.
            },
        },
        -- Extra `snacks.picker.Config` options, used when `provider` is "snacks".
        snacks = {},
    },
    diff = {
        -- Milliseconds to wait after you stop typing before the inline diff is redrawn.
        debounce_ms = 150,
    },
    search = {
        -- Where :Sidecar search shows matches: "sidebar", "quickfix", "snacks", or a function that gets a
        -- request (see `:help sidecar-search-request`). Unset, it follows `checklist.provider`.
        provider = nil,
        -- The mode of `:Sidecar search` without one: "files" or "grep".
        mode = "files",
        -- The lines grep searches. At least one must be true.
        include = { added = true, removed = true, unchanged = true },
        -- "smart" ignores case unless the text has a capital letter, or "ignore", or "match".
        case = "smart",
        -- Extra `snacks.picker.Config` options for the search picker.
        snacks = {},
        sidebar = {
            -- The keys of the search input, in insert and normal mode. A key, a list of keys, or `false`.
            keys = {
                open = "<CR>",
                next = { "<C-n>", "<Down>" },
                prev = { "<C-p>", "<Up>" },
                toggle_mode = "<C-g>", -- Switch between files and grep.
                toggle_added = "<A-a>",
                toggle_removed = "<A-r>",
                toggle_unchanged = "<A-u>",
                focus_list = "<Esc>", -- Move to the sidebar.
                close = "<C-c>", -- Leave the search.
            },
        },
    },
    comment = {
        -- The border of the comment editor and comment boxes.
        border = "rounded",
        -- The maximum width of the comment editor and comment boxes.
        width = 80,
        -- The height of the comment editor.
        height = 6,
        -- The height of the review summary editor.
        summary_height = 20,
        -- The sign column mark of a comment, or `false` for none.
        sign = "c",
        -- When to ask for the review summary: "done", "export", or "never".
        summary_prompt = "done",
    },
    export = {
        -- The line above the numbered comments, one per export lens.
        header = {
            review = "Please address these review comments:",
            notes = "Notes on things to improve:",
        },
        -- Include the commented lines in a code block under each comment.
        include_snippet = false,
        -- The register that receives the export.
        register = "+",
    },
}
```

</details>

### Examples

Use the quickfix list, Trouble, or the snacks picker instead of the sidebar:

```lua
vim.g.sidecar_configuration = { checklist = { provider = "quickfix" } } -- or "trouble"
```

The snacks picker closes when you pick a file, so bind `<Plug>(SidecarChecklist)` to bring it back. It has a
`sidecar_toggle_reviewed` action you can bind:

```lua
vim.g.sidecar_configuration = {
    checklist = {
        provider = "snacks",
        snacks = { win = { list = { keys = { ["<C-x>"] = "sidecar_toggle_reviewed" } } } },
    },
}
```

Stage files as you review them, like lazygit. A file whose changes are all staged (e.g. hunk by hunk with gitsigns)
counts as reviewed:

```lua
vim.g.sidecar_configuration = { checklist = { stage_reviewed = true } }
```

Find renames with more changes in one repository by lowering its rename threshold:

```sh
git config sidecar.renameThreshold 30
```

## Usage

### Commands

| Command                              | Mapping                         | Description                                                    |
| ------------------------------------ | ------------------------------- | -------------------------------------------------------------- |
| `:Sidecar review`                    |                                 | Review uncommitted changes, or resume an unfinished review.    |
| `:Sidecar review {rev}`              |                                 | Review every change since a commit, e.g. `main`. Never stages. |
| `:Sidecar review pick`               |                                 | Pick the commit to review against from the newest commits.     |
| `:Sidecar next`                      | `<Plug>(SidecarNext)`           | Mark the current file reviewed, open the next unreviewed file. |
| `:Sidecar skip`                      | `<Plug>(SidecarSkip)`           | Open the next unreviewed file without marking the current one. |
| `:Sidecar prev`                      | `<Plug>(SidecarPrev)`           | Open the previous file in the checklist.                       |
| `:Sidecar checklist`                 | `<Plug>(SidecarChecklist)`      | Show or hide the checklist (show again after a picker closed). |
| `:Sidecar done`                      |                                 | End the review, hide the diffs, and offer to write a summary.  |
| `:Sidecar toggle`                    | `<Plug>(SidecarToggleReviewed)` | Toggle the reviewed mark of a file.                            |
| `:Sidecar diff`                      | `<Plug>(SidecarToggleDiff)`     | Show or hide the inline diff of the current buffer.            |
| `:Sidecar hunk next`                 | `<Plug>(SidecarNextHunk)`       | Go to the next change of the inline diff, since the base.      |
| `:Sidecar hunk prev`                 | `<Plug>(SidecarPrevHunk)`       | Go to the previous change of the inline diff.                  |
| `:Sidecar search files [text]`       | `<Plug>(SidecarSearchFiles)`    | Find changed files by path, deleted files included.            |
| `:Sidecar search grep [text]`        | `<Plug>(SidecarSearchGrep)`     | Find plain text in added, removed, and unchanged lines.        |
|                                      | `<Plug>(SidecarSearchWord)`     | Grep the changes for the word under the cursor or selection.   |
| `:[range]Sidecar comment`            | `<Plug>(SidecarComment)`        | Comment on the cursor line or selection, or edit a comment.    |
| `:[range]Sidecar comment {severity}` |                                 | Rate a comment `major`, `minor`, `nit`, or `private`.          |
| `:Sidecar comment delete`            | `<Plug>(SidecarCommentDelete)`  | Delete the comment on the cursor line.                         |
| `:Sidecar comment summary`           | `<Plug>(SidecarSummary)`        | Write or edit the overall review summary.                      |
| `:Sidecar comments`                  | `<Plug>(SidecarComments)`       | Show or hide every comment (sidebar, quickfix, Trouble, ...).  |
| `:Sidecar comments toggle`           | `<Plug>(SidecarToggleComments)` | Show or hide comment boxes in all buffers; keep gutter signs.  |
| `:Sidecar comments clear`            |                                 | Delete every comment and the summary (asks first).             |
| `:Sidecar export [lens]`             | `<Plug>(SidecarExport)`         | Copy the summary and all comments as agent feedback or notes.  |
| `:Sidecar export open`               | `<Plug>(SidecarExportOpen)`     | Open the last export to read or edit it.                       |

The export has two lenses. During a review session (`:Sidecar review`), or when a summary is saved, it is feedback for
the agent; otherwise it is your own notes on things to improve, headed `Notes on things to improve:`. Force one with
`:Sidecar export review` or `:Sidecar export notes`, and change either heading with `export.header.review` /
`export.header.notes`.

The summary is one overall comment that is not tied to any code. `:Sidecar done` asks whether to write it (set
`comment.summary_prompt` to `"export"` to be asked before a review export instead, or `"never"`), and
`:Sidecar comment summary` writes or edits it any time. It comes first in the export. A review export looks like this:

```
Looks good overall, but error handling is inconsistent.

Please address these review comments:

1. lua/foo.lua:10-14 (col 5)
   Rename this, it shadows the module.
2. lua/foo.lua:40 [major]
   Missing nil check.
```

Major and minor comments are named in brackets; nits, the default, are not. A comment's severity also sets its
color: a red border for `major` and a yellow one for `minor`. Rate a comment with `:Sidecar comment major` (or `minor`,
`nit`) on its line, or pass a range to write a new comment with that severity.

A `private` comment (`:Sidecar comment private`) is a reminder or follow-up for yourself. It is drawn in the hint color
and listed like any other comment, but never exported. Give it another severity to share it after all.

### Keymaps

sidecar never creates key mappings. A suggested set:

```lua
vim.keymap.set("n", "]r", "<Plug>(SidecarNext)")
vim.keymap.set("n", "]s", "<Plug>(SidecarSkip)")
vim.keymap.set("n", "[r", "<Plug>(SidecarPrev)")
vim.keymap.set("n", "<leader>rl", "<Plug>(SidecarChecklist)")
vim.keymap.set("n", "<leader>rr", "<Plug>(SidecarToggleReviewed)")
vim.keymap.set("n", "<leader>rd", "<Plug>(SidecarToggleDiff)")
vim.keymap.set("n", "]h", "<Plug>(SidecarNextHunk)")
vim.keymap.set("n", "[h", "<Plug>(SidecarPrevHunk)")
vim.keymap.set({ "n", "x" }, "<leader>rc", "<Plug>(SidecarComment)")
vim.keymap.set("n", "<leader>rx", "<Plug>(SidecarCommentDelete)")
vim.keymap.set("n", "<leader>rs", "<Plug>(SidecarSummary)")
vim.keymap.set("n", "<leader>rC", "<Plug>(SidecarComments)")
vim.keymap.set("n", "<leader>rt", "<Plug>(SidecarToggleComments)")
vim.keymap.set("n", "<leader>re", "<Plug>(SidecarExport)")
vim.keymap.set("n", "<leader>rE", "<Plug>(SidecarExportOpen)")
vim.keymap.set("n", "<leader>rf", "<Plug>(SidecarSearchFiles)")
vim.keymap.set("n", "<leader>r/", "<Plug>(SidecarSearchGrep)")
vim.keymap.set({ "n", "x" }, "<leader>r*", "<Plug>(SidecarSearchWord)")
```

### Sidebar

By default the checklist and the comments show in a sidebar on the right, with the changed files as a tree. Move with
`j`/`k`, open a file or fold a folder with `l` or `<CR>`, fold with `h`, fold or unfold every folder with `Z`, mark a file
reviewed with `<Space>`, and close with `q`. See `:help sidecar-sidebar` for every key and for bufferline.nvim offsets.

### Search

`:Sidecar search grep <h1>` finds `<h1>` in every line of the changed files, as plain text: lines that were added,
removed, or left unchanged, and the lines of deleted files. A grep of the working tree cannot find removed code. A
removed line points at the line that the inline diff draws it next to. `:Sidecar search files` finds changed files by
path. Both search the running review, or the uncommitted changes without one.

By default, search runs in the sidebar as you type, in an input box over its top like the snacks explorer. Press `/` in
the sidebar to start. The matching lines show under their files, each starting with `+`, `-`, or `=`.

These keys work while the input box has the focus, in insert and normal mode: `<C-g>` switches between files and grep
and keeps the typed text, `<A-a>`, `<A-r>`, and `<A-u>` show or hide added, removed, and unchanged lines, `<CR>` opens
the match under the sidebar cursor, and `<Esc>` moves to the sidebar. In the sidebar, the checklist keys work instead:
press `/` to go back to the input (to switch modes, for example), or `q` to go back to the checklist (`<C-c>` does the
same from the input). See `:help sidecar-search-sidebar`.

With `checklist.provider = "quickfix"` or `"trouble"`, the matches open in the quickfix list, each starting with `+`,
`-`, or `=`.

With `checklist.provider = "snacks"` (or `search.provider = "snacks"`), search runs in the snacks picker as you type,
with the same keys, and the preview shows the inline diff. See `:help sidecar-search-snacks`.

To show the search in another picker, set `search.provider` to a function. It gets the changed files and lines, a
plain-text matcher, and a function that opens a result with its inline diff. See `:help sidecar-search-request`, and
`:help sidecar-search-telescope` for a telescope.nvim recipe with live grep and the `<C-g>` mode switch.

### Reviewing a branch

To review a whole branch, e.g. a rebased feature branch against `main` with a clean working tree, run
`:Sidecar review main` (or any hash, tag, or branch). The checklist and the inline diffs then compare with that commit:
every change since it, committed or not. Marking a file reviewed never stages it, and each base commit keeps its own
marks. `:Sidecar review pick` lets you choose the commit instead from the newest commits, newest first, marked `○` not
pushed, `●` pushed, `◆` in another branch you branched off from, and `✓` in main, with the merge-base with the main
branch labelled. A plain `:Sidecar review` with nothing uncommitted offers the same choice.

### Agent skill

The repository includes an [agent skill](https://agentskills.io) in `agents/skills/sidecar-comments/` that teaches a
coding agent to leave its review as sidecar comments, e.g. "Review this branch and leave sidecar comments for me to
read". The agent writes `<git-dir>/sidecar/comments.json` itself (it never starts Neovim), and you read the comments
with `:Sidecar comments` or by opening the files. It rates every comment `major`, `minor`, or `nit`, so you can press
`s` in the sidebar to see the major ones first. It only writes when there are no comments and no summary yet, and
otherwise asks you to clear them first.

To install it, link the copy your plugin manager already keeps up to date, e.g. with lazy.nvim for Claude Code (use
`~/.agents/skills/` for Codex and OpenCode):

```sh
mkdir -p ~/.claude/skills
ln -s ~/.local/share/nvim/lazy/sidecar.nvim/agents/skills/sidecar-comments ~/.claude/skills/sidecar-comments
```

### Statusline

`require("sidecar").status()` returns `{ reviewed, total, current, base }` while a review is running and `nil` otherwise, so
your statusline can show that you are in review mode. For example, a lualine component that shows `Review 1/4 ✓` (`✓` or
`—` is the current file's mark):

```lua
{
    function()
        local status = require("sidecar").status()
        local mark = ""

        if status.current ~= nil then
            mark = status.current and " ✓" or " —"
        end

        return string.format("Review %d/%d%s", status.reviewed, status.total, mark)
    end,
    cond = function()
        return require("sidecar").status() ~= nil
    end,
},
```

## Development

Install the tools once:

```sh
luarocks --lua-version 5.1 install busted
luarocks --lua-version 5.1 install luacheck
luarocks --lua-version 5.1 install llscheck   # also needs lua-language-server on your PATH
```

and [stylua](https://github.com/JohnnyMorganz/StyLua) 2.5.2, the version CI uses, so both format alike.

Then, in each new shell, let busted find its modules and the tools luarocks installed in `~/.luarocks/bin`:

```sh
eval "$(luarocks --lua-version 5.1 path)"
```

```sh
make test           # unit tests, run inside Neovim (takes a few minutes)
make luacheck       # lint
make check-stylua   # check formatting (`make stylua` fixes it)
make llscheck       # type check
```

CI runs the tests on Neovim 0.11, stable and nightly. [AGENTS.md](AGENTS.md) describes the project's conventions, for
people and coding agents alike.

## Layout

```
plugin/sidecar.lua              -- :Sidecar command, <Plug> mappings, comment restore autocmd
lua/sidecar/init.lua            -- public API
lua/sidecar/types.lua           -- LuaCATS type annotations
lua/sidecar/health.lua          -- :checkhealth sidecar
lua/sidecar/_core/              -- private helpers (configuration, git, storage, lists, sidebar, highlights)
lua/sidecar/_commands/{name}/   -- checklist, diff, comment, export, review, search
spec/                           -- busted unit tests (spec/helpers/repo.lua makes temp git repos)
doc/sidecar.txt                 -- :help sidecar
agents/skills/sidecar-comments/ -- agent skill that writes review comments
```

## Privacy

sidecar runs only local `git` commands and never contacts a network service. It has no telemetry. Review data stays
in the repository's git directory (see `:help sidecar-storage`). `:Sidecar export` copies your comments, and with
`export.include_snippet` the commented code, to the `+` register, which is usually the system clipboard.

## How it was built

sidecar.nvim is developed with the help of AI coding agents, mainly [Claude Code](https://claude.com/claude-code). The
maintainer directs the design and decides what is merged, and every change is checked by the test suite and linters in
CI. The screenshot above shows sidecar reviewing one of its own changes.

## Contributing

Bug reports and pull requests are welcome. Please include `nvim --version` and the output of `:checkhealth sidecar` in
bug reports. See [Development](#development) for how to run the checks, and [AGENTS.md](AGENTS.md) for the project's
conventions.

## Credits

This project started from [nvim-best-practices-plugin-template](https://github.com/ColinKennedy/nvim-best-practices-plugin-template)
(MIT, Copyright (c) 2023 Ellison) and follows [nvim-best-practices](https://github.com/lumen-oss/nvim-best-practices).

## License

sidecar.nvim is licensed under the [MIT License](LICENSE).

sidecar.nvim is provided "as is", without warranty of any kind, and you use it at your own risk. It never edits the
files you review, but it writes its review data to `<git-dir>/sidecar/`, and with `checklist.stage_reviewed` it stages
and unstages files in the git index. Commit or stash work you care about before a review. See the license for the full
terms.
