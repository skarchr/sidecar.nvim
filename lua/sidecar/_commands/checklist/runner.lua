--- The review checklist: every changed file with a reviewed mark, kept in a quickfix list and shown
--- with the configured provider.
---
--- Files are compared with HEAD, or with a base commit picked for the review.

local buffer = require("sidecar._core.buffer")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local git = require("sidecar._core.git")
local list = require("sidecar._core.list")
local sidebar = require("sidecar._core.sidebar")
local store = require("sidecar._core.store")

local M = {}

M.TITLE = "Sidecar review"

local _REVIEWED_FILE = "reviewed.json"
local _DELETED_HASH = "deleted"
local _NAMESPACE = vim.api.nvim_create_namespace("sidecar_checklist")

---@type integer? The quickfix list that shows the checklist.
local _LIST_ID = nil

---@type string? The repository root of the checklist.
local _ROOT = nil

---@type string? The hash of the commit the checklist compares with, or nil for HEAD.
local _BASE = nil

---@type sidecar.ChecklistEntry[] The entries shown in the checklist, from the last refresh.
local _ENTRIES = {}

--- Report an error to the user.
---
---@param message string The error.
local function _error(message)
    vim.notify("Sidecar: " .. message, vim.log.levels.ERROR)
end

--- Get the absolute, symlink-free path of a buffer.
---
---@param bufnr integer The buffer.
---@return string? # The path, or nil if the buffer has no file name.
local function _get_real_path(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)

    if name == "" then
        return nil
    end

    return vim.uv.fs_realpath(name) or name
end

--- Get the name of the commit the checklist compares with.
---
---@return string # `"HEAD"`, or the abbreviated hash of the base.
function M.base_label()
    return _BASE and _BASE:sub(1, 7) or "HEAD"
end

--- Get the name of the scratch buffer that shows the old version of a deleted file.
---
---@param path string The file path relative to the repository root.
---@param base string? The hash of the commit the file is read from, or nil for HEAD.
---@return string # The buffer name, e.g. `sidecar://HEAD/lua/a.lua`.
local function _get_deleted_name(path, base)
    return string.format("sidecar://%s/%s", base and base:sub(1, 7) or "HEAD", path)
end

--- Get the scratch buffer that shows the old version of a deleted file, creating it if needed.
---
---@param root string The repository root.
---@param base string? The hash of the commit to read the file from, or nil for HEAD.
---@param path string The file path relative to `root`.
---@return integer # The buffer.
function M.deleted_buffer(root, base, path)
    local name = _get_deleted_name(path, base)
    local existing = buffer.find(name)

    if existing then
        return existing
    end

    local bufnr = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_name(bufnr, name)

    local lines, message = git.show_file(root, base or "HEAD", path)

    if message then
        _error(message)
    end

    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines or {})
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].readonly = true
    vim.bo[bufnr].filetype = vim.filetype.match({ filename = path }) or ""

    require("sidecar._core.highlight").define()

    for row = 0, #(lines or {}) - 1 do
        vim.api.nvim_buf_set_extmark(bufnr, _NAMESPACE, row, 0, { line_hl_group = "SidecarDiffDelete" })
    end

    return bufnr
end

--- Convert checklist entries into quickfix items.
---
---@param entries sidecar.ChecklistEntry[] The checklist.
---@return table[] # The quickfix items.
local function _to_items(entries)
    local items = {}

    for _, entry in ipairs(entries) do
        local status = entry.status

        if entry.old_path then
            status = string.format("%s from %s", status, entry.old_path)
        end

        local item = {
            lnum = entry.line,
            col = 1,
            text = string.format("[%s] %s", entry.reviewed and "x" or " ", status),
            user_data = { sidecar = { path = entry.path, reviewed = entry.reviewed, status = status } },
        }

        if entry.status == "deleted" then
            item.bufnr = M.deleted_buffer(assert(_ROOT), _BASE, entry.path)
        else
            item.filename = entry.absolute
        end

        table.insert(items, item)
    end

    return items
end

--- Check whether reviewed marks are the staged state of each file.
---
--- A review against a base commit never stages: the index says nothing about committed changes.
---
---@param base string? The hash of the commit the checklist compares with, or nil for HEAD.
---@return boolean # True when `checklist.stage_reviewed` is on and the checklist compares with HEAD.
local function _is_staging(base)
    configuration.initialize_data_if_needed()

    return base == nil and configuration.DATA.checklist.stage_reviewed
end

--- Get the name of the file that stores the reviewed marks of a checklist.
---
---@param base string? The hash of the commit the checklist compares with, or nil for HEAD.
---@return string # The file name. Each base commit has its own file.
local function _get_reviewed_file(base)
    return base and string.format("reviewed-%s.json", base) or _REVIEWED_FILE
end

--- Read the changed files of the repository and whether each one was reviewed.
---
--- With `checklist.stage_reviewed`, a file is reviewed when all its changes are staged.
--- Otherwise it is reviewed when it was marked reviewed and has not changed since.
---
---@param root string The repository root.
---@param base string? The hash of the commit to compare with. Defaults to HEAD.
---@return sidecar.ChecklistEntry[]? # The checklist.
---@return string? # The error message.
function M.build(root, base)
    local threshold, message = git.rename_threshold(root, configuration.DATA.checklist.rename_threshold)

    if not threshold then
        return nil, message
    end

    local files

    if base then
        files, message = git.changed_files(root, base, threshold)
    else
        files, message = git.status(root, threshold)
    end

    if not files then
        return nil, message
    end

    local staging = _is_staging(base)
    local reviewed = {}

    if not staging then
        local saved
        saved, message = store.read(root, _get_reviewed_file(base))

        if not saved then
            return nil, message
        end

        reviewed = saved
    end

    ---@type sidecar.ChecklistEntry[]
    local entries = {}
    local existing = {}

    for _, file in ipairs(files) do
        local absolute = vim.fs.joinpath(root, file.path)

        -- Skip directories, e.g. changed submodules.
        if vim.fn.isdirectory(absolute) == 0 then
            ---@type sidecar.ChecklistEntry
            local entry = vim.tbl_extend(
                "force",
                file,
                { absolute = absolute, hash = _DELETED_HASH, line = 1, hunks = 1, reviewed = false, reviewed_hunks = 0 }
            )
            table.insert(entries, entry)

            if file.status ~= "deleted" then
                table.insert(existing, file.path)
            end
        end
    end

    local hashes
    hashes, message = git.hash_objects(root, existing)

    if not hashes then
        return nil, message
    end

    local changes
    changes, message = git.changes(root, base or "HEAD", threshold)

    if not changes then
        return nil, message
    end

    -- With staging, the hunks that are not staged yet are the ones left to review.
    local unstaged = {}

    if staging then
        local index_changes
        index_changes, message = git.changes(root, "index", threshold)

        if not index_changes then
            return nil, message
        end

        unstaged = index_changes
    end

    for _, entry in ipairs(entries) do
        local change = changes[entry.path]
        entry.hash = hashes[entry.path] or entry.hash
        entry.line = entry.status ~= "deleted" and change and change.line or 1
        -- Untracked, binary, deleted, and only renamed files, and files in a repository without commits,
        -- are one change.
        entry.hunks = change and change.hunks or 1

        if staging then
            entry.reviewed = entry.stage == "staged"

            if entry.stage == "partly_staged" then
                local left = unstaged[entry.path] and unstaged[entry.path].hunks or 0
                entry.reviewed_hunks = math.max(entry.hunks - left, 0)
            else
                entry.reviewed_hunks = entry.reviewed and entry.hunks or 0
            end
        else
            entry.reviewed = reviewed[entry.path] == entry.hash
            entry.reviewed_hunks = entry.reviewed and entry.hunks or 0
        end
    end

    table.sort(entries, function(left, right)
        return left.path < right.path
    end)

    return entries, nil
end

--- Rebuild the checklist from the files that changed and update the quickfix list.
---
---@param index integer? The item to select. Defaults to the currently selected item.
---@return sidecar.ChecklistEntry[]? # The checklist, or nil on error (already reported).
function M.refresh(index)
    if not _ROOT then
        local root, message = git.root(vim.fn.getcwd())

        if not root then
            _error(message or "Not inside a git repository.")

            return nil
        end

        _ROOT = root
    end

    local entries, message = M.build(_ROOT, _BASE)

    if not entries then
        _error(message or "Could not build the checklist.")

        return nil
    end

    if not index and _LIST_ID then
        index = vim.fn.getqflist({ id = _LIST_ID, idx = 0 }).idx
    end

    _ENTRIES = entries
    _LIST_ID = list.set(_LIST_ID, M.TITLE, _to_items(entries), index)
    sidebar.update("checklist")
    vim.cmd.redrawstatus({ bang = true })

    return entries
end

--- Find the checklist entry of a buffer.
---
---@param bufnr integer The buffer: a changed file or the scratch buffer of a deleted file.
---@return integer? # The index of the entry in the last refreshed checklist.
function M.find(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)
    local path = _get_real_path(bufnr)

    for index, entry in ipairs(_ENTRIES) do
        if entry.absolute == path or name == _get_deleted_name(entry.path, _BASE) then
            return index
        end
    end

    return nil
end

--- Get the entries from the last refresh.
---
---@return sidecar.ChecklistEntry[] # The checklist.
function M.entries()
    return _ENTRIES
end

--- Get the repository root of the checklist.
---
---@return string? # The root, or nil if the checklist was never shown.
function M.root()
    return _ROOT
end

--- Get the base commit of the checklist.
---
---@return string? # The hash of the commit the checklist compares with, or nil for HEAD.
function M.base()
    return _BASE
end

--- Get the quickfix list id of the checklist.
---
---@return integer? # The id, or nil if the checklist was never shown.
function M.list_id()
    return _LIST_ID
end

--- Stage or unstage every change of an entry.
---
---@param root string The repository root.
---@param entry sidecar.ChecklistEntry The file.
---@param staged boolean True to stage the file, false to unstage it.
---@return boolean # True on success. Errors are reported to the user.
local function _set_staged(root, entry, staged)
    local message

    if staged then
        -- The index no longer has the old path of a rename, so `git add` would reject it.
        message = git.stage(root, { entry.path })
    else
        -- Unstage both paths of a rename, or the old path stays deleted in the index.
        message = git.unstage(root, { entry.path, entry.old_path })
    end

    if message then
        _error(message)

        return false
    end

    entry.stage = staged and "staged" or "unstaged"
    entry.reviewed = staged
    entry.reviewed_hunks = staged and entry.hunks or 0

    return true
end

--- Save the reviewed mark of an entry.
---
--- With `checklist.stage_reviewed`, stage the file to mark it and unstage it to clear the mark.
---
---@param entry sidecar.ChecklistEntry The file to mark.
---@param reviewed boolean True to mark it reviewed, false to clear the mark.
---@return boolean # True on success. Errors are reported to the user.
function M.set_reviewed(entry, reviewed)
    local root = assert(_ROOT)

    if _is_staging(_BASE) then
        return _set_staged(root, entry, reviewed)
    end

    local reviewed_file = _get_reviewed_file(_BASE)
    local data, message = store.read(root, reviewed_file)

    if not data then
        _error(message or "Could not read the reviewed files.")

        return false
    end

    data[entry.path] = reviewed and entry.hash or nil
    message = store.write(root, reviewed_file, data)

    if message then
        _error(message)

        return false
    end

    entry.reviewed = reviewed
    entry.reviewed_hunks = reviewed and entry.hunks or 0

    return true
end

--- Find the index of a file in the last refreshed checklist.
---
---@param path string The file path relative to the repository root.
---@return integer? # The index, or nil if the file is not in the checklist.
local function _find_path(path)
    for index, entry in ipairs(_ENTRIES) do
        if entry.path == path then
            return index
        end
    end

    return nil
end

--- Find which checklist entry the user means: the item under the cursor in the
--- checklist window or the sidebar, or the file in the current buffer.
---
---@return integer? # The index of the entry.
local function _get_target_index()
    local bufnr = vim.api.nvim_get_current_buf()

    if sidebar.is_sidebar(bufnr) then
        local entry = sidebar.get_cursor_item("checklist")

        return entry and _find_path(entry.path)
    end

    if vim.bo[bufnr].buftype == "quickfix" then
        if _LIST_ID and vim.fn.getqflist({ id = 0 }).id == _LIST_ID then
            return vim.fn.line(".")
        end

        return nil
    end

    return M.find(bufnr)
end

--- Flip the reviewed mark of an entry and update the list.
---
---@param index integer The index of the entry in the last refreshed checklist.
local function _toggle(index)
    local entry = _ENTRIES[index]

    if M.set_reviewed(entry, not entry.reviewed) then
        M.refresh(index)
    end
end

--- Toggle the reviewed mark of the current file or of the checklist item under the cursor.
function M.toggle_reviewed()
    if not _LIST_ID then
        _error("There is no review checklist. Run :Sidecar review.")

        return
    end

    local index = _get_target_index()

    -- Make sure the entries match what git reports right now.
    if not M.refresh(index) then
        return
    end

    if not index or not _ENTRIES[index] then
        _error(string.format('"%s" is not in the review checklist.', vim.api.nvim_buf_get_name(0)))

        return
    end

    _toggle(index)
end

--- Toggle the reviewed mark of a file, after refreshing the checklist.
---
---@param path string The file path relative to the repository root.
function M.toggle_path(path)
    if not M.refresh() then
        return
    end

    local index = _find_path(path)

    if not index then
        _error(string.format('"%s" is no longer in the review checklist.', path))

        return
    end

    _toggle(index)
end

--- Open the checklist entry at `index` in a normal window.
---
---@param index integer The 1-based entry index.
function M.jump(index)
    list.make_current(assert(_LIST_ID))

    -- Jump from a normal window, not from the quickfix window or the sidebar.
    if vim.bo.buftype == "quickfix" then
        vim.cmd.wincmd("p")
    elseif sidebar.is_sidebar(vim.api.nvim_get_current_buf()) then
        vim.api.nvim_set_current_win(sidebar.target_window())
    end

    vim.cmd.cc({ count = index, mods = { silent = true } })
end

--- Draw a checklist item in the snacks picker as `<mark> <icon><path> <status>`.
---
--- The mark is `✓` for a reviewed file and `—` for a file still to review.
---
---@param item table The snacks item. The snacks `qf` finder keeps the raw quickfix item as `item.item`.
---@param picker table The snacks picker.
---@return table[] # The snacks highlight chunks.
local function _format_snacks_item(item, picker)
    local data = vim.tbl_get(item, "item", "user_data", "sidecar") or {}

    -- Every item points at line 1. Drop the position so snacks does not show `:1` after the path.
    local file = vim.tbl_extend("force", {}, item)
    file.pos = nil

    require("sidecar._core.highlight").define()

    local chunks = data.reviewed and { { "✓ ", "SidecarChecklistReviewed" } }
        or { { "— ", "SidecarChecklistPending" } }
    vim.list_extend(chunks, require("snacks").picker.format.filename(file, picker))
    table.insert(chunks, { data.status or "", "SidecarChecklistStatus" })

    return chunks
end

--- Preview a changed file in the snacks picker, with its inline diff.
---
--- Snacks previews a file that is not loaded in its own scratch buffer, which has no diff.
--- Draw the diff there. A loaded buffer is shown as it is, with whatever diff it has.
---
---@param ctx table The snacks preview context. `ctx.buf` is the buffer the preview shows.
---@param root string The repository root.
---@param base string? The hash of the commit to compare with, or nil for HEAD.
---@param path string The file path relative to `root`.
---@return boolean? # False when snacks could not preview the file.
function M.preview_snacks_file(ctx, root, base, path)
    local result = require("snacks").picker.preview.file(ctx)

    if result == false or ctx.buf == ctx.item.buf then
        return result
    end

    local absolute = vim.fs.joinpath(root, path)
    local stat = vim.uv.fs_stat(absolute)

    -- Reading a symlink to e.g. /dev/zero would never finish.
    if not stat or stat.type ~= "file" or vim.fn.filereadable(absolute) == 0 then
        return result
    end

    -- Skip previews that show a message instead of the file, e.g. for an empty file.
    local new_lines = vim.fn.readfile(absolute)

    if vim.api.nvim_buf_line_count(ctx.buf) ~= #new_lines then
        return result
    end

    local threshold, message = git.rename_threshold(root, configuration.DATA.checklist.rename_threshold)
    local old_lines

    if threshold then
        old_lines, message = git.show_old_version(root, base or "HEAD", path, threshold)
    end

    if message then
        _error(message)

        return result
    end

    old_lines = old_lines or {}
    require("sidecar._core.highlight").define()
    diff.render(ctx.buf, diff.compute_hunks(old_lines, new_lines), old_lines)

    return result
end

--- Preview a checklist item in the snacks picker, with its inline diff.
---
---@param ctx table The snacks preview context. The snacks `qf` finder keeps the raw quickfix item as `ctx.item.item`.
---@return boolean? # False when snacks could not preview the file.
local function _preview_snacks_item(ctx)
    local path = vim.tbl_get(ctx.item, "item", "user_data", "sidecar", "path")

    if not path or not _ROOT then
        return require("snacks").picker.preview.file(ctx)
    end

    return M.preview_snacks_file(ctx, _ROOT, _BASE, path)
end

--- Actions added to the snacks picker that shows the checklist.
---@type table<string, fun(picker: table): nil>
local _SNACKS_ACTIONS = {
    --- Toggle the reviewed mark of the item under the cursor and redraw the picker.
    ---
    ---@param picker table The snacks picker.
    sidecar_toggle_reviewed = function(picker)
        local item = picker:current()
        local path = item and vim.tbl_get(item, "item", "user_data", "sidecar", "path")

        -- Nothing to toggle when the filter matches no item.
        if not path then
            return
        end

        M.toggle_path(path)
        picker:refresh()
    end,
}

--- Build the options for the snacks picker that shows the checklist.
---
--- The picker starts with its cursor on the file in the current buffer, when that file is in the checklist.
---
---@return table # The snacks picker options.
local function _get_snacks_options()
    local index = M.find(vim.api.nvim_get_current_buf())
    local path = index and _ENTRIES[index].path

    --- Move the picker cursor to the checklist item of the current buffer.
    ---
    ---@param picker table The snacks picker.
    local function on_show(picker)
        if not path then
            return
        end

        for item_index, item in ipairs(picker:items()) do
            if vim.tbl_get(item, "item", "user_data", "sidecar", "path") == path then
                picker.list:view(item_index)

                return
            end
        end
    end

    return {
        actions = _SNACKS_ACTIONS,
        format = _format_snacks_item,
        on_show = on_show,
        preview = _preview_snacks_item,
    }
end

--- Build the options for showing the checklist with any provider.
---
---@return sidecar.ListOptions # The options.
local function _get_list_options()
    return { snacks = _get_snacks_options(), sidebar = require("sidecar._commands.checklist.sidebar").VIEW }
end

--- Build the checklist for the repository of the current directory, open its first file, and show it.
---
--- The first file keeps the focus, except with the snacks picker, which needs it for typing.
--- Nothing is shown when no file changed.
---
---@param base string? The hash of the commit to compare with. Defaults to HEAD.
---@return sidecar.ChecklistEntry[]? # The checklist, or nil on error (already reported).
function M.open(base)
    _ROOT = nil
    _BASE = base

    local entries = M.refresh(1)

    if not entries or vim.tbl_isempty(entries) then
        return entries
    end

    M.jump(1)

    local window = vim.api.nvim_get_current_win()
    list.open(assert(_LIST_ID), _get_list_options())

    -- `:copen` (and trouble, when configured to) moves the focus into the list.
    if configuration.DATA.checklist.provider ~= "snacks" and vim.api.nvim_win_is_valid(window) then
        vim.api.nvim_set_current_win(window)
    end

    return entries
end

--- Refresh the checklist and show it again with the configured provider.
---
--- When the sidebar shows the checklist, close it instead.
---
---@return sidecar.ChecklistEntry[]? # The checklist, or nil on error (already reported).
function M.show()
    if not _LIST_ID then
        _error("There is no review checklist. Run :Sidecar review.")

        return nil
    end

    if sidebar.is_showing("checklist") then
        sidebar.close()

        return _ENTRIES
    end

    local entries = M.refresh()

    if not entries then
        return nil
    end

    list.open(_LIST_ID, _get_list_options())

    return entries
end

--- Forget the checklist. Used by unit tests.
function M.reset()
    _LIST_ID = nil
    _ROOT = nil
    _BASE = nil
    _ENTRIES = {}
end

return M
