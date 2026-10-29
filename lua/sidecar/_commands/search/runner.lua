--- Search the changes under review: the changed files, or every line of them, removed lines included.
---
--- Everything is searched in memory: the removed lines come from one `git diff-index`, and the added and
--- unchanged lines from the changed files on disk. A grep of the working tree could not find removed code.
---
--- The search is handed to a provider as a `sidecar.SearchRequest`, so any picker can show it.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local git = require("sidecar._core.git")

local M = {}

--- Changed files larger than this are listed, but only their removed lines are searched.
M.MAX_FILE_BYTES = 1024 * 1024

--- Report an error to the user.
---
---@param message string The error.
local function _error(message)
    vim.notify("Sidecar search: " .. message, vim.log.levels.ERROR)
end

--- Find the changes to search: those of the running review, or else the uncommitted changes.
---
---@return sidecar.ChecklistEntry[]? # The changed files.
---@return string? # The repository root, or the error message.
---@return string? # The hash of the commit to compare with, or nil for HEAD.
local function _get_changes()
    local review = package.loaded["sidecar._commands.review.runner"]
    local root, message, base

    if review and review.is_active() then
        root = checklist.root()
        base = checklist.base()
    else
        root, message = git.root(vim.fn.getcwd())
    end

    if not root then
        return nil, message or "Not inside a git repository."
    end

    local entries
    entries, message = checklist.build(root, base)

    if not entries then
        return nil, message or "Could not list the changed files."
    end

    return entries, root, base
end

--- Read the current version of a changed file from disk: the version `git diff-index` compares.
---
---@param entry sidecar.ChecklistEntry The file. Not a deleted one.
---@return string[]? # The lines, or nil for binary files and files larger than `MAX_FILE_BYTES`.
local function _read_current(entry)
    local stat = vim.uv.fs_stat(entry.absolute)

    if not stat or stat.type ~= "file" or stat.size > M.MAX_FILE_BYTES then
        return nil
    end

    local lines = vim.fn.readfile(entry.absolute)

    -- `readfile` stores NUL bytes as newlines inside a line. Treat such files as binary, like git.
    for _, line in ipairs(lines) do
        if line:find("\n", 1, true) then
            return nil
        end
    end

    return lines
end

--- Find `query` in `text` as plain text, matching letter case as `search.case` asks.
---
---@param text string The text to search.
---@param query string The text to find. No character is special.
---@return integer? # The 1-based byte where the first match starts, or nil.
function M.find(text, query)
    local case = configuration.DATA.search.case

    if case == "ignore" or (case == "smart" and query:lower() == query) then
        return (text:lower():find(query:lower(), 1, true))
    end

    return (text:find(query, 1, true))
end

--- List every line of the changed files.
---
--- Removed lines come from the diff. Added and unchanged lines are the current files, told apart by
--- the added line numbers of the same diff. Removed lines come right before the line they are drawn
--- above, so the list reads like the inline diff.
---
---@param root string The repository root.
---@param base string? The hash of the commit to compare with, or nil for HEAD.
---@param entries sidecar.ChecklistEntry[] The changed files.
---@return sidecar.SearchLine[] # The lines, in checklist order.
local function _list_lines(root, base, entries)
    local lines = {}
    local threshold, message = git.rename_threshold(root, configuration.DATA.checklist.rename_threshold)
    local changed = nil

    if threshold then
        changed, message = git.changed_lines(root, base or "HEAD", threshold)
    end

    if not changed then
        _error(message or "Could not read the changed lines.")

        return lines
    end

    ---@type table<string, sidecar.ChangedLine[]> The removed lines of each path, in order.
    local removed = {}

    ---@type table<string, table<integer, boolean>> The added line numbers of each path.
    local added = {}

    for _, line in ipairs(changed) do
        if line.side == "removed" then
            removed[line.path] = removed[line.path] or {}
            table.insert(removed[line.path], line)
        else
            added[line.path] = added[line.path] or {}
            added[line.path][line.lnum] = true
        end
    end

    for _, entry in ipairs(entries) do
        local deleted = entry.status == "deleted"
        local filename = not deleted and entry.absolute or nil
        local bufnr = deleted and checklist.deleted_buffer(root, base, entry.path) or nil
        local pending = removed[entry.path] or {}
        local next_removed = 1

        --- Add the removed lines that are drawn before line `lnum` of the new version.
        ---
        ---@param lnum number The line, or `math.huge` for the rest.
        local function add_removed_before(lnum)
            while pending[next_removed] do
                local line = pending[next_removed]

                -- A pure deletion is drawn below its line, so it comes before the line after.
                if line.lnum + (line.below and 1 or 0) > lnum then
                    return
                end

                table.insert(lines, {
                    kind = "line",
                    path = entry.path,
                    status = entry.status,
                    change = "removed",
                    text = line.text,
                    lnum = line.lnum,
                    old_lnum = line.old_lnum,
                    filename = filename,
                    bufnr = bufnr,
                })
                next_removed = next_removed + 1
            end
        end

        if not deleted then
            -- New files are not in a diff with HEAD when untracked, or in a repository without commits.
            local all_added = entry.status == "untracked" or entry.status == "added"
            local added_lines = added[entry.path] or {}

            for lnum, text in ipairs(_read_current(entry) or {}) do
                add_removed_before(lnum)
                table.insert(lines, {
                    kind = "line",
                    path = entry.path,
                    status = entry.status,
                    change = (all_added or added_lines[lnum]) and "added" or "unchanged",
                    text = text,
                    lnum = lnum,
                    filename = filename,
                })
            end
        end

        -- Lines removed at the end of the file, and every line of a deleted file.
        add_removed_before(math.huge)
    end

    return lines
end

--- Open a search item in a normal window, with the inline diff shown.
---
---@param item sidecar.SearchItem The file or line.
---@param base string? The hash of the commit to compare with, or nil for HEAD.
function M.open(item, base)
    local sidebar = require("sidecar._core.sidebar")

    if sidebar.is_sidebar(vim.api.nvim_get_current_buf()) then
        vim.api.nvim_set_current_win(sidebar.target_window())
    elseif vim.bo.buftype == "quickfix" then
        vim.cmd.wincmd("p")
    end

    if item.bufnr then
        vim.api.nvim_win_set_buf(0, item.bufnr)
    else
        vim.cmd.edit({ args = { vim.fn.fnameescape(assert(item.filename)) } })

        -- A removed line is only visible in the inline diff. A review shows it already.
        diff.enable(vim.api.nvim_get_current_buf(), base)
    end

    local last = vim.api.nvim_buf_line_count(0)
    vim.api.nvim_win_set_cursor(0, { math.min(math.max(item.lnum, 1), last), 0 })

    -- Centering keeps the removed lines drawn above the cursor line on screen.
    vim.cmd.normal({ args = { "zz" }, bang = true })
end

--- Build the request that every provider gets.
---
---@param mode sidecar.SearchMode The mode to start in.
---@param query string? The text to start with.
---@return sidecar.SearchRequest? # The request, or nil on error (already reported).
function M.request(mode, query)
    local entries, root, base = _get_changes()

    if not entries then
        _error(root or "Could not list the changed files.")

        return nil
    end

    root = assert(root)

    ---@type sidecar.SearchLine[]? Read on first use: files mode never needs them.
    local all_lines = nil
    local settings = configuration.DATA.search

    ---@type sidecar.SearchRequest
    return {
        mode = mode,
        query = query,
        include = vim.deepcopy(settings.include),
        title = base and ("Changes since " .. base:sub(1, 7)) or "Uncommitted changes",
        root = root,
        base = base,
        files = function()
            return vim.tbl_map(function(entry)
                local deleted = entry.status == "deleted"

                ---@type sidecar.SearchFile
                return {
                    kind = "file",
                    path = entry.path,
                    old_path = entry.old_path,
                    status = entry.status,
                    reviewed = entry.reviewed,
                    lnum = entry.line,
                    filename = not deleted and entry.absolute or nil,
                    bufnr = deleted and checklist.deleted_buffer(root, base, entry.path) or nil,
                }
            end, entries)
        end,
        lines = function(include)
            include = include or settings.include
            all_lines = all_lines or _list_lines(root, base, entries)

            return vim.tbl_filter(function(line)
                return include[line.change] == true
            end, all_lines)
        end,
        find = M.find,
        open = function(item)
            M.open(item, base)
        end,
    }
end

--- Get the provider to use: `search.provider`, or else the one that matches `checklist.provider`.
---
---@return sidecar.SearchProvider # The provider.
local function _get_provider()
    local provider = configuration.DATA.search.provider

    if provider ~= nil then
        return provider
    end

    local checklist_provider = configuration.DATA.checklist.provider

    if checklist_provider == "sidebar" then
        return "sidebar"
    end

    if checklist_provider == "snacks" then
        return "snacks"
    end

    -- Trouble shows the quickfix list.
    return "quickfix"
end

--- Search the changes with the configured provider.
---
---@param mode sidecar.SearchMode? The mode to start in. Defaults to `search.mode`.
---@param query string? The text to start with.
function M.search(mode, query)
    local request = M.request(mode or configuration.DATA.search.mode, query)

    if not request then
        return
    end

    local provider = _get_provider()

    if type(provider) == "function" then
        -- The provider is the user's code: report its failure with the stack trace.
        local ok, message = xpcall(provider, debug.traceback, request)

        if not ok then
            _error("The search.provider function failed: " .. tostring(message))
        end

        return
    end

    if provider == "sidebar" then
        require("sidecar._commands.search.sidebar").open(request)
    elseif provider == "snacks" then
        require("sidecar._commands.search.snacks_picker").open(request)
    elseif provider == "quickfix" then
        require("sidecar._commands.search.quickfix").open(request)
    else
        _error(string.format('Unknown search.provider "%s".', provider))
    end
end

return M
