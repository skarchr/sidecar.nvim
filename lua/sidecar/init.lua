--- The public API of `sidecar`.
---
--- Anything not in this file is private and may change without notice.

local M = {}

--- Load the user's settings before running a command.
local function _initialize()
    require("sidecar._core.configuration").initialize_data_if_needed()
end

--- Override the plugin configuration.
---
--- Optional: `sidecar` works without calling this. Users can also set
--- `vim.g.sidecar_configuration` before the plugin loads.
---
---@param data sidecar.Configuration? Partial settings to merge over the defaults.
function M.setup(data)
    require("sidecar._core.configuration").set_data(data)
end

--- Start a review: list the changed files, open the first one, and show their diffs inline.
---
---@param rev string? The commit to compare with, e.g. `"main"` or a hash. Defaults to HEAD, which reviews
---    the uncommitted changes. Any other commit reviews every change since it, committed or not, and
---    marking a file reviewed never stages it.
function M.review(rev)
    _initialize()
    require("sidecar._commands.review.runner").start(rev)
end

--- Choose a commit from the newest commits of HEAD, then review every change since it.
function M.review_pick()
    _initialize()
    require("sidecar._commands.review.runner").pick()
end

--- Mark the current file reviewed and open the next unreviewed file.
function M.next()
    _initialize()
    require("sidecar._commands.review.runner").next()
end

--- Open the next unreviewed file without marking the current file reviewed.
function M.skip()
    _initialize()
    require("sidecar._commands.review.runner").skip()
end

--- Open the previous file in the review checklist.
function M.prev()
    _initialize()
    require("sidecar._commands.review.runner").prev()
end

--- End the review and hide the inline diffs it turned on.
function M.done()
    _initialize()
    require("sidecar._commands.review.runner").done()
end

--- Show the review checklist again, e.g. after its window or picker was closed.
function M.checklist()
    _initialize()
    require("sidecar._commands.review.runner").show()
end

--- Summarize the running review, e.g. to show review mode in a statusline.
---
--- Cheap enough to call on every redraw: it loads nothing when no review was started.
---
---@param bufnr integer? The buffer whose reviewed mark to report. Defaults to the current buffer.
---@return sidecar.ReviewStatus? # The progress, or nil if no review is running.
function M.status(bufnr)
    local runner = package.loaded["sidecar._commands.review.runner"]

    if not runner then
        return nil
    end

    return runner.status(bufnr or vim.api.nvim_get_current_buf())
end

--- Toggle the reviewed mark of the current file, or of the checklist entry under the cursor.
function M.toggle_reviewed()
    _initialize()
    require("sidecar._commands.checklist.runner").toggle_reviewed()
end

--- Show or hide the inline diff of a buffer.
---
---@param bufnr integer? The buffer. Defaults to the current buffer.
function M.toggle_diff(bufnr)
    _initialize()

    -- During a review against a base commit, compare with that commit instead of HEAD.
    local review = package.loaded["sidecar._commands.review.runner"]
    local base = review and review.base() or nil

    require("sidecar._commands.diff.runner").toggle(bufnr or vim.api.nvim_get_current_buf(), base)
end

--- Check whether a buffer shows its inline diff, e.g. to choose what a hunk mapping does.
---
--- Cheap enough to call from a mapping: it loads nothing when no diff was shown.
---
---@param bufnr integer? The buffer. Defaults to the current buffer.
---@return boolean # True if the inline diff is shown.
function M.is_diff_shown(bufnr)
    local diff = package.loaded["sidecar._commands.diff.runner"]

    if not diff then
        return false
    end

    return diff.is_enabled(bufnr or vim.api.nvim_get_current_buf())
end

--- Move the cursor to the next change of the current buffer's inline diff.
function M.next_hunk()
    _initialize()
    require("sidecar._commands.diff.runner").jump(vim.api.nvim_get_current_buf(), "next")
end

--- Move the cursor to the previous change of the current buffer's inline diff.
function M.prev_hunk()
    _initialize()
    require("sidecar._commands.diff.runner").jump(vim.api.nvim_get_current_buf(), "prev")
end

--- Search the changes under review: the paths of the changed files, or the text of their lines.
---
--- Grep mode searches added, removed, and unchanged lines, and the lines of deleted files. Without a running
--- review it searches the uncommitted changes.
---
---@param mode sidecar.SearchMode? `"files"` or `"grep"`. Defaults to `search.mode`.
---@param query string? The text to search for, as plain text. Without it, the provider asks for it.
function M.search(mode, query)
    _initialize()
    require("sidecar._commands.search.runner").search(mode, query)
end

--- Write a comment about the code under the cursor, or edit the comment already there.
---
---@param range sidecar.CommentRange? The code to comment on. Defaults to the cursor position.
---@param severity sidecar.CommentSeverity? The severity of the new comment. Without a range, changes
---    the severity of the comment already on the cursor line instead of editing its text.
function M.comment(range, severity)
    _initialize()
    require("sidecar._commands.comment.runner").comment(range, severity)
end

--- Delete the comment on the cursor line.
function M.delete_comment()
    _initialize()
    require("sidecar._commands.comment.runner").delete_at_cursor()
end

--- Show every comment of the current repository in the quickfix list (or Trouble, or the snacks picker).
function M.list_comments()
    _initialize()
    require("sidecar._commands.comment.runner").list()
end

--- Delete every comment and the summary of the current repository, after asking for confirmation.
function M.clear_comments()
    _initialize()
    require("sidecar._commands.comment.runner").clear()
end

--- Show or hide comment boxes in all buffers while keeping the gutter signs.
function M.toggle_comments()
    _initialize()
    require("sidecar._commands.comment.runner").toggle()
end

--- Draw the saved comments of a buffer again.
---
---@param bufnr integer? The buffer. Defaults to the current buffer.
function M.refresh_comments(bufnr)
    _initialize()
    require("sidecar._commands.comment.runner").render(bufnr or vim.api.nvim_get_current_buf())
end

--- Write the overall review summary, or edit the one already saved. Saving it empty deletes it.
---
--- The summary is not tied to any code. It comes first in the exported text.
function M.summary()
    _initialize()
    require("sidecar._commands.comment.runner").summary()
end

--- Copy the summary and all comments except private ones to a register and to `<git-dir>/sidecar/review.md`.
---
---@param lens sidecar.ExportLens? Which header to use. Defaults to `"review"` while a review
---    session is running or when a summary is saved, and `"notes"` otherwise.
function M.export(lens)
    _initialize()
    require("sidecar._commands.export.runner").export(lens)
end

--- Open the last export, `<git-dir>/sidecar/review.md`, in the current window to read or edit it.
---
--- Editing the file changes only the file, not the register.
function M.open_export()
    _initialize()
    require("sidecar._commands.export.runner").open()
end

return M
