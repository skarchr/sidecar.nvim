--- A review session: the checklist of changed files, with inline diffs turned on
--- automatically and commands to step through the unreviewed files.
---
--- A session compares with HEAD, or with a base commit that stays fixed until the session ends.
--- The base commit is saved, so a review that was running when Neovim quit resumes on the next start.

local checklist = require("sidecar._commands.checklist.runner")
local diff = require("sidecar._commands.diff.runner")
local git = require("sidecar._core.git")
local sidebar = require("sidecar._core.sidebar")
local store = require("sidecar._core.store")

local M = {}

--- Milliseconds to wait after the git index changes before refreshing the checklist.
local _INDEX_DEBOUNCE_MS = 200

--- The file that remembers the base commit of the unfinished review.
local _SESSION_FILE = "session.json"

---@type integer? The autocommand group of the active session.
local _AUGROUP = nil

---@type uv.uv_fs_event_t? Watches the git directory of the active session.
local _WATCHER = nil

---@type uv.uv_timer_t? Waits for git to finish writing the index before refreshing.
local _TIMER = nil

--- Show the inline diff if the buffer is a file in the checklist.
---
---@param bufnr integer The buffer.
local function _enable_diff_if_listed(bufnr)
    local index = checklist.find(bufnr)

    if index and checklist.entries()[index].status ~= "deleted" then
        diff.enable(bufnr, checklist.base())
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

--- Stop watching the git index.
local function _unwatch_index()
    if _WATCHER then
        _WATCHER:close()
        _WATCHER = nil
    end

    if _TIMER then
        _TIMER:close()
        _TIMER = nil
    end
end

--- Refresh the checklist whenever the git index changes, e.g. when files or hunks are
--- staged by gitsigns, lazygit, or a shell.
local function _watch_index()
    local git_dir, message = git.git_dir(assert(checklist.root()))

    if not git_dir then
        vim.notify("Sidecar: Cannot watch the git index: " .. message, vim.log.levels.ERROR)

        return
    end

    local watcher = assert(vim.uv.new_fs_event())
    local timer = assert(vim.uv.new_timer())

    local refresh = vim.schedule_wrap(function()
        if _TIMER == timer then
            checklist.refresh()
        end
    end)

    local ok, error_message = watcher:start(git_dir, {}, function(watch_error, filename)
        if watch_error then
            vim.schedule(function()
                vim.notify(
                    string.format('Sidecar: Stopped watching "%s": %s', git_dir, watch_error),
                    vim.log.levels.ERROR
                )
            end)

            return
        end

        -- libuv passes no file name when the platform cannot tell which file changed. That may be the
        -- index, so refresh.
        if filename == nil or filename == "index" then
            timer:start(_INDEX_DEBOUNCE_MS, 0, refresh)
        end
    end)

    if not ok then
        watcher:close()
        timer:close()
        vim.notify(string.format('Sidecar: Cannot watch "%s": %s', git_dir, error_message), vim.log.levels.ERROR)

        return
    end

    _WATCHER = watcher
    _TIMER = timer
end

--- Read the base commit of the unfinished review, e.g. one that was running when Neovim quit.
---
---@param root string The repository root.
---@return string? # The hash of the base commit, or nil if no review against a base commit was saved.
---@return string? # The error message.
local function _read_saved_base(root)
    local session, message = store.read(root, _SESSION_FILE)

    if not session then
        return nil, message
    end

    if session.base ~= nil and type(session.base) ~= "string" then
        return nil,
            string.format(
                'Could not read "%s": "base" must be a commit hash, got %s.',
                store.path(root, _SESSION_FILE) or _SESSION_FILE,
                vim.inspect(session.base)
            )
    end

    return session.base, nil
end

--- Save the base commit of the review, so `:Sidecar review` resumes it after Neovim restarts.
---
---@param root string The repository root.
---@param base string? The hash of the base commit, or nil to forget the saved one.
local function _save_base(root, base)
    local message = store.write(root, _SESSION_FILE, base and { base = base } or vim.empty_dict())

    if message then
        vim.notify("Sidecar: Cannot save the review to resume it later: " .. message, vim.log.levels.ERROR)
    end
end

--- Offer to pick a base commit when there are no uncommitted changes to review.
local function _offer_pick()
    -- vim.ui.select instead of confirm(): pickers like snacks draw it with a proper cursor.
    vim.ui.select({ "Yes", "No" }, {
        prompt = "No uncommitted changes. Pick a commit to review against?",
    }, function(choice)
        if choice == "Yes" then
            M.pick()
        end
    end)
end

--- Start a review of the repository in the current directory.
---
---@param rev string? The commit to compare with, e.g. `"main"` or a hash. Defaults to the base commit of
---    the unfinished review, else HEAD, which reviews the uncommitted changes. Any other commit reviews every
---    change since it, committed or not.
function M.start(rev)
    local root, message = git.root(vim.fn.getcwd())

    if not root then
        vim.notify("Sidecar review: " .. (message or "Not inside a git repository."), vim.log.levels.ERROR)

        return
    end

    local base
    local resumed = false

    if rev then
        base, message = git.resolve(root, rev)

        if not base then
            vim.notify("Sidecar review: " .. message, vim.log.levels.ERROR)

            return
        end
    else
        local saved
        saved, message = _read_saved_base(root)

        if message then
            vim.notify("Sidecar review: " .. message, vim.log.levels.ERROR)

            return
        end

        -- The commit is gone when e.g. its branch was rebased and git collected the old commits.
        if saved and not git.resolve(root, saved) then
            vim.notify(
                string.format(
                    "Sidecar: The unfinished review compares with %s, which is no longer a commit. "
                        .. "Reviewing the uncommitted changes instead.",
                    saved:sub(1, 7)
                ),
                vim.log.levels.WARN
            )
            saved = nil
        end

        base = saved
        resumed = saved ~= nil
    end

    -- Diffs of the previous session may compare with another commit.
    if _AUGROUP then
        diff.disable_all()
    end

    local entries = checklist.open(base)

    if not entries then
        return
    end

    if vim.tbl_isempty(entries) then
        -- Resuming a review with nothing left to review would say so on every start.
        if resumed then
            _save_base(root, nil)
        end

        if base then
            vim.notify(
                string.format("Sidecar: There are no changes since %s to review.", checklist.base_label()),
                vim.log.levels.INFO
            )
        else
            _offer_pick()
        end

        return
    end

    _save_base(root, base)

    if resumed then
        vim.notify(string.format("Sidecar: Resumed the review since %s.", checklist.base_label()), vim.log.levels.INFO)
    end

    _AUGROUP = vim.api.nvim_create_augroup("sidecar_review", { clear = true })
    _unwatch_index()
    _watch_index()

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

--- Choose a commit from the newest commits of HEAD and review every change since it.
function M.pick()
    local root, message = git.root(vim.fn.getcwd())

    if not root then
        vim.notify("Sidecar review: " .. (message or "Not inside a git repository."), vim.log.levels.ERROR)

        return
    end

    require("sidecar._commands.review.selector").pick(root, M.start)
end

--- Open the next unreviewed file after the current one, wrapping around the checklist.
---
---@param mark_reviewed boolean Mark the current file reviewed first.
local function _open_next_unreviewed(mark_reviewed)
    if not _require_session() then
        return
    end

    local entries = checklist.refresh()

    if not entries then
        return
    end

    local current = checklist.find(vim.api.nvim_get_current_buf())

    if mark_reviewed and current and not entries[current].reviewed then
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
            -- Only a skip can wrap back to the current file: `next` marked it reviewed.
            if index == current then
                vim.notify("Sidecar: No other unreviewed files.", vim.log.levels.INFO)
            else
                checklist.jump(index)
            end

            return
        end
    end

    vim.notify(string.format("Sidecar: All %d files are reviewed.", #entries), vim.log.levels.INFO)
end

--- Mark the current file reviewed and open the next unreviewed file.
function M.next()
    _open_next_unreviewed(true)
end

--- Open the next unreviewed file without marking the current file reviewed.
function M.skip()
    _open_next_unreviewed(false)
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

--- End the review session and hide every inline diff. Then offer to write the review summary.
function M.done()
    if not _require_session() then
        return
    end

    vim.api.nvim_del_augroup_by_id(assert(_AUGROUP))
    _AUGROUP = nil
    _unwatch_index()
    diff.disable_all()
    _save_base(assert(checklist.root()), nil)

    -- A search in the sidebar searches the changes of the review, so it ends with it.
    if sidebar.is_showing("checklist") or sidebar.is_showing("search") then
        sidebar.close()
    end

    vim.cmd.redrawstatus({ bang = true })
    vim.notify("Sidecar: Review ended.", vim.log.levels.INFO)

    if require("sidecar._core.configuration").DATA.comment.summary_prompt ~= "done" then
        return
    end

    local comments = require("sidecar._commands.comment.runner")
    local root, _, summary = comments.all()

    if not root then
        return
    end

    -- vim.ui.select instead of confirm(): pickers like snacks draw it with a proper cursor.
    -- "No" comes first so pickers preselect it: most reviews end without a summary.
    vim.ui.select({ "No", "Yes" }, {
        prompt = summary and "Edit the review summary?" or "Write a review summary?",
    }, function(choice)
        if choice == "Yes" then
            comments.summary()
        end
    end)
end

--- Check whether a review session is running.
---
---@return boolean # True if a session is running.
function M.is_active()
    return _AUGROUP ~= nil
end

--- Get the base commit of the running review.
---
---@return string? # The hash of the commit the review compares with, or nil for HEAD or when no review runs.
function M.base()
    return M.is_active() and checklist.base() or nil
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

    local base = checklist.base() and checklist.base_label() or nil

    return { reviewed = reviewed, total = #entries, current = current, base = base }
end

--- Forget the running review without ending it, as if Neovim quit. Used by unit tests.
function M.reset()
    if _AUGROUP then
        vim.api.nvim_del_augroup_by_id(_AUGROUP)
        _AUGROUP = nil
    end

    _unwatch_index()
    diff.disable_all()
    checklist.reset()
end

return M
