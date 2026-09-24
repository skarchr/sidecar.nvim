--- Show every change of a buffer compared to HEAD, inline and all at once.
---
--- Deleted lines are drawn as virtual lines above the code that replaced them.
--- Added and changed lines are highlighted.

local git = require("sidecar._core.git")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_diff")

--- `vim.diff` was renamed to `vim.text.diff` in Neovim 0.11.
---@diagnostic disable-next-line: deprecated Kept for Neovim 0.10.
local _diff = vim.text and vim.text.diff or vim.diff

---@class sidecar._DiffState
---@field root string The repository root.
---@field path string The file path relative to `root`.
---@field head_sha string? The commit that `old_lines` came from.
---@field old_lines string[] The HEAD version of the file. Empty for new files.
---@field augroup integer The autocommands that keep the diff up to date.
---@field timer uv.uv_timer_t? The debounce timer for text changes.

---@type table<integer, sidecar._DiffState>
local _STATES = {}

--- A diff hunk: `{ start_old, count_old, start_new, count_new }`, like `vim.diff()` indices.
---@alias sidecar.Hunk integer[]

--- Compare two versions of a file.
---
---@param old_lines string[] The HEAD version.
---@param new_lines string[] The current version.
---@return sidecar.Hunk[] # Every changed region.
function M.compute_hunks(old_lines, new_lines)
    local old_text = #old_lines > 0 and table.concat(old_lines, "\n") .. "\n" or ""
    local new_text = #new_lines > 0 and table.concat(new_lines, "\n") .. "\n" or ""

    ---@diagnostic disable-next-line: return-type-mismatch
    return _diff(old_text, new_text, { result_type = "indices", algorithm = "histogram" })
end

--- Turn deleted lines into virtual lines that fill the width of the editor.
---
---@param bufnr integer The buffer, for its 'tabstop'.
---@param lines string[] The deleted lines.
---@return table[] # The value for the `virt_lines` extmark option.
local function _to_virtual_lines(bufnr, lines)
    local tab = string.rep(" ", vim.bo[bufnr].tabstop)
    local width = vim.o.columns
    local virtual_lines = {}

    for _, line in ipairs(lines) do
        local text = line:gsub("\t", tab)
        local padding = math.max(width - vim.fn.strdisplaywidth(text), 0)
        table.insert(virtual_lines, { { text .. string.rep(" ", padding), "SidecarDiffDelete" } })
    end

    return virtual_lines
end

--- Draw hunks in a buffer, replacing whatever was drawn before.
---
---@param bufnr integer The buffer that holds the new version.
---@param hunks sidecar.Hunk[] The changes.
---@param old_lines string[] The old version, to show deleted lines.
function M.render(bufnr, hunks, old_lines)
    vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)

    local line_count = vim.api.nvim_buf_line_count(bufnr)

    for _, hunk in ipairs(hunks) do
        local start_old, count_old, start_new, count_new = unpack(hunk)

        for row = start_new - 1, math.min(start_new + count_new - 1, line_count) - 1 do
            vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, row, 0, { line_hl_group = "SidecarDiffAdd" })
        end

        if count_old > 0 then
            local deleted = vim.list_slice(old_lines, start_old, start_old + count_old - 1)
            local row = math.max(start_new - 1, 0)
            -- A pure deletion reports the line *after which* lines were removed.
            local above = count_new > 0 or start_new == 0

            vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, math.min(row, line_count - 1), 0, {
                virt_lines = _to_virtual_lines(bufnr, deleted),
                virt_lines_above = above,
            })
        end
    end
end

--- Diff the buffer against HEAD and draw the result.
---
---@param bufnr integer The buffer.
local function _update(bufnr)
    local state = _STATES[bufnr]

    if not state or not vim.api.nvim_buf_is_valid(bufnr) then
        return
    end

    local new_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    M.render(bufnr, M.compute_hunks(state.old_lines, new_lines), state.old_lines)
end

--- Load the HEAD version of the buffer's file if HEAD moved since the last load.
---
---@param state sidecar._DiffState The buffer's diff state.
---@return boolean # True on success. Errors are reported to the user.
local function _load_head(state)
    local head_sha = git.head_sha(state.root)

    if head_sha == state.head_sha and state.head_sha then
        return true
    end

    local old_lines, message = git.show_head(state.root, state.path)

    if message then
        vim.notify("Sidecar: " .. message, vim.log.levels.ERROR)

        return false
    end

    state.head_sha = head_sha
    state.old_lines = old_lines or {}

    return true
end

--- Redraw the diff after the user stops typing.
---
---@param bufnr integer The buffer.
local function _schedule_update(bufnr)
    local state = _STATES[bufnr]

    if not state then
        return
    end

    local delay = require("sidecar._core.configuration").DATA.diff.debounce_ms

    if not state.timer then
        state.timer = assert(vim.uv.new_timer())
    end

    state.timer:stop()
    state.timer:start(
        delay,
        0,
        vim.schedule_wrap(function()
            _update(bufnr)
        end)
    )
end

--- Check whether a buffer shows its inline diff.
---
---@param bufnr integer The buffer.
---@return boolean # True if the diff is shown.
function M.is_enabled(bufnr)
    return _STATES[bufnr] ~= nil
end

--- Show the inline diff of a buffer and keep it up to date.
---
---@param bufnr integer The buffer.
---@return boolean # True on success. Errors are reported to the user.
function M.enable(bufnr)
    if _STATES[bufnr] then
        return true
    end

    local name = vim.api.nvim_buf_get_name(bufnr)

    if name == "" or vim.bo[bufnr].buftype ~= "" then
        vim.notify(
            string.format('Sidecar: Buffer %d is not a file, so it has no diff. Name: "%s".', bufnr, name),
            vim.log.levels.ERROR
        )

        return false
    end

    local root, path = git.locate(name)

    if not root then
        vim.notify("Sidecar: " .. (path or "Not inside a git repository."), vim.log.levels.ERROR)

        return false
    end

    require("sidecar._core.highlight").define()

    ---@type sidecar._DiffState
    local state = {
        root = root,
        path = assert(path),
        old_lines = {},
        augroup = vim.api.nvim_create_augroup("sidecar_diff_" .. bufnr, { clear = true }),
    }

    if not _load_head(state) then
        vim.api.nvim_del_augroup_by_id(state.augroup)

        return false
    end

    _STATES[bufnr] = state

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        group = state.augroup,
        buffer = bufnr,
        desc = "Sidecar: Redraw the inline diff after edits.",
        callback = function()
            _schedule_update(bufnr)
        end,
    })

    vim.api.nvim_create_autocmd({ "BufWritePost", "BufEnter", "FocusGained" }, {
        group = state.augroup,
        buffer = bufnr,
        desc = "Sidecar: Redraw the inline diff when HEAD may have moved.",
        callback = function()
            if _load_head(state) then
                _update(bufnr)
            end
        end,
    })

    vim.api.nvim_create_autocmd("BufWipeout", {
        group = state.augroup,
        buffer = bufnr,
        desc = "Sidecar: Forget the inline diff of a closed buffer.",
        callback = function()
            M.disable(bufnr)
        end,
    })

    _update(bufnr)

    return true
end

--- Hide the inline diff of a buffer.
---
---@param bufnr integer The buffer.
function M.disable(bufnr)
    local state = _STATES[bufnr]

    if not state then
        return
    end

    _STATES[bufnr] = nil

    if state.timer then
        state.timer:stop()
        state.timer:close()
    end

    pcall(vim.api.nvim_del_augroup_by_id, state.augroup)

    if vim.api.nvim_buf_is_valid(bufnr) then
        vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)
    end
end

--- Hide the inline diff of every buffer.
function M.disable_all()
    for bufnr in pairs(_STATES) do
        M.disable(bufnr)
    end
end

--- Show the inline diff of a buffer if it is hidden, or hide it if it is shown.
---
---@param bufnr integer The buffer.
function M.toggle(bufnr)
    if M.is_enabled(bufnr) then
        M.disable(bufnr)
    else
        M.enable(bufnr)
    end
end

return M
