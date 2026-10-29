--- Make sure the telescope.nvim recipe in `:help sidecar-search-telescope` works with the search request.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

--- Read the Lua code block of the telescope recipe in the help file.
---
---@return string # The code, without the indent of the help file.
local function _read_recipe()
    local spec = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
    local path = vim.fs.joinpath(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(spec))), "doc", "sidecar.txt")
    local lines = vim.fn.readfile(path)
    local code = {}
    local state = "before"

    for _, line in ipairs(lines) do
        if state == "before" and line:find("*sidecar-search-telescope*", 1, true) then
            state = "tag"
        elseif state == "tag" and line == ">lua" then
            state = "code"
        elseif state == "code" and line == "<" then
            break
        elseif state == "code" then
            table.insert(code, (line:gsub("^    ", "")))
        end
    end

    assert(#code > 0, "The telescope recipe is missing from " .. path)

    return table.concat(code, "\n")
end

describe("telescope search recipe", function()
    local root

    ---@type table[] The options of every picker that was opened.
    local picked

    ---@type table The state that the stand-in for `telescope.actions.state` returns.
    local current

    ---@type integer How many pickers were closed.
    local closed

    --- Open a search and return the options of the picker it opened.
    ---
    ---@param mode sidecar.SearchMode The mode.
    ---@param query string? The text to start with.
    ---@return table # The options passed to `pickers.new`.
    local function open(mode, query)
        require("sidecar").search(mode, query)
        assert.equal(1, #picked)

        return picked[1]
    end

    --- Get the entries that a picker's finder makes for a prompt.
    ---
    ---@param options table The picker options.
    ---@param prompt string? The typed text, for a grep finder.
    ---@return table[] # The telescope entries.
    local function find(options, prompt)
        local finder = options.finder
        local results = finder.kind == "table" and finder.opts.results or finder.opts.fn(prompt or "")

        return vim.tbl_map(finder.opts.entry_maker, results)
    end

    --- Get the display text of entries.
    ---
    ---@param entries table[] The telescope entries.
    ---@return string[] # Their display text.
    local function display(entries)
        return vim.tbl_map(function(entry)
            return entry.display
        end, entries)
    end

    --- Attach the mappings of a picker.
    ---
    ---@param options table The picker options.
    ---@return function # The replaced default action.
    ---@return table<string, { modes: string[], callback: function }> # The mapped keys.
    local function attach(options)
        local select
        local keys = {}

        package.loaded["telescope.actions"].select_default.replace = function(_, callback)
            select = callback
        end

        assert.is_true(options.attach_mappings(7, function(modes, key, callback)
            keys[key] = { modes = modes, callback = callback }
        end))

        return select, keys
    end

    before_each(function()
        configuration.reset()
        checklist.reset()
        repo.capture_notifications()
        picked = {}
        current = { line = "" }
        closed = 0

        package.loaded["telescope.actions"] = {
            select_default = {},
            close = function(prompt_bufnr)
                assert.equal(7, prompt_bufnr)
                closed = closed + 1
            end,
        }
        package.loaded["telescope.actions.state"] = {
            get_selected_entry = function()
                return current.entry
            end,
            get_current_line = function()
                return current.line
            end,
        }
        package.loaded["telescope.config"] = {
            values = {
                generic_sorter = function()
                    return "generic_sorter"
                end,
                grep_previewer = function()
                    return "grep_previewer"
                end,
            },
        }
        package.loaded["telescope.finders"] = {
            new_table = function(opts)
                return { kind = "table", opts = opts }
            end,
            new_dynamic = function(opts)
                return { kind = "dynamic", opts = opts }
            end,
        }
        package.loaded["telescope.pickers"] = {
            new = function(_, options)
                return {
                    find = function()
                        table.insert(picked, options)
                    end,
                }
            end,
        }
        package.loaded["telescope.sorters"] = {
            highlighter_only = function()
                return "highlighter_only"
            end,
        }

        assert(load(_read_recipe(), "sidecar-search-telescope"))()

        root = repo.create({
            ["page.html"] = { "<html>", "<h1>Welcome</h1>", "</html>" },
            ["gone.html"] = { "<h1>Legacy</h1>" },
        })
        repo.write(root, "page.html", { "<html>", "<h1>{{ title }}</h1>", "</html>" })
        repo.git(root, { "rm", "-q", "gone.html" })
    end)

    after_each(function()
        for _, name in ipairs({ "actions", "actions.state", "config", "finders", "pickers", "sorters" }) do
            package.loaded["telescope." .. name] = nil
        end

        vim.g.sidecar_configuration = nil
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    it("lists the changed files with telescope's fuzzy sorter", function()
        local options = open("files", "page")
        local entries = find(options)

        assert.equal("Uncommitted changes", options.prompt_title)
        assert.equal("Files", options.results_title)
        assert.equal("page", options.default_text)
        assert.equal("generic_sorter", options.sorter)
        assert.equal("grep_previewer", options.previewer)
        assert.same({ "D gone.html", "M page.html" }, display(entries))
        assert.equal("gone.html", entries[1].ordinal)
        assert.equal("sidecar://HEAD/gone.html", entries[1].path)
        assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(entries[1].bufnr))
        assert.equal(vim.fs.joinpath(root, "page.html"), entries[2].path)
        assert.equal(2, entries[2].lnum)
    end)

    it("greps added, removed, and unchanged lines as plain text", function()
        local options = open("grep")

        assert.equal("Grep", options.results_title)
        assert.equal("highlighter_only", options.sorter)
        assert.same({}, find(options, ""))
        assert.same({
            "- gone.html:1: <h1>Legacy</h1>",
            "- page.html:2: <h1>Welcome</h1>",
            "+ page.html:2: <h1>{{ title }}</h1>",
        }, display(find(options, "<h1>")))
        assert.same({ "= page.html:1: <html>" }, display(find(options, "<html>")))
    end)

    it("opens a removed line with its inline diff", function()
        local options = open("grep", "Welcome")
        local select = attach(options)

        current.entry = find(options, "Welcome")[1]
        select()

        assert.equal(1, closed)
        assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(0))
        assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
    end)

    it("does nothing when no entry is selected", function()
        local select = attach(open("files"))
        local before = vim.api.nvim_get_current_buf()

        select()

        assert.equal(1, closed)
        assert.equal(before, vim.api.nvim_get_current_buf())
    end)

    it("switches between files and grep with the typed text", function()
        local _, keys = attach(open("files"))

        assert.same({ "i", "n" }, keys["<C-g>"].modes)

        current.line = "<h1>"
        keys["<C-g>"].callback()

        assert.equal(1, closed)
        assert.equal(2, #picked)
        assert.equal("Grep", picked[2].results_title)
        assert.equal("<h1>", picked[2].default_text)
        assert.equal(3, #find(picked[2], picked[2].default_text))

        _, keys = attach(picked[2])
        current.line = "page"
        keys["<C-g>"].callback()

        assert.equal(3, #picked)
        assert.equal("Files", picked[3].results_title)
        assert.equal("page", picked[3].default_text)
    end)
end)
