--- Show the review checklist in the sidebar: the changed files as a tree, like lazygit.

local checklist = require("sidecar._commands.checklist.runner")
local sidebar = require("sidecar._core.sidebar")

local M = {}

--- The status letters of each file status, as `git status --short` and lazygit show them.
---@type table<sidecar.FileStatus, string>
local _STATUS = {
    modified = "M ",
    added = "A ",
    deleted = "D ",
    renamed = "R ",
    untracked = "??",
}

--- The highlight group of the status letters for each stage state, as lazygit colors them.
---@type table<sidecar.StageState, string>
local _STAGE_HIGHLIGHTS = {
    staged = "SidecarSidebarStaged",
    partly_staged = "SidecarSidebarPartlyStaged",
    unstaged = "SidecarSidebarUnstaged",
}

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

        local title = {
            { "Sidecar review", "SidecarSidebarTitle" },
            {
                string.format("  ✓ %d/%d", reviewed, #entries),
                reviewed == #entries and "SidecarChecklistReviewed" or "SidecarChecklistStatus",
            },
        }

        return title, entries
    end,

    format_file = function(entry, name)
        local chunks = {
            entry.reviewed and { "✓ ", "SidecarChecklistReviewed" } or { "— ", "SidecarChecklistPending" },
            { _STATUS[entry.status] or "  ", _STAGE_HIGHLIGHTS[entry.stage] },
            { " " },
        }

        local icon = sidebar.icon(name, false)

        if icon then
            table.insert(chunks, icon)
        end

        table.insert(chunks, { name, entry.reviewed and "SidecarChecklistPending" or nil })

        if entry.old_path then
            table.insert(chunks, { " ← " .. entry.old_path, "SidecarChecklistStatus" })
        end

        return chunks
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
