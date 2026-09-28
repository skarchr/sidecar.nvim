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
