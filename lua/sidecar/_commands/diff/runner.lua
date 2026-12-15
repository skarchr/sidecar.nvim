--- Show every change of a buffer compared to HEAD or to a review base, inline and all at once.
---
--- Deleted lines are drawn as virtual lines above the code that replaced them.
--- Added and changed lines are highlighted.

local git = require("sidecar._core.git")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_diff")

--- `vim.diff` was renamed to `vim.text.diff` in Neovim 0.11.
---@diagnostic disable-next-line: deprecated Kept for Neovim 0.10.
local _diff = vim.text and vim.text.diff or vim.diff

--- Scroll deleted lines horizontally along with the text. Neovim 0.10 has no `virt_lines_overflow`
--- and always keeps virtual lines in place.
local _VIRTUAL_LINES_OVERFLOW = vim.fn.has("nvim-0.11") == 1 and "scroll" or nil

---@class sidecar._DiffState
---@field root string The repository root.
---@field path string The file path relative to `root`.
---@field base string? The hash of the commit to compare with, or nil to follow HEAD.
---@field head_sha string? The commit that `old_lines` came from.
---@field old_lines string[] The old version of the file. Empty for new files.
---@field augroup integer The autocommands that keep the diff up to date.
---@field timer uv.uv_timer_t? The debounce timer for text changes.

---@type table<integer, sidecar._DiffState>
local _STATES = {}

--- A diff hunk: `{ start_old, count_old, start_new, count_new }`, like `vim.diff()` indices.
---@alias sidecar.Hunk integer[]

--- Compare two versions of a file.
---
---@param old_lines string[] The old version.
---@param new_lines string[] The current version.
---@return sidecar.Hunk[] # Every changed region.
function M.compute_hunks(old_lines, new_lines)
    local old_text = #old_lines > 0 and table.concat(old_lines, "\n") .. "\n" or ""
    local new_text = #new_lines > 0 and table.concat(new_lines, "\n") .. "\n" or ""

    ---@diagnostic disable-next-line: return-type-mismatch
    return _diff(old_text, new_text, { result_type = "indices", algorithm = "histogram" })
end

--- Get the display width of the widest line of a buffer.
---
---@param bufnr integer The buffer.
---@param tab string The text that replaces a tab, for the buffer's 'tabstop'.
---@return integer # The width, in screen cells.
local function _get_widest_line_width(bufnr, tab)
    local widest = 0

    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
        widest = math.max(widest, vim.fn.strdisplaywidth((line:gsub("\t", tab))))
    end

    return widest
end

--- Turn deleted lines into virtual lines that fill the width of the editor.
---
--- The lines are padded to `width`, past the widest line of the buffer, so they stay filled when the
--- window is scrolled horizontally.
---
---@param lines string[] The deleted lines.
---@param tab string The text that replaces a tab, for the buffer's 'tabstop'.
---@param width integer The display width to pad every line to.
---@return table[] # The value for the `virt_lines` extmark option.
local function _to_virtual_lines(lines, tab, width)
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
    local tab = string.rep(" ", vim.bo[bufnr].tabstop)
    -- Measured once, when the first hunk with deleted lines needs it: measuring for every hunk is
    -- slow in a long file with many hunks.
    ---@type integer?
    local width = nil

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
            width = width or _get_widest_line_width(bufnr, tab) + vim.o.columns

            vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, math.min(row, line_count - 1), 0, {
                virt_lines = _to_virtual_lines(deleted, tab, width),
                virt_lines_above = above,
                virt_lines_overflow = _VIRTUAL_LINES_OVERFLOW,
            })
        end
    end
end

--- Diff the buffer against its old version and draw the result.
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

--- Load the old version of the buffer's file: from the base, or from HEAD if HEAD moved since the last load.
---
---@param state sidecar._DiffState The buffer's diff state.
---@return boolean # True on success. Errors are reported to the user.
local function _load_old_lines(state)
    local head_sha = state.base or git.head_sha(state.root)

    if head_sha == state.head_sha and state.head_sha then
        return true
    end

    local fallback = require("sidecar._core.configuration").DATA.checklist.rename_threshold
    local threshold, message = git.rename_threshold(state.root, fallback)
    local old_lines

    if threshold then
        old_lines, message = git.show_old_version(state.root, state.base or "HEAD", state.path, threshold)
    end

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
--- A buffer that already shows its diff against another commit switches to `base`.
---
---@param bufnr integer The buffer.
---@param base string? The hash of the commit to compare with. Defaults to HEAD, following it when it moves.
---@return boolean # True on success. Errors are reported to the user.
function M.enable(bufnr, base)
    if _STATES[bufnr] then
        if _STATES[bufnr].base == base then
            return true
        end

        M.disable(bufnr)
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
        base = base,
        old_lines = {},
        augroup = vim.api.nvim_create_augroup("sidecar_diff_" .. bufnr, { clear = true }),
    }

    if not _load_old_lines(state) then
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
            if _load_old_lines(state) then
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

    -- The group may already be deleted, e.g. by `:augroup! sidecar_diff_1`, and deleting it again fails
    -- with E367. Either way its autocommands are gone.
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

--- Find the line each hunk starts on, where hunk navigation puts the cursor.
---
--- A pure deletion starts on the line its deleted lines are drawn at.
---
---@param hunks sidecar.Hunk[] The changes.
---@param line_count integer The number of lines in the buffer.
---@return integer[] # The 1-based line of each hunk, in hunk order.
function M.hunk_lines(hunks, line_count)
    local lines = {}

    for _, hunk in ipairs(hunks) do
        table.insert(lines, math.min(math.max(hunk[3], 1), line_count))
    end

    return lines
end

--- Move the cursor to the next or previous change of the inline diff.
---
--- Wraps around the end of the buffer when 'wrapscan' is set.
---
---@param bufnr integer The buffer, shown in the current window.
---@param direction "next" | "prev" Where to look for the change.
function M.jump(bufnr, direction)
    local state = _STATES[bufnr]

    if not state then
        vim.notify(
            string.format("Sidecar: Buffer %d does not show its inline diff. Show it with :Sidecar diff.", bufnr),
            vim.log.levels.ERROR
        )

        return
    end

    -- Diff now instead of reusing the drawn hunks: a redraw may still wait for its debounce.
    local new_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local lines = M.hunk_lines(M.compute_hunks(state.old_lines, new_lines), #new_lines)

    if vim.tbl_isempty(lines) then
        vim.notify(string.format("Sidecar: No changes in buffer %d.", bufnr), vim.log.levels.INFO)

        return
    end

    local cursor = vim.api.nvim_win_get_cursor(0)[1]
    local target = nil

    if direction == "next" then
        for _, line in ipairs(lines) do
            if line > cursor then
                target = line

                break
            end
        end

        if not target and vim.o.wrapscan then
            target = lines[1]
        end
    else
        for index = #lines, 1, -1 do
            if lines[index] < cursor then
                target = lines[index]

                break
            end
        end

        if not target and vim.o.wrapscan then
            target = lines[#lines]
        end
    end

    if not target then
        vim.notify(
            string.format("Sidecar: No more changes %s.", direction == "next" and "below" or "above"),
            vim.log.levels.INFO
        )

        return
    end

    vim.cmd.normal({ "m'", bang = true })
    vim.api.nvim_win_set_cursor(0, { target, 0 })
    vim.cmd.normal({ "zv", bang = true })
end

--- Show the inline diff of a buffer if it is hidden, or hide it if it is shown.
---
---@param bufnr integer The buffer.
---@param base string? The hash of the commit to compare with when showing the diff. Defaults to HEAD.
function M.toggle(bufnr, base)
    if M.is_enabled(bufnr) then
        M.disable(bufnr)
    else
        M.enable(bufnr, base)
    end
end

return M
