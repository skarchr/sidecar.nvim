--- Make sure search runs in the folke/snacks.nvim picker: files and grep mode, the toggles, and the preview.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

--- Build a stand-in for a snacks picker with an input line.
---
---@param options table The picker options, as passed to `snacks.picker.pick`.
---@param text string The text in the input.
---@return table # The picker. `found` counts the searches it ran, and `closed` is true after `close()`.
local function _make_picker(options, text)
    local picker = { opts = options, found = 0, closed = false, filter = { pattern = "", search = "" } }
    picker.input = {}

    function picker.input.get()
        return text
    end

    function picker.input.set(_, pattern, search)
        picker.filter = { pattern = pattern, search = search }
        text = picker.opts.live and search or pattern
    end

    function picker.find()
        picker.found = picker.found + 1
    end

    function picker.close()
        picker.closed = true
    end

    return picker
end

--- Get the text of highlight chunks.
---
---@param chunks table[] The chunks.
---@return string # Their text, joined.
local function _get_text(chunks)
    return table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
    end, chunks))
end

describe("snacks search", function()
    local root
    local messages

    ---@type table[] The options of every picker that was opened.
    local picked

    ---@type table[] The items that `snacks.picker.preview.file` was asked to show.
    local previewed

    --- Configure sidecar and search.
    ---
    ---@param data sidecar.Configuration? Settings merged over the snacks checklist.
    local function configure(data)
        configuration.set_data(vim.tbl_deep_extend("force", { checklist = { provider = "snacks" } }, data or {}))
    end

    --- Open a search and return the picker options.
    ---
    ---@param mode sidecar.SearchMode The mode.
    ---@param query string? The text to start with.
    ---@return table # The options passed to `snacks.picker.pick`.
    local function open(mode, query)
        require("sidecar").search(mode, query)
        assert.equal(1, #picked)

        return picked[1]
    end

    --- Run the finder of a picker.
    ---
    ---@param options table The picker options.
    ---@param search string? The typed grep text.
    ---@return table[] # The snacks items.
    local function find(options, search)
        return options.finder(options, { filter = { search = search or "" } })
    end

    before_each(function()
        configuration.reset()
        configure()
        checklist.reset()
        messages = repo.capture_notifications()
        picked = {}
        previewed = {}
        package.loaded["snacks"] = {
            picker = {
                pick = function(options)
                    table.insert(picked, options)
                end,
                preview = {
                    -- Like snacks: show a file that is not loaded in the preview's own buffer.
                    file = function(ctx)
                        table.insert(previewed, ctx.item)

                        if ctx.item.buf then
                            return
                        end

                        local path = vim.fs.joinpath(ctx.item.cwd, ctx.item.file)
                        vim.api.nvim_buf_set_lines(ctx.buf, 0, -1, false, vim.fn.readfile(path))
                    end,
                },
                format = {
                    filename = function(item)
                        local position = item.pos and (":" .. item.pos[1]) or ""

                        return { { item.file .. position, "File" }, { " " } }
                    end,
                },
            },
        }
        root = repo.create({
            ["page.html"] = { "<html>", "<h1>Welcome</h1>", "</html>" },
            ["gone.html"] = { "<h1>Legacy</h1>" },
        })
        repo.write(root, "page.html", { "<html>", "<h1>{{ title }}</h1>", "</html>" })
        repo.git(root, { "rm", "-q", "gone.html" })
    end)

    after_each(function()
        package.loaded["snacks"] = nil
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    it("searches in snacks when the checklist is shown there", function()
        local options = open("files", "page")

        assert.equal("sidecar_search", options.source)
        assert.equal("Uncommitted changes", options.title)
        assert.equal(root, options.cwd)
        assert.is_false(options.live)
        assert.equal("page", options.pattern)
        assert.is_nil(options.search)
    end)

    it("searches in snacks when search.provider asks for it", function()
        configure({ checklist = { provider = "quickfix" }, search = { provider = "snacks" } })

        assert.equal("sidecar_search", open("grep").source)
    end)

    it("searches in the quickfix list when the checklist is in the sidebar", function()
        configure({ checklist = { provider = "sidebar" } })

        vim.cmd("Sidecar search grep Welcome")

        assert.same({}, picked)
        assert.same(
            { "- <h1>Welcome</h1>" },
            vim.tbl_map(function(item)
                return item.text
            end, vim.fn.getqflist())
        )
    end)

    it("starts grep mode live with the query, and a badge for each kind of line", function()
        local options = open("grep", "<h1>")

        assert.is_true(options.live)
        assert.is_true(options.supports_live)
        assert.equal("<h1>", options.search)
        assert.same({ added = "+", removed = "-", unchanged = "=" }, options.toggles)
        assert.same({ true, true, true }, { options.added, options.removed, options.unchanged })
    end)

    it("shows no badges in files mode", function()
        local options = open("files")

        assert.same({ false, false, false }, { options.added, options.removed, options.unchanged })
    end)

    it("lists the changed files in files mode, a deleted one in its scratch buffer", function()
        local items = find(open("files"))

        assert.same(
            { "gone.html", "page.html" },
            vim.tbl_map(function(item)
                return item.file
            end, items)
        )
        assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(items[1].buf))
        assert.is_nil(items[2].buf)
        assert.equal(root, items[2].cwd)
        assert.same({ 2, 0 }, items[2].pos)
    end)

    it("finds the typed text as plain text in grep mode", function()
        local options = open("grep")
        local items = find(options, "<h1>")

        assert.same(
            { "<h1>Legacy</h1>", "<h1>Welcome</h1>", "<h1>{{ title }}</h1>" },
            vim.tbl_map(function(item)
                return item.text
            end, items)
        )
        assert.same({ 1, 4 }, items[1].match)
        assert.same({ 2, 0 }, items[2].pos)
        assert.same({}, find(options, "h1."))
    end)

    it("finds nothing in grep mode before something is typed", function()
        assert.same({}, find(open("grep")))
    end)

    it("draws a file like the checklist and a line with its mark and match", function()
        local options = open("grep")
        local file = find(vim.tbl_extend("force", options, { live = false }))[2]
        local line = find(options, "title")[1]

        assert.equal("— page.html modified", _get_text(options.format(file, {})))
        assert.equal("+ page.html:2 <h1>{{ title }}</h1>", _get_text(options.format(line, {})))
        assert.same({ "title", "SnacksPickerMatch" }, options.format(line, {})[5])
    end)

    it("switches between files and grep with <C-g>, keeping the typed text", function()
        local options = open("files")
        local picker = _make_picker(options, "<h1>")

        options.actions.sidecar_toggle_mode(picker)

        assert.is_true(options.live)
        assert.same({ pattern = "", search = "<h1>" }, picker.filter)
        assert.same({ true, true, true }, { options.added, options.removed, options.unchanged })
        assert.equal(1, picker.found)

        options.actions.sidecar_toggle_mode(picker)

        assert.is_false(options.live)
        assert.same({ pattern = "<h1>", search = "" }, picker.filter)
        assert.same({ false, false, false }, { options.added, options.removed, options.unchanged })
        assert.same({ "sidecar_toggle_mode", mode = { "i", "n" } }, options.win.input.keys["<c-g>"])
    end)

    it("shows and hides kinds of lines, but never the last one shown", function()
        local options = open("grep")
        local picker = _make_picker(options, "<h1>")

        options.actions.sidecar_toggle_added(picker)
        options.actions.sidecar_toggle_unchanged(picker)

        assert.same({ false, true, false }, { options.added, options.removed, options.unchanged })
        assert.same(
            { "<h1>Legacy</h1>", "<h1>Welcome</h1>" },
            vim.tbl_map(function(item)
                return item.text
            end, find(options, "<h1>"))
        )

        options.actions.sidecar_toggle_removed(picker)

        assert.is_true(options.removed)
        assert.equal(2, picker.found)
    end)

    it("does not toggle kinds of lines in files mode", function()
        local options = open("files")
        local picker = _make_picker(options, "")

        options.actions.sidecar_toggle_added(picker)

        assert.is_false(options.added)
        assert.equal(0, picker.found)
    end)

    it("starts grep mode with search.include and maps <a-r> to removed lines", function()
        configure({ search = { include = { unchanged = false } } })
        local options = open("grep")

        assert.same({ true, true, false }, { options.added, options.removed, options.unchanged })
        assert.same({ "sidecar_toggle_removed", mode = { "i", "n" } }, options.win.list.keys["<a-r>"])
    end)

    it("closes the picker and opens the chosen line with its inline diff", function()
        local options = open("grep")
        local picker = _make_picker(options, "Welcome")

        options.confirm(picker, find(options, "Welcome")[1])

        assert.is_true(picker.closed)
        assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(0))
        assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
        assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
    end)

    it("draws the inline diff in the preview of a changed file", function()
        local options = open("grep")
        local ctx = { item = find(options, "Welcome")[1], buf = vim.api.nvim_create_buf(false, true) }

        options.preview(ctx)

        local deleted = {}

        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(ctx.buf, diff.NAMESPACE, 0, -1, { details = true })) do
            for _, line in ipairs(mark[4].virt_lines or {}) do
                table.insert(deleted, vim.trim(line[1][1]))
            end
        end

        assert.same({ "<h1>Welcome</h1>" }, deleted)
    end)

    it("previews a deleted file in its scratch buffer", function()
        local options = open("grep")
        local item = find(options, "Legacy")[1]

        options.preview({ item = item, buf = item.buf })

        assert.same({ item }, previewed)
    end)

    it("merges search.snacks into the picker options", function()
        configure({ search = { snacks = { layout = { preset = "sidebar" }, title = "Mine" } } })
        local options = open("files")

        assert.same({ preset = "sidebar" }, options.layout)
        assert.equal("Mine", options.title)
        assert.is_function(options.finder)
    end)

    it("reports a missing snacks.nvim", function()
        package.loaded["snacks"] = nil

        require("sidecar").search("files")

        assert.same({
            {
                message = "Sidecar search: The snacks search needs folke/snacks.nvim, which is not installed.",
                level = vim.log.levels.ERROR,
            },
        }, messages)
    end)
end)
