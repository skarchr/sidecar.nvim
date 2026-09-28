--- Show the review checklist in the sidebar: the changed files as a tree, like lazygit.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local sidebar = require("sidecar._core.sidebar")

local M = {}

--- The status letter of each file status, like `git status --short`. Untracked files get one `?`
--- instead of `??`, so every status is one character wide and the icons line up.
---@type table<sidecar.FileStatus, string>
local _STATUS = {
    modified = "M",
    added = "A",
    deleted = "D",
    renamed = "R",
    untracked = "?",
}

--- The highlight group of the status letters for each stage state, as lazygit colors them.
---@type table<sidecar.StageState, string>
local _STAGE_HIGHLIGHTS = {
    staged = "SidecarSidebarStaged",
    partly_staged = "SidecarSidebarPartlyStaged",
    unstaged = "SidecarSidebarUnstaged",
}

--- The highlight group of the status letters for each file status in a review against a base commit,
--- where the index does not matter. Like lazygit colors the files of a commit.
---@type table<sidecar.FileStatus, string>
local _STATUS_HIGHLIGHTS = {
    modified = "SidecarSidebarModified",
    added = "SidecarSidebarAdded",
    deleted = "SidecarSidebarDeleted",
    renamed = "SidecarSidebarModified",
    untracked = "SidecarSidebarAdded",
}

--- Get the mark of a file that is not reviewed yet, as `checklist.sidebar.pending_mark` asks.
---
---@param entry sidecar.ChecklistEntry The file.
---@return string # `—`, the hunks left to review (e.g. `4`), or the reviewed hunks of all hunks (e.g. `2/4`).
local function _get_pending_mark(entry)
    local style = configuration.DATA.checklist.sidebar.pending_mark

    if style == "hunks" then
        return tostring(entry.hunks - entry.reviewed_hunks)
    end

    if style == "progress" then
        return string.format("%d/%d", entry.reviewed_hunks, entry.hunks)
    end

    return "—"
end

--- The groups the summary line counts, in order. Renamed files count as modified and untracked
--- files as added, to keep the line short.
---@type { label: string, statuses: sidecar.FileStatus[] }[]
local _SUMMARY_GROUPS = {
    { label = "modified", statuses = { "modified", "renamed" } },
    { label = "added", statuses = { "added", "untracked" } },
    { label = "deleted", statuses = { "deleted" } },
}

--- Sum up the changed files, e.g. `3 modified, 1 added, 1 deleted`.
---
---@param entries sidecar.ChecklistEntry[] The files.
---@return string? # The summary, or nil when nothing changed. Groups without files are left out.
local function _get_summary(entries)
    local parts = {}

    for _, group in ipairs(_SUMMARY_GROUPS) do
        local count = #vim.tbl_filter(function(entry)
            return vim.list_contains(group.statuses, entry.status)
        end, entries)

        if count > 0 then
            table.insert(parts, string.format("%d %s", count, group.label))
        end
    end

    return #parts > 0 and table.concat(parts, ", ") or nil
end

--- Find the index of a file in the checklist.
---
---@param path string The file path relative to the repository root.
---@return integer? # The index, or nil if the file is no longer in the checklist.
local function _find_index(path)
    for index, entry in ipairs(checklist.entries()) do
        if entry.path == path then
            return index
        end
    end

    return nil
end

---@type sidecar.SidebarView
M.VIEW = {
    name = "checklist",

    build = function()
        local entries = checklist.entries()
        local reviewed = #vim.tbl_filter(function(entry)
            return entry.reviewed
        end, entries)

        local title = { { "Sidecar review", "SidecarSidebarTitle" } }

        if checklist.base() then
            table.insert(title, { " vs " .. checklist.base_label(), "SidecarChecklistStatus" })
        end

        table.insert(title, {
            string.format("  ✓ %d/%d", reviewed, #entries),
            reviewed == #entries and "SidecarChecklistReviewed" or "SidecarChecklistStatus",
        })

        local summary = _get_summary(entries)

        return title, entries, checklist.root(), summary and { { summary, "SidecarChecklistStatus" } } or nil
    end,

    format_file = function(entry, name)
        local mark = entry.reviewed and { "✓", "SidecarChecklistReviewed" }
            or { _get_pending_mark(entry), "SidecarChecklistPending" }
        local on_right = configuration.DATA.checklist.sidebar.mark_position == "right"
        local chunks = {}

        if not on_right then
            vim.list_extend(chunks, { mark, { " " } })
        end

        -- Against a base commit the index does not matter, so the letters are colored by status instead.
        local status_highlight = checklist.base() and _STATUS_HIGHLIGHTS[entry.status] or _STAGE_HIGHLIGHTS[entry.stage]
        vim.list_extend(chunks, { { _STATUS[entry.status] or " ", status_highlight }, { " " } })

        local icon = sidebar.icon(name, false)

        if icon then
            table.insert(chunks, icon)
        end

        table.insert(chunks, { name, entry.reviewed and "SidecarChecklistPending" or nil })

        if entry.old_path then
            table.insert(chunks, { " ← " .. entry.old_path, "SidecarChecklistStatus" })
        end

        return chunks, on_right and { mark, { sidebar.PADDING } } or nil
    end,

    open = function(entry)
        local index = _find_index(entry.path)

        if not index then
            vim.notify(
                string.format('Sidecar: "%s" is no longer in the review checklist.', entry.path),
                vim.log.levels.ERROR
            )

            return
        end

        checklist.jump(index)
    end,

    toggle = function(entry)
        checklist.toggle_path(entry.path)
    end,

    refresh = function()
        checklist.refresh()
    end,

    find = function(bufnr)
        local index = checklist.find(bufnr)

        return index and checklist.entries()[index].path or nil
    end,
}

return M
