--- Type annotations shared across `sidecar`. Never `require`d at runtime.
---
---@meta

---@class sidecar.Configuration
---    The user settings for this plugin.
---@field checklist sidecar.ConfigurationChecklist?
---    Settings for the changed-files checklist.
---@field diff sidecar.ConfigurationDiff?
---    Settings for the inline diff.
---@field search sidecar.ConfigurationSearch?
---    Settings for `:Sidecar search`.
---@field comment sidecar.ConfigurationComment?
---    Settings for review comments.
---@field export sidecar.ConfigurationExport?
---    Settings for `:Sidecar export`.

---@class sidecar.ResolvedConfiguration
---    The user settings merged over the defaults, so every field is set.
---@field checklist sidecar.ResolvedConfigurationChecklist
---@field diff { debounce_ms: integer }
---@field search sidecar.ResolvedConfigurationSearch
---@field comment sidecar.ResolvedConfigurationComment
---@field export { header: { review: string, notes: string }, include_snippet: boolean, register: string }

---@class sidecar.ResolvedConfigurationSearch
---@field provider sidecar.SearchProvider?
---@field mode sidecar.SearchMode
---@field include sidecar.SearchInclude
---@field case sidecar.SearchCase
---@field snacks table
---@field sidebar { keys: table<string, string | string[] | false> }

---@class sidecar.ResolvedConfigurationComment
---@field border string | string[]
---@field width integer
---@field height integer
---@field summary_height integer
---@field sign string | false
---@field summary_prompt sidecar.SummaryPrompt

---@class sidecar.ResolvedConfigurationChecklist
---@field provider sidecar.ListProvider
---@field stage_reviewed boolean
---@field rename_threshold integer
---@field sidebar sidecar.ResolvedConfigurationSidebar
---@field snacks table

---@class sidecar.ResolvedConfigurationSidebar
---@field position "left" | "right"
---@field width integer
---@field mark_position "left" | "right"
---@field pending_mark sidecar.PendingMark
---@field keys table<string, string | string[] | false>

---@alias sidecar.ListProvider "sidebar" | "quickfix" | "trouble" | "snacks"

---@alias sidecar.PendingMark
---| "dash" # `—`
---| "hunks" # The number of hunks, e.g. `4`.
---| "progress" # The reviewed hunks of all hunks, e.g. `2/4`.

---@alias sidecar.SummaryPrompt
---| "done" # Ask for a review summary when `:Sidecar done` ends the review.
---| "export" # Open the summary editor before a review export.
---| "never" # Never ask. Write the summary with `:Sidecar comment summary`.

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
---@field rename_threshold integer?
---    How similar, in percent, a file must be to a deleted file to count as renamed from it. A repository
---    overrides it with `git config sidecar.renameThreshold`.
---@field sidebar sidecar.ConfigurationChecklistSidebar?
---    Settings for the sidebar, used when `provider` is `"sidebar"`.
---@field snacks table?
---    Extra `snacks.picker.Config` options merged into the picker when `provider` is `"snacks"`.

---@class sidecar.ConfigurationChecklistSidebar
---@field position ("left" | "right")?
---    The side of the editor the sidebar opens on.
---@field width integer?
---    The width of the sidebar window.
---@field mark_position ("left" | "right")?
---    Where the reviewed mark of a file goes: before its status, or at the right edge of the window.
---@field pending_mark sidecar.PendingMark?
---    The mark of a file that is not reviewed yet.
---@field keys sidecar.ConfigurationChecklistSidebarKeys?
---    The keys of the sidebar window: a key, a list of keys, or `false` to remove the action.

---@class sidecar.ConfigurationChecklistSidebarKeys
---@field down (string | string[] | false)?
---    Move down, or to the first line from the last one.
---@field up (string | string[] | false)?
---    Move up, or to the last line from the first one.
---@field open (string | string[] | false)?
---    Open the file or comment under the cursor, or fold the directory.
---@field collapse (string | string[] | false)?
---    Fold the directory under the cursor, or the directory that holds the line.
---@field toggle_collapse_all (string | string[] | false)?
---    Fold every directory, or unfold them all when they are all folded.
---@field toggle_reviewed (string | string[] | false)?
---    Toggle the reviewed mark of the file under the cursor.
---@field delete (string | string[] | false)?
---    Delete the comment under the cursor, after asking when its code is still there.
---@field sort (string | string[] | false)?
---    Switch the comment list between file order and severity order.
---@field refresh (string | string[] | false)?
---    Reload the list.
---@field search (string | string[] | false)?
---    Search the changes in the sidebar, or go back to the search input.
---@field close (string | string[] | false)?
---    Close the sidebar, or leave the search.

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
---@field build fun(): sidecar.Chunk[], { path: string }[], string?, sidecar.Chunk[]?
---    Return the title line, the files to list, the absolute repository root, drawn as the root of
---    the tree, and a summary line drawn between the title and the root. Called on every redraw.
---@field format_file fun(item: any, name: string): sidecar.Chunk[], sidecar.Chunk[]?
---    Draw a file line. `name` is the file name without its directory. The second list is drawn at the
---    right edge of the window.
---@field children (fun(item: any): sidecar.SidebarChild[])?
---    The lines shown under a file.
---@field open fun(target: any)
---    Open a file item or the target of a child line.
---@field toggle (fun(item: any))?
---    Toggle the reviewed mark of a file item.
---@field delete (fun(target: any))?
---    Delete the target of a child line.
---@field sort (fun())?
---    Change the order of the list. It must redraw the sidebar with `sidebar.update()`.
---@field refresh (fun())?
---    Reload the data of the view. It must redraw the sidebar with `sidebar.update()`.
---@field find (fun(bufnr: integer): string?)?
---    Get the listed path of a buffer, so the sidebar can move its cursor there.
---@field header integer?
---    Blank lines drawn at the top instead of the title and summary, for a window the view puts over
---    them. Scrolling keeps the cursor below them.
---@field search (fun())?
---    Run by the search key instead of starting a search, e.g. to go back to the search input.
---@field close (fun())?
---    Run by the close key instead of closing the sidebar, e.g. to leave the search.
---@field leave (fun())?
---    Run when the sidebar closes or shows another view.

---@class sidecar.TreeRow
---    A visible node of the sidebar tree.
---@field node sidecar.TreeNode
---@field depth integer
---    0 for a top-level node.
---@field guide string
---    The guide lines drawn before the node, e.g. `│ ├╴`.
---@field children_indent string
---    The guide lines of the directories above the children of the node, e.g. `│ │ `.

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

---@class sidecar.ConfigurationSearch
---@field provider sidecar.SearchProvider?
---    Where search results are shown. Unset, they are shown where `checklist.provider` shows lists.
---@field mode sidecar.SearchMode?
---    The mode `:Sidecar search` uses without a mode.
---@field include sidecar.ConfigurationSearchInclude?
---    Which lines grep mode searches. Missing keys keep their defaults.
---@field case sidecar.SearchCase?
---    How grep mode matches letter case.
---@field snacks table?
---    Extra `snacks.picker.Config` options merged into the search picker.
---@field sidebar sidecar.ConfigurationSearchSidebar?
---    Settings for the search in the sidebar.

---@class sidecar.ConfigurationSearchSidebar
---@field keys sidecar.ConfigurationSearchSidebarKeys?
---    The keys of the search input, in insert and normal mode: a key, a list of keys, or `false`.

---@class sidecar.ConfigurationSearchSidebarKeys
---@field open (string | string[] | false)?
---    Open the file or line under the sidebar cursor.
---@field next (string | string[] | false)?
---    Move the sidebar cursor down.
---@field prev (string | string[] | false)?
---    Move the sidebar cursor up.
---@field toggle_mode (string | string[] | false)?
---    Switch between files and grep, keeping the typed text.
---@field toggle_added (string | string[] | false)?
---    Show or hide added lines in grep mode.
---@field toggle_removed (string | string[] | false)?
---    Show or hide removed lines in grep mode.
---@field toggle_unchanged (string | string[] | false)?
---    Show or hide unchanged lines in grep mode.
---@field focus_list (string | string[] | false)?
---    Move to the sidebar, leaving the input open.
---@field close (string | string[] | false)?
---    Leave the search and show the sidebar as it was.

---@class sidecar.ConfigurationSearchInclude
---@field added boolean?
---    Search added lines.
---@field removed boolean?
---    Search removed lines, including the lines of deleted files.
---@field unchanged boolean?
---    Search the unchanged lines of changed files.

---@alias sidecar.SearchProvider
---| "sidebar" # The sidebar, searching as you type in an input over its top.
---| "quickfix" # A quickfix list of the matches, shown in folke/trouble.nvim when `checklist.provider` is "trouble".
---| "snacks" # The folke/snacks.nvim picker, searching as you type.
---| fun(request: sidecar.SearchRequest) # Show the search in any picker.

---@alias sidecar.SearchMode
---| "files" # Match the paths of the changed files, deleted files included.
---| "grep" # Match the text of the lines of the changed files.

---@alias sidecar.SearchCase
---| "smart" # Ignore case unless the query has a capital letter.
---| "ignore" # Always ignore case.
---| "match" # Always match case.

---@alias sidecar.SearchChange
---| "added" # Only in the new version.
---| "removed" # Only in the old version, including every line of a deleted file.
---| "unchanged" # In both versions, in a file that changed.

---@class sidecar.SearchInclude
---    Which lines grep mode searches.
---@field added boolean
---@field removed boolean
---@field unchanged boolean

---@class sidecar.SearchFile
---    A changed file, as search lists it.
---@field kind "file"
---@field path string
---    The path relative to the repository root.
---@field old_path string?
---    The previous path of a renamed file.
---@field status sidecar.FileStatus
---@field reviewed boolean
---    True when the file is marked reviewed.
---@field lnum integer
---    The first changed line, where opening the file puts the cursor.
---@field filename string?
---    The absolute path. Nil for a deleted file, which only exists in `bufnr`.
---@field bufnr integer?
---    The scratch buffer that shows the old version of a deleted file, e.g. `sidecar://HEAD/lua/a.lua`.

---@class sidecar.SearchLine
---    A line of a changed file.
---@field kind "line"
---@field path string
---    The path relative to the repository root.
---@field status sidecar.FileStatus
---    What happened to the file.
---@field change sidecar.SearchChange
---    What happened to the line.
---@field text string
---    The text of the line.
---@field lnum integer
---    The line that opening it puts the cursor on: the line itself, or for a removed line, the line that
---    the inline diff draws it next to. The lines of a deleted file keep their numbers in `bufnr`.
---@field old_lnum integer?
---    The line number in the old version, for removed lines.
---@field filename string?
---    The absolute path. Nil for the lines of a deleted file.
---@field bufnr integer?
---    The scratch buffer of a deleted file.

---@alias sidecar.SearchItem sidecar.SearchFile | sidecar.SearchLine

---@class sidecar.SearchRequest
---    What a search provider gets. The built-in providers get the same.
---@field mode sidecar.SearchMode
---    The mode to start in.
---@field query string?
---    The text to start with, e.g. from `:Sidecar search grep {text}`.
---@field include sidecar.SearchInclude
---    The lines grep mode starts with. A copy: changing it changes nothing else.
---@field title string
---    Names what is searched, e.g. `"Uncommitted changes"` or `"Changes since a1b2c3d"`.
---@field root string
---    The absolute repository root.
---@field base string?
---    The full hash of the commit the changes are compared with, or nil for HEAD.
---@field files fun(): sidecar.SearchFile[]
---    The changed files, in checklist order.
---@field lines fun(include: sidecar.SearchInclude?): sidecar.SearchLine[]
---    The lines of the changed files in checklist order, each file's lines in the order the inline diff
---    shows them. Defaults to `search.include`. Read on the first call.
---@field find fun(text: string, query: string): integer?
---    Where `query` starts in `text`, matched as plain text with `search.case`, or nil.
---@field open fun(item: sidecar.SearchItem)
---    Open an item in a normal window with its inline diff, and center the cursor line.

---@class sidecar.ChangedLine
---    An added or removed line in a `git diff`.
---@field path string
---    The path relative to the repository root.
---@field side "added" | "removed"
---@field text string
---    The text without its `+` or `-`.
---@field lnum integer
---    The line in the new version, or for a removed line, the line the inline diff draws it next to.
---    A deleted file only has removed lines, numbered as in the old version.
---@field old_lnum integer?
---    The line number in the old version, for removed lines.
---@field below boolean?
---    True when a removed line is drawn below `lnum`: the lines were removed after line `lnum`.

---@class sidecar.ConfigurationComment
---@field border (string | string[])?
---    The border of the comment editor window. See `:help nvim_open_win()`.
---@field width integer?
---    The maximum width of the comment editor window and of the boxes that show comments.
---@field height integer?
---    The height of the comment editor window.
---@field summary_height integer?
---    The height of the review summary editor window, capped to fit the screen.
---@field sign (string | false)?
---    The sign shown in the sign column next to each comment (1 or 2 cells). `false` hides it.
---@field summary_prompt sidecar.SummaryPrompt?
---    When to ask for the overall review summary.

---@class sidecar.ConfigurationExport
---@field header sidecar.ConfigurationExportHeader?
---    The line above the numbered comments, per lens.
---@field include_snippet boolean?
---    Add the commented code lines to each exported comment.
---@field register string?
---    The register that receives the exported text.

---@class sidecar.ConfigurationExportHeader
---@field review string?
---    The header when exporting during a review session, with a summary, or with the `review` lens.
---@field notes string?
---    The header when exporting outside a review session without a summary, or with the `notes` lens.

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
---    One file reported by `git status`, or by `git diff` against a review base.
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
---@field hunks integer
---    How many hunks the file has, cut the same way as the inline diff. 1 for untracked, deleted,
---    binary, and only renamed files.
---@field reviewed_hunks integer
---    How many of the hunks are reviewed. With `checklist.stage_reviewed`, the hunks that are staged.
---    Otherwise all or none, following `reviewed`.

---@class sidecar.FileChanges
---    The changes of one file in a `git diff`.
---@field line integer
---    The first line of the first hunk, in the new version.
---@field hunks integer
---    How many hunks the file has.

---@alias sidecar.CommitState
---| "local" # A commit of the current branch that is not pushed to its upstream.
---| "pushed" # A commit of the current branch that is pushed, but not in the main branch.
---| "other" # In another branch that HEAD branches off from, but not in the main branch.
---| "main" # In the main branch.

---@class sidecar.Commit
---    One commit offered by the review base selector.
---@field hash string
---    The full hash.
---@field short string
---    The abbreviated hash.
---@field subject string
---    The first line of the commit message.
---@field state sidecar.CommitState
---    Which branch the commit is in, and whether it is pushed.

---@class sidecar.ReviewStatus
---    The progress of a running review, from `require("sidecar").status()`.
---@field reviewed integer
---    How many files are marked reviewed.
---@field total integer
---    How many files are in the checklist.
---@field current boolean?
---    Whether the buffer's file is reviewed, or nil if it is not in the checklist.
---@field base string?
---    The abbreviated hash of the commit the review compares with, or nil when it compares with HEAD.

---@class sidecar.CommentRange
---    The code a comment points at. All values are 1-based.
---@field first_line integer
---    The first commented line.
---@field last_line integer
---    The last commented line.
---@field column integer
---    The column the comment points at.

---@alias sidecar.CommentSeverity
---| "major" # Must be fixed, e.g. a bug. Drawn in red.
---| "minor" # Should be fixed, but does not block. Drawn in yellow.
---| "nit" # Optional polish. Comments without a severity are nits.
---| "private" # A reminder for yourself. Never exported. Drawn in the hint color.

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
---@field severity sidecar.CommentSeverity?
---    How important the comment is. Nil means `"nit"`.
