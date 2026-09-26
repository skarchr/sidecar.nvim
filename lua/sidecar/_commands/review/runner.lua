--- A review session: the checklist of changed files, with inline diffs turned on
--- automatically and commands to step through the unreviewed files.

local checklist = require("sidecar._commands.checklist.runner")
local diff = require("sidecar._commands.diff.runner")
local sidebar = require("sidecar._core.sidebar")

local M = {}

---@type integer? The autocommand group of the active session.
local _AUGROUP = nil

--- Show the inline diff if the buffer is a file in the checklist.
---
---@param bufnr integer The buffer.
local function _enable_diff_if_listed(bufnr)
    local index = checklist.find(bufnr)

    if index and checklist.entries()[index].status ~= "deleted" then
        diff.enable(bufnr)
    end
end

--- Check that a session is running, and report an error if not.
---
---@return boolean # True if a session is running.
local function _require_session()
    if _AUGROUP then
        return true
    end

    vim.notify("Sidecar: No review in progress. Run :Sidecar review.", vim.log.levels.ERROR)

    return false
end

--- Start a review of the repository in the current directory.
function M.start()
    local entries = checklist.open()

    if not entries then
        return
    end

    if vim.tbl_isempty(entries) then
        vim.notify("Sidecar: There are no changed files to review.", vim.log.levels.INFO)

        return
    end

    _AUGROUP = vim.api.nvim_create_augroup("sidecar_review", { clear = true })

    vim.api.nvim_create_autocmd("BufEnter", {
        group = _AUGROUP,
        desc = "Sidecar: Show the inline diff of files under review.",
        callback = function(arguments)
            _enable_diff_if_listed(arguments.buf)
        end,
    })

    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(bufnr) then
            _enable_diff_if_listed(bufnr)
        end
    end

    vim.cmd.redrawstatus({ bang = true })
end

--- Mark the current file reviewed and open the next unreviewed file.
function M.next()
    if not _require_session() then
        return
    end

    local entries = checklist.refresh()

    if not entries then
        return
    end

    local current = checklist.find(vim.api.nvim_get_current_buf())

    if current and not entries[current].reviewed then
        checklist.set_reviewed(entries[current], true)
        entries = checklist.refresh()

        if not entries then
            return
        end
    end

    local start = current or vim.fn.getqflist({ id = checklist.list_id(), idx = 0 }).idx - 1

    for offset = 1, #entries do
        local index = (start + offset - 1) % #entries + 1

        if not entries[index].reviewed then
            checklist.jump(index)

            return
        end
    end

    vim.notify(string.format("Sidecar: All %d files are reviewed.", #entries), vim.log.levels.INFO)
end

--- Open the previous file in the checklist, reviewed or not.
function M.prev()
    if not _require_session() then
        return
    end

    local entries = checklist.refresh()

    if not entries or vim.tbl_isempty(entries) then
        return
    end

    local current = checklist.find(vim.api.nvim_get_current_buf())
        or vim.fn.getqflist({ id = checklist.list_id(), idx = 0 }).idx

    checklist.jump((current - 2) % #entries + 1)
end

--- Show the checklist again, e.g. after closing its window or picker.
function M.show()
    if not _require_session() then
        return
    end

    checklist.show()
end

--- End the review session and hide every inline diff.
function M.done()
    if not _require_session() then
        return
    end

    vim.api.nvim_del_augroup_by_id(assert(_AUGROUP))
    _AUGROUP = nil
    diff.disable_all()

    if sidebar.is_showing("checklist") then
        sidebar.close()
    end

    vim.cmd.redrawstatus({ bang = true })
    vim.notify("Sidecar: Review ended.", vim.log.levels.INFO)
end

--- Check whether a review session is running.
---
---@return boolean # True if a session is running.
function M.is_active()
    return _AUGROUP ~= nil
end

--- Summarize the running review for a statusline.
---
---@param bufnr integer The buffer whose reviewed mark to report.
---@return sidecar.ReviewStatus? # The progress, or nil if no review is running.
function M.status(bufnr)
    if not M.is_active() then
        return nil
    end

    local entries = checklist.entries()
    local reviewed = #vim.tbl_filter(function(entry)
        return entry.reviewed
    end, entries)
    local index = checklist.find(bufnr)
    local current = nil

    if index then
        current = entries[index].reviewed
    end

    return { reviewed = reviewed, total = #entries, current = current }
end

return M
