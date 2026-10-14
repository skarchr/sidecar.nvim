--- Make sure lists open in the folke/snacks.nvim picker when it is the configured provider.

local checklist = require("sidecar._commands.checklist.runner")
local comment = require("sidecar._commands.comment.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

--- Get the text of every item in the current quickfix list.
---
---@return string[] # The item texts, in list order.
local function _get_texts()
    return vim.tbl_map(function(item)
        return item.text
    end, vim.fn.getqflist())
end

--- Build a stand-in for a snacks picker whose cursor is on the first quickfix item.
---
--- The snacks `qf` finder keeps the raw quickfix item as `item.item`.
---
---@return table # The picker, with a `refreshed` counter.
local function _make_picker()
    local picker = { refreshed = 0 }

    function picker.current()
        return { item = vim.fn.getqflist({ all = true }).items[1] }
    end

    function picker.refresh()
        picker.refreshed = picker.refreshed + 1
    end

    return picker
end

--- Build a stand-in for a snacks picker that lists every quickfix item and records cursor moves.
---
---@return table # The picker, with the viewed item indexes in `viewed`.
local function _make_shown_picker()
    local picker = { viewed = {}, list = {} }

    function picker.items()
        return vim.tbl_map(function(item)
            return { item = item }
        end, vim.fn.getqflist({ all = true }).items)
    end

    function picker.list.view(_, index)
        table.insert(picker.viewed, index)
    end

    return picker
end

--- Get the inline diff drawn in a buffer.
---
---@param bufnr integer The buffer.
---@return table # The rows of added lines in `added`, and the text of deleted lines in `deleted`.
local function _get_diff(bufnr)
    local result = { added = {}, deleted = {} }

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, { details = true })) do
        local row, details = mark[2], assert(mark[4])

        if details.line_hl_group == "SidecarDiffAdd" then
            table.insert(result.added, row)
        end

        for _, line in ipairs(details.virt_lines or {}) do
            table.insert(result.deleted, vim.trim(line[1][1]))
        end
    end

    return result
end

--- Get the text of the comment boxes drawn in a buffer.
---
---@param bufnr integer The buffer.
---@return string[] # One entry per box: the text of its lines, joined.
local function _get_comment_boxes(bufnr)
    local boxes = {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, comment.NAMESPACE, 0, -1, { details = true })) do
        local details = assert(mark[4])

        if details.virt_lines then
            local texts = {}

            for _, line in ipairs(details.virt_lines) do
                for _, chunk in ipairs(line) do
                    table.insert(texts, chunk[1])
                end
            end

            table.insert(boxes, table.concat(texts))
        end
    end

    return boxes
end

--- Write a comment on the first line of a file, then close the file.
---
---@param path string The absolute file path.
---@param body string The comment.
local function _write_comment(path, body)
    vim.cmd.edit(path)
    require("sidecar").comment()
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { body })
    vim.cmd.write()
    vim.cmd.bwipeout({ vim.fn.bufnr(path), bang = true })
end

describe("snacks provider", function()
    local root
    local messages
    local calls

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "snacks" } }
        checklist.reset()
        messages = repo.capture_notifications()
        calls = {}
        package.loaded["snacks"] = {
            picker = {
                qflist = function(options)
                    table.insert(calls, { options = options, list_id = vim.fn.getqflist({ id = 0 }).id })
                end,
                preview = {
                    -- Like snacks: show a file that is not loaded in the preview's own buffer.
                    file = function(ctx)
                        table.insert(calls, { preview = ctx.item })

                        if ctx.buf ~= ctx.item.buf then
                            local path = vim.api.nvim_buf_get_name(ctx.item.buf)
                            vim.api.nvim_buf_set_lines(ctx.buf, 0, -1, false, vim.fn.readfile(path))
                        end
                    end,
                },
                format = {
                    filename = function(item)
                        table.insert(calls, { filename = item })

                        return { { "ICON ", "Icon" }, { vim.fs.basename(item.file), "File" }, { " " } }
                    end,
                },
            },
        }
        root = repo.create({ ["a.lua"] = { "a" }, ["b.lua"] = { "b" } })
        repo.write(root, "a.lua", { "A" })
        repo.write(root, "b.lua", { "B" })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        package.loaded["snacks"] = nil
        vim.g.sidecar_configuration = nil
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    it("opens the checklist in the picker", function()
        vim.cmd("Sidecar review")

        assert.equal(1, #calls)
        assert.equal("Sidecar review", calls[1].options.title)
        assert.equal(checklist.list_id(), calls[1].list_id)
        assert.is_function(calls[1].options.actions.sidecar_toggle_reviewed)
        assert.equal(0, vim.fn.getqflist({ winid = 0 }).winid)
    end)

    it("formats checklist items as a mark, the file, and the status", function()
        require("sidecar").review()
        local item = vim.fn.getqflist({ all = true }).items[1]
        local file = vim.api.nvim_buf_get_name(item.bufnr)

        local chunks = calls[1].options.format({ item = item, file = file, pos = { 1, 0 } }, {})

        assert.same({
            { "— ", "SidecarChecklistPending" },
            { "ICON ", "Icon" },
            { "a.lua", "File" },
            { " " },
            { "modified", "SidecarChecklistStatus" },
        }, chunks)
        assert.equal(file, calls[2].filename.file)
        assert.is_nil(calls[2].filename.pos)
        assert.is_true(vim.api.nvim_get_hl(0, { name = "SidecarChecklistStatus" }).italic)
        assert.equal("Comment", vim.api.nvim_get_hl(0, { name = "SidecarChecklistPending" }).link)
    end)

    it("formats reviewed checklist items with a checked mark", function()
        require("sidecar").review()
        calls[1].options.actions.sidecar_toggle_reviewed(_make_picker())
        local item = vim.fn.getqflist({ all = true }).items[1]

        local chunks = calls[1].options.format({ item = item, file = "a.lua" }, {})

        assert.same({ "✓ ", "SidecarChecklistReviewed" }, chunks[1])
        assert.equal("DiagnosticOk", vim.api.nvim_get_hl(0, { name = "SidecarChecklistReviewed" }).link)
    end)

    it("opens the first file behind the checklist picker and selects it", function()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").review()
        local picker = _make_shown_picker()

        calls[1].options.on_show(picker)

        assert.equal(vim.fs.joinpath(root, "a.lua"), vim.api.nvim_buf_get_name(0))
        assert.same({ 1 }, picker.viewed)
    end)

    it("selects the file of the current buffer when the checklist is shown again", function()
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").checklist()
        local picker = _make_shown_picker()

        calls[2].options.on_show(picker)

        assert.same({ 2 }, picker.viewed)
    end)

    it("keeps the picker cursor when the current buffer is not in the checklist", function()
        require("sidecar").review()
        vim.cmd.enew()
        require("sidecar").checklist()
        local picker = _make_shown_picker()

        calls[2].options.on_show(picker)

        assert.same({}, picker.viewed)
    end)

    it("runs both the selection and the user on_show in the checklist picker", function()
        local shown = {}
        vim.g.sidecar_configuration = {
            checklist = {
                provider = "snacks",
                snacks = {
                    on_show = function(picker)
                        table.insert(shown, picker)
                    end,
                },
            },
        }
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").checklist()
        local picker = _make_shown_picker()

        calls[2].options.on_show(picker)

        assert.same({ 2 }, picker.viewed)
        assert.equal(1, #shown)
        assert.equal(picker, shown[1])
    end)

    it("draws the inline diff in the preview of a file that is not loaded", function()
        require("sidecar").review()
        local item = vim.fn.getqflist({ all = true }).items[2]
        local ctx = { item = { item = item, buf = item.bufnr }, buf = vim.api.nvim_create_buf(false, true) }

        calls[1].options.preview(ctx)

        assert.same({ "B" }, vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false))
        assert.same({ added = { 0 }, deleted = { "b" } }, _get_diff(ctx.buf))
        assert.is_false(vim.api.nvim_buf_is_loaded(item.bufnr))
    end)

    it("does not read a symlink to a device for the preview", function()
        assert(vim.uv.fs_symlink("/dev/zero", vim.fs.joinpath(root, "zero")))
        require("sidecar").review()
        local item = vim.fn.getqflist({ all = true }).items[3]
        local ctx = { item = { item = item, buf = item.bufnr }, buf = vim.api.nvim_create_buf(false, true) }
        -- Like snacks: a device is not shown.
        package.loaded["snacks"].picker.preview.file = function() end

        calls[1].options.preview(ctx)

        assert.equal(vim.fs.joinpath(root, "zero"), vim.api.nvim_buf_get_name(item.bufnr))
        assert.same({ "" }, vim.api.nvim_buf_get_lines(ctx.buf, 0, -1, false))
    end)

    it("leaves a loaded buffer in the preview as it is", function()
        require("sidecar").review()
        local item = vim.fn.getqflist({ all = true }).items[1]
        vim.fn.bufload(item.bufnr)
        -- The user turned the diff of this buffer off.
        diff.disable(item.bufnr)
        local ctx = { item = { item = item, buf = item.bufnr }, buf = item.bufnr }

        calls[1].options.preview(ctx)

        assert.same({ added = {}, deleted = {} }, _get_diff(item.bufnr))
    end)

    it("merges checklist.snacks into the picker options", function()
        vim.g.sidecar_configuration = { checklist = { provider = "snacks", snacks = { layout = "ivy" } } }

        require("sidecar").review()

        assert.equal("ivy", calls[1].options.layout)
        assert.equal("Sidecar review", calls[1].options.title)
    end)

    it("opens the comment list in the picker", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        require("sidecar").comment()
        vim.cmd.stopinsert()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Fix this." })
        vim.cmd.write()

        vim.cmd("Sidecar comments")

        assert.equal(1, #calls)
        assert.equal("Sidecar comments", calls[1].options.title)
        assert.same({}, calls[1].options.actions)
    end)

    it("draws the comments in the preview of a file that is not loaded", function()
        _write_comment(vim.fs.joinpath(root, "a.lua"), "Fix this.")
        require("sidecar").list_comments()
        local item = vim.fn.getqflist({ all = true }).items[1]
        local ctx = { item = { item = item, buf = item.bufnr }, buf = vim.api.nvim_create_buf(false, true) }

        calls[1].options.preview(ctx)

        local boxes = _get_comment_boxes(ctx.buf)
        assert.equal(1, #boxes)
        assert.is_truthy(boxes[1]:find("Fix this.", 1, true))
        assert.is_false(vim.api.nvim_buf_is_loaded(item.bufnr))
    end)

    it("hides the comment boxes in the preview while comments are hidden", function()
        _write_comment(vim.fs.joinpath(root, "a.lua"), "Fix this.")
        require("sidecar").list_comments()
        local item = vim.fn.getqflist({ all = true }).items[1]
        local ctx = { item = { item = item, buf = item.bufnr }, buf = vim.api.nvim_create_buf(false, true) }
        require("sidecar").toggle_comments()

        calls[1].options.preview(ctx)

        require("sidecar").toggle_comments()
        assert.same({}, _get_comment_boxes(ctx.buf))
    end)

    it("leaves a loaded buffer in the comment preview as it is", function()
        _write_comment(vim.fs.joinpath(root, "a.lua"), "Fix this.")
        require("sidecar").list_comments()
        local item = vim.fn.getqflist({ all = true }).items[1]
        vim.fn.bufload(item.bufnr)
        vim.api.nvim_buf_clear_namespace(item.bufnr, comment.NAMESPACE, 0, -1)
        local ctx = { item = { item = item, buf = item.bufnr }, buf = item.bufnr }

        calls[1].options.preview(ctx)

        assert.same({}, _get_comment_boxes(item.bufnr))
    end)

    it("toggles the reviewed mark from the picker", function()
        require("sidecar").review()
        local picker = _make_picker()

        calls[1].options.actions.sidecar_toggle_reviewed(picker)

        assert.same({ "[x] modified", "[ ] modified" }, _get_texts())
        assert.equal(1, picker.refreshed)

        calls[1].options.actions.sidecar_toggle_reviewed(picker)

        assert.same({ "[ ] modified", "[ ] modified" }, _get_texts())
        assert.equal(2, picker.refreshed)
    end)

    it("reports a missing snacks.nvim", function()
        package.loaded["snacks"] = nil

        require("sidecar").review()

        assert.same({
            message = 'Sidecar: checklist.provider is "snacks" but folke/snacks.nvim is not installed.',
            level = vim.log.levels.ERROR,
        }, messages[1])
    end)
end)
