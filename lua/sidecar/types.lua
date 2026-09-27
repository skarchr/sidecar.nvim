--- Type annotations shared across `sidecar`. Never `require`d at runtime.
---
---@meta

---@class sidecar.Configuration
---    The user settings for this plugin.
---@field checklist sidecar.ConfigurationChecklist?
---    Settings for the changed-files checklist.
---@field diff sidecar.ConfigurationDiff?
---    Settings for the inline diff.
---@field comment sidecar.ConfigurationComment?
---    Settings for review comments.
---@field export sidecar.ConfigurationExport?
---    Settings for `:Sidecar export`.

---@class sidecar.ResolvedConfiguration
---    The user settings merged over the defaults, so every field is set.
---@field checklist sidecar.ResolvedConfigurationChecklist
---@field diff { debounce_ms: integer }
---@field comment { border: string | string[], width: integer, height: integer, sign: string | false }
---@field export { header: { review: string, notes: string }, include_snippet: boolean, register: string }

---@class sidecar.ResolvedConfigurationChecklist
---@field provider sidecar.ListProvider
---@field stage_reviewed boolean
---@field sidebar sidecar.ResolvedConfigurationSidebar
---@field snacks table

---@class sidecar.ResolvedConfigurationSidebar
---@field position "left" | "right"
---@field width integer
---@field keys table<string, string | false>

---@alias sidecar.ListProvider "sidebar" | "quickfix" | "trouble" | "snacks"

---@alias sidecar.ExportLens
---| "review" # Feedback for an AI agent to act on.
---| "notes" # Your own notes on things to improve, not addressed to anyone.

---@class sidecar.ConfigurationChecklist
---@field provider sidecar.ListProvider?
---    Where lists are shown: the sidebar, the built-in quickfix window, folke/trouble.nvim, or the
---    folke/snacks.nvim picker.
---@field stage_reviewed boolean?
---    Mark a file reviewed by staging it: checking a file runs `git add`, unchecking it unstages it,
---    and a file is checked when all its changes are staged.
---@field sidebar sidecar.ConfigurationChecklistSidebar?
---    Settings for the sidebar, used when `provider` is `"sidebar"`.
---@field snacks table?
---    Extra `snacks.picker.Config` options merged into the picker when `provider` is `"snacks"`.

---@class sidecar.ConfigurationChecklistSidebar
---@field position ("left" | "right")?
---    The side of the editor the sidebar opens on.
---@field width integer?
---    The width of the sidebar window.
---@field keys sidecar.ConfigurationChecklistSidebarKeys?
---    The keys of the sidebar window. `false` removes a key.

---@class sidecar.ConfigurationChecklistSidebarKeys
---@field open (string | false)?
---    Open the file or comment under the cursor, or fold the directory.
---@field toggle_reviewed (string | false)?
---    Toggle the reviewed mark of the file under the cursor.
---@field refresh (string | false)?
---    Reload the list.
---@field close (string | false)?
---    Close the sidebar.

---@class sidecar.ListOptions
---    How each provider shows a list.
---@field snacks table?
---    Extra snacks picker options, e.g. `actions` and `format`.
---@field sidebar sidecar.SidebarView
---    What the sidebar shows.

---@alias sidecar.Chunk [string, string?]
---    Text and its highlight group.

---@class sidecar.SidebarChild
---    A line shown under a file in the sidebar.
---@field chunks sidecar.Chunk[]
---    The text of the line.
---@field target any
---    Passed to `open` when the line is opened.

---@class sidecar.SidebarView
---    What the sidebar shows and what its keys do.
---@field name string
---    Identifies the view, e.g. `"checklist"`.
---@field build fun(): sidecar.Chunk[], { path: string }[]
---    Return the title line and the files to list. Called on every redraw.
---@field format_file fun(item: any, name: string): sidecar.Chunk[]
---    Draw a file line. `name` is the file name without its directory.
---@field children (fun(item: any): sidecar.SidebarChild[])?
---    The lines shown under a file.
---@field open fun(target: any)
---    Open a file item or the target of a child line.
---@field toggle (fun(item: any))?
---    Toggle the reviewed mark of a file item.
---@field refresh (fun())?
---    Reload the data of the view. It must redraw the sidebar with `sidebar.update()`.
---@field find (fun(bufnr: integer): string?)?
---    Get the listed path of a buffer, so the sidebar can move its cursor there.

---@class sidecar.TreeNode
---    A directory or file in the sidebar tree.
---@field kind "directory" | "file"
---@field name string
---    The directory or file name. Merged directories have several parts, e.g. `lua/sidecar`.
---@field path string
---    The path relative to the repository root.
---@field children sidecar.TreeNode[]?
---    The contents of a directory.
---@field item any
---    The listed item of a file.

---@class sidecar.ConfigurationDiff
---@field debounce_ms integer?
---    Milliseconds to wait after a text change before redrawing the inline diff.

---@class sidecar.ConfigurationComment
---@field border (string | string[])?
---    The border of the comment editor window. See `:help nvim_open_win()`.
---@field width integer?
---    The maximum width of the comment editor window.
---@field height integer?
---    The height of the comment editor window.
---@field sign (string | false)?
---    The sign shown in the sign column next to each comment (1 or 2 cells). `false` hides it.

---@class sidecar.ConfigurationExport
---@field header sidecar.ConfigurationExportHeader?
---    The first line of the exported text, per lens.
---@field include_snippet boolean?
---    Add the commented code lines to each exported comment.
---@field register string?
---    The register that receives the exported text.

---@class sidecar.ConfigurationExportHeader
---@field review string?
---    The first line when exporting during a review session, or with the `review` lens.
---@field notes string?
---    The first line when exporting outside a review session, or with the `notes` lens.

---@class sidecar.Subcommand
---    One `:Sidecar {name}` entry.
---@field run fun(arguments: string[], options: table): nil
---    Execute the subcommand with the remaining arguments and the `:command` options.
---@field complete (fun(prefix: string): string[])?
---    Return completion candidates for the text being typed.

---@alias sidecar.FileStatus "modified" | "added" | "deleted" | "renamed" | "untracked"

---@alias sidecar.StageState
---| "staged" # Every change is in the index.
---| "partly_staged" # Some changes are in the index and others only in the working tree, e.g. `MM`.
---| "unstaged" # No change is in the index, or the file is untracked.

---@class sidecar.ChangedFile
---    One file reported by `git status`.
---@field path string
---    The path relative to the repository root.
---@field status sidecar.FileStatus
---    What happened to the file.
---@field stage sidecar.StageState
---    How much of the file's changes are staged.
---@field old_path string?
---    The previous path of a renamed file.

---@class sidecar.ChecklistEntry: sidecar.ChangedFile
---    One file in the review checklist.
---@field absolute string
---    The absolute path of the file.
---@field hash string
---    The content hash of the file (`"deleted"` for deleted files).
---@field line integer
---    The first changed line, where opening the file puts the cursor. 1 for new and deleted files.
---@field reviewed boolean
---    True when the file was marked reviewed and has not changed since.

---@class sidecar.ReviewStatus
---    The progress of a running review, from `require("sidecar").status()`.
---@field reviewed integer
---    How many files are marked reviewed.
---@field total integer
---    How many files are in the checklist.
---@field current boolean?
---    Whether the buffer's file is reviewed, or nil if it is not in the checklist.

---@class sidecar.CommentRange
---    The code a comment points at. All values are 1-based.
---@field first_line integer
---    The first commented line.
---@field last_line integer
---    The last commented line.
---@field column integer
---    The column the comment points at.

---@class sidecar.Comment
---    One review comment.
---@field id integer
---    Unique within the repository.
---@field path string
---    The file path relative to the repository root.
---@field start_line integer
---    The first commented line (1-based).
---@field end_line integer
---    The last commented line (1-based).
---@field col integer
---    The commented column (1-based).
---@field body string
---    The comment text. May span several lines.
---@field anchor_text string
---    The text of `start_line` when the comment was written. Used to detect stale comments.
