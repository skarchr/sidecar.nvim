--- Make sure the inline diff draws every change compared to HEAD.

local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

---@class sidecar._TestDecoration
---@field row integer 0-based row of the extmark.
---@field added boolean? True if the row is highlighted as added.
---@field deleted string[]? The text of the virtual lines, with padding removed.
---@field above boolean? True if the virtual lines are drawn above the row.

--- Describe the inline diff drawn in a buffer.
---
---@param bufnr integer The buffer.
---@return sidecar._TestDecoration[] # One entry per extmark, in buffer order.
local function _get_decorations(bufnr)
    local decorations = {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, { details = true })) do
        local details = assert(mark[4])
        local decoration = { row = mark[2] }

        if details.line_hl_group then
            decoration.added = true
        end

        if details.virt_lines then
            decoration.deleted = {}
            decoration.above = details.virt_lines_above or false

            for _, line in ipairs(details.virt_lines) do
                assert.equal("SidecarDiffDelete", line[1][2])
                table.insert(decoration.deleted, (line[1][1]:gsub("%s+$", "")))
            end
        end

        table.insert(decorations, decoration)
    end

    return decorations
end

describe("inline diff", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = nil
        messages = repo.capture_notifications()
        root = repo.create({ ["file.lua"] = { "a", "b", "c" } })
    end)

    after_each(function()
        diff.disable_all()
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    --- Change file.lua on disk, open it, and show its inline diff.
    ---
    ---@param lines string[] The new file contents.
    ---@return integer # The buffer.
    local function open_with(lines)
        repo.write(root, "file.lua", lines)
        vim.cmd.edit(vim.fs.joinpath(root, "file.lua"))
        vim.cmd("Sidecar diff")

        return vim.api.nvim_get_current_buf()
    end

    it("shows a changed line as the old line above the highlighted new line", function()
        local bufnr = open_with({ "a", "B", "c" })

        assert.same(
            { { row = 1, added = true }, { row = 1, deleted = { "b" }, above = true } },
            _get_decorations(bufnr)
        )
    end)

    it("shows deleted lines below the line before them", function()
        local bufnr = open_with({ "a", "c" })

        assert.same({ { row = 0, deleted = { "b" }, above = false } }, _get_decorations(bufnr))
    end)

    it("shows lines deleted from the top above the first line", function()
        local bufnr = open_with({ "b", "c" })

        assert.same({ { row = 0, deleted = { "a" }, above = true } }, _get_decorations(bufnr))
    end)

    it("highlights added lines", function()
        local bufnr = open_with({ "a", "b", "new 1", "new 2", "c" })

        assert.same({ { row = 2, added = true }, { row = 3, added = true } }, _get_decorations(bufnr))
    end)

    it("highlights every line of an untracked file", function()
        repo.write(root, "new.lua", { "x", "y" })
        vim.cmd.edit(vim.fs.joinpath(root, "new.lua"))

        require("sidecar").toggle_diff()

        assert.same({ { row = 0, added = true }, { row = 1, added = true } }, _get_decorations(0))
    end)

    it("compares a moved file with its old path", function()
        repo.git(root, { "mv", "file.lua", "moved.lua" })
        repo.write(root, "moved.lua", { "a", "B", "c" })
        vim.cmd.edit(vim.fs.joinpath(root, "moved.lua"))

        require("sidecar").toggle_diff()

        assert.same({ { row = 1, added = true }, { row = 1, deleted = { "b" }, above = true } }, _get_decorations(0))
    end)

    it("expands tabs in deleted lines", function()
        repo.write(root, "file.lua", { "\tindented" })
        repo.git(root, { "commit", "-qam", "tabs" })
        vim.cmd.edit(vim.fs.joinpath(root, "file.lua"))
        vim.bo.tabstop = 4
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })

        require("sidecar").toggle_diff()

        assert.same({ "    indented" }, _get_decorations(0)[2].deleted)
    end)

    it("pads the deleted lines of every hunk past the widest line, measuring the buffer once", function()
        local old_lines, new_lines = {}, {}

        for index = 1, 200 do
            table.insert(old_lines, "line " .. index)

            -- Delete every 10th line: 20 hunks, each with one deleted line.
            if index % 10 ~= 0 then
                table.insert(new_lines, "line " .. index)
            end
        end

        new_lines[1] = string.rep("x", 50)
        local bufnr = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
        local hunks = diff.compute_hunks(old_lines, new_lines)
        local original_width = vim.fn.strdisplaywidth
        local calls = 0

        vim.fn.strdisplaywidth = function(...)
            calls = calls + 1

            return original_width(...)
        end

        local ok, message = pcall(diff.render, bufnr, hunks, old_lines)
        vim.fn.strdisplaywidth = original_width
        assert(ok, message)

        -- Once per buffer line, and once per deleted line. Measuring the buffer for each hunk would be 20 times more.
        assert.is_true(calls <= #new_lines + 20 + 1, "strdisplaywidth was called " .. calls .. " times")

        local widths = {}

        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, { details = true })) do
            for _, line in ipairs(mark[4].virt_lines or {}) do
                widths[vim.fn.strdisplaywidth(line[1][1])] = true
            end
        end

        assert.same({ [50 + vim.o.columns] = true }, widths)
        vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("scrolls deleted lines horizontally with the text", function()
        if vim.fn.has("nvim-0.11") == 0 then
            pending("Neovim 0.10 has no virt_lines_overflow, so deleted lines cannot scroll")
            return
        end

        open_with({ "a", string.rep("x", 300), "c" })
        vim.wo.wrap = false
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        vim.cmd.redraw()
        -- Screen row 2 is the deleted "b", drawn above the long line.
        local deleted_attr = vim.fn.screenattr(2, 1)

        vim.cmd.normal({ "250zl", bang = true })
        vim.cmd.redraw()

        assert.equal(" ", vim.fn.screenstring(2, 1))
        assert.equal(deleted_attr, vim.fn.screenattr(2, 1))
        assert.equal(deleted_attr, vim.fn.screenattr(2, vim.api.nvim_win_get_width(0)))
    end)

    it("redraws after the buffer changes", function()
        require("sidecar").setup({ diff = { debounce_ms = 0 } })
        local bufnr = open_with({ "a", "b", "c" })
        assert.same({}, _get_decorations(bufnr))

        vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { "changed" })
        vim.api.nvim_exec_autocmds("TextChanged", { buffer = bufnr })

        assert.is_true(vim.wait(1000, function()
            return #_get_decorations(bufnr) == 2
        end))
    end)

    it("hides the diff when toggled again", function()
        local bufnr = open_with({ "a", "B", "c" })

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarToggleDiff)"), "x", false)

        assert.same({}, _get_decorations(bufnr))
    end)

    it("reports buffers that are not files", function()
        vim.cmd.enew()
        vim.bo.buftype = "nofile"

        vim.cmd("Sidecar diff")

        assert.equal(vim.log.levels.ERROR, messages[1].level)
        assert.matches("is not a file", messages[1].message)
    end)
end)

describe("hunk navigation", function()
    local root
    local messages
    local original_wrapscan

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix" } }
        require("sidecar._commands.checklist.runner").reset()
        messages = repo.capture_notifications()
        original_wrapscan = vim.o.wrapscan
        root = repo.create({ ["file.lua"] = { "1", "2", "3", "4", "5", "6", "7", "8" } })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        diff.disable_all()
        vim.o.wrapscan = original_wrapscan
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    --- Change file.lua on disk, open it, and show its inline diff.
    ---
    ---@param lines string[] The new file contents.
    local function open_with(lines)
        repo.write(root, "file.lua", lines)
        vim.cmd.edit(vim.fs.joinpath(root, "file.lua"))
        vim.cmd("Sidecar diff")
    end

    --- Run a hunk command and get the cursor line after it.
    ---
    ---@param command string The command to run.
    ---@return integer # The cursor line.
    local function cursor_after(command)
        vim.cmd(command)

        return vim.api.nvim_win_get_cursor(0)[1]
    end

    it("moves between changes", function()
        open_with({ "1", "two", "3", "4", "5", "six", "7", "8" })

        assert.equal(2, cursor_after("Sidecar hunk next"))
        assert.equal(6, cursor_after("Sidecar hunk next"))
        assert.equal(2, cursor_after("Sidecar hunk prev"))
        assert.same({}, messages)
    end)

    it("moves with the <Plug> mappings", function()
        open_with({ "1", "two", "3", "4", "5", "six", "7", "8" })

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarNextHunk)"), "x", false)
        assert.equal(2, vim.api.nvim_win_get_cursor(0)[1])

        vim.api.nvim_win_set_cursor(0, { 8, 0 })
        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarPrevHunk)"), "x", false)
        assert.equal(6, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it("lands on the line after which lines were deleted", function()
        open_with({ "1", "2", "3", "5", "6", "7", "8" })

        assert.equal(3, cursor_after("Sidecar hunk next"))
    end)

    it("lands on the first line when lines were deleted from the top", function()
        open_with({ "3", "4", "5", "6", "7", "8" })
        vim.api.nvim_win_set_cursor(0, { 4, 0 })

        assert.equal(1, cursor_after("Sidecar hunk prev"))
    end)

    it("wraps around with 'wrapscan'", function()
        vim.o.wrapscan = true
        open_with({ "1", "two", "3", "4", "5", "six", "7", "8" })
        vim.api.nvim_win_set_cursor(0, { 7, 0 })

        assert.equal(2, cursor_after("Sidecar hunk next"))
        assert.equal(6, cursor_after("Sidecar hunk prev"))
    end)

    it("stops at the last change without 'wrapscan'", function()
        vim.o.wrapscan = false
        open_with({ "1", "two", "3", "4", "5", "six", "7", "8" })
        vim.api.nvim_win_set_cursor(0, { 7, 0 })

        assert.equal(7, cursor_after("Sidecar hunk next"))
        assert.same({ { message = "Sidecar: No more changes below.", level = vim.log.levels.INFO } }, messages)
    end)

    it("finds changes that are not saved yet", function()
        require("sidecar").setup({ diff = { debounce_ms = 10000 } })
        open_with({ "1", "2", "3", "4", "5", "6", "7", "8" })
        vim.api.nvim_buf_set_lines(0, 4, 5, false, { "five" })

        assert.equal(5, cursor_after("Sidecar hunk next"))
    end)

    it("adds the jump to the jumplist", function()
        open_with({ "1", "2", "3", "4", "5", "6", "seven", "8" })
        vim.api.nvim_win_set_cursor(0, { 4, 0 })

        assert.equal(7, cursor_after("Sidecar hunk next"))
        vim.cmd.normal({ vim.keycode("<C-o>"), bang = true })

        assert.equal(4, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it("reports a buffer without changes", function()
        open_with({ "1", "2", "3", "4", "5", "6", "7", "8" })
        local bufnr = vim.api.nvim_get_current_buf()

        vim.cmd("Sidecar hunk next")

        assert.same(
            { { message = string.format("Sidecar: No changes in buffer %d.", bufnr), level = vim.log.levels.INFO } },
            messages
        )
    end)

    it("reports a buffer that does not show its inline diff", function()
        vim.cmd.edit(vim.fs.joinpath(root, "file.lua"))
        local bufnr = vim.api.nvim_get_current_buf()

        vim.cmd("Sidecar hunk next")

        assert.same({
            {
                message = string.format(
                    "Sidecar: Buffer %d does not show its inline diff. Show it with :Sidecar diff.",
                    bufnr
                ),
                level = vim.log.levels.ERROR,
            },
        }, messages)
    end)

    it("tells whether a buffer shows its inline diff", function()
        vim.cmd.edit(vim.fs.joinpath(root, "file.lua"))
        assert.is_false(require("sidecar").is_diff_shown())

        vim.cmd("Sidecar diff")
        assert.is_true(require("sidecar").is_diff_shown())
        assert.is_true(require("sidecar").is_diff_shown(vim.api.nvim_get_current_buf()))
    end)

    it("moves between committed changes when reviewing against a base commit", function()
        repo.write(root, "file.lua", { "1", "two", "3", "4", "5", "six", "7", "8" })
        repo.git(root, { "commit", "-qam", "change" })

        vim.cmd("Sidecar review HEAD~1")
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        assert.equal(2, cursor_after("Sidecar hunk next"))
        assert.equal(6, cursor_after("Sidecar hunk next"))
    end)
end)
