--- Make sure search runs in the sidebar like the snacks explorer: the input box, files and grep mode, and its keys.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")
local search = require("sidecar._commands.search.sidebar")
local sidebar = require("sidecar._core.sidebar")

local _ORIGINAL_NOTIFY = vim.notify

--- Get the lines of the sidebar.
---
---@return string[] # The lines.
local function _get_lines()
    return vim.api.nvim_buf_get_lines(vim.fn.bufnr(sidebar.BUFFER_NAME), 0, -1, false)
end

--- Get the sidebar window.
---
---@return integer # The window. Fails the test when the sidebar is closed.
local function _get_sidebar()
    local window = sidebar.window()
    assert.is_not_nil(window)
    ---@cast window integer

    return window
end

--- Get the input window of the search.
---
---@return integer # The window. Fails the test when no search is shown.
local function _get_input()
    local window = search.input_window()
    assert.is_not_nil(window)
    ---@cast window integer

    return window
end

--- Get the text of the sidebar line under the sidebar cursor.
---
---@return string # The line.
local function _get_cursor_line()
    return _get_lines()[vim.api.nvim_win_get_cursor(_get_sidebar())[1]]
end

--- Get the title of the input box.
---
---@return string # The title text.
local function _get_title()
    local title = vim.api.nvim_win_get_config(_get_input()).title

    return table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
    end, title --[[@as table]]))
end

--- Get the counter at the right edge of the input box, e.g. `2/7`.
---
---@return string # The counter.
local function _get_counter()
    local bufnr = vim.api.nvim_win_get_buf(_get_input())
    local marks = vim.api.nvim_buf_get_extmarks(bufnr, search.NAMESPACE, 0, -1, { details = true })

    return vim.trim(table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
    end, marks[1][4].virt_text)))
end

--- Get the sidebar text highlighted as a match.
---
---@return string[] # The matched text, in line order.
local function _get_matches()
    local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)
    local lines = _get_lines()
    local matches = {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, sidebar.NAMESPACE, 0, -1, { details = true })) do
        if mark[4].hl_group == "SidecarSearchMatch" then
            table.insert(matches, lines[mark[2] + 1]:sub(mark[3] + 1, mark[4].end_col))
        end
    end

    return matches
end

--- Type text into the input box, replacing what was there, as if the user typed it.
---
---@param text string The text.
local function _type(text)
    local bufnr = vim.api.nvim_win_get_buf(_get_input())
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { text })
    -- Neovim fires TextChangedI from its main loop, which doesn't run in tests.
    vim.api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })
end

--- Press keys as if the user typed them, with mappings.
---
---@param keys string The keys, e.g. `"<C-g>"`.
local function _press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
end

--- Check that no window floats, e.g. that the input box is closed.
local function _assert_no_float()
    assert.same(
        {},
        vim.tbl_filter(function(window)
            return vim.api.nvim_win_get_config(window).relative ~= ""
        end, vim.api.nvim_list_wins())
    )
end

describe("sidebar search", function()
    local root
    local messages

    --- Check that the sidebar lists the lines it lists for `<h1>` in grep mode.
    local function assert_h1_lines()
        assert.same({
            "",
            "",
            "",
            sidebar.PADDING .. vim.fs.basename(root),
            " ├╴D gone.html",
            " │ └╴- 1 <h1>Legacy</h1>",
            " └╴M page.html",
            "   ├╴- 2 <h1>Welcome</h1>",
            "   └╴+ 2 <h1>{{ title }}</h1>",
        }, _get_lines())
    end

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = nil
        checklist.reset()
        sidebar.reset()
        messages = repo.capture_notifications()
        root = repo.create({
            ["page.html"] = { "<html>", "<h1>Welcome</h1>", "</html>" },
            ["gone.html"] = { "<h1>Legacy</h1>" },
            ["lua/search/view.lua"] = { "return {}" },
        })
        repo.write(root, "page.html", { "<html>", "<h1>{{ title }}</h1>", "</html>" })
        repo.write(root, "lua/search/view.lua", { "return { view = true }" })
        repo.git(root, { "rm", "-q", "gone.html" })
        vim.cmd.cd(root)
        vim.cmd.edit(vim.fs.joinpath(root, "page.html"))
    end)

    after_each(function()
        search.reset()
        pcall(require("sidecar").done)
        sidebar.close()
        vim.cmd.stopinsert()
        vim.notify = _ORIGINAL_NOTIFY
        vim.cmd.cd("-")
        repo.remove(root)
    end)

    it("searches in the sidebar by default, in an input box over its top like the snacks explorer", function()
        require("sidecar").search("grep", "<h1>")

        local input = vim.api.nvim_win_get_config(_get_input())

        assert.equal(_get_input(), vim.api.nvim_get_current_win())
        assert.equal(_get_sidebar(), input.win)
        assert.same({ "win", 0, 0, 1 }, { input.relative, input.row, input.col, input.height })
        assert.equal(vim.api.nvim_win_get_width(_get_sidebar()) - 2, input.width)
        assert.same({ "╭", "─", "╮", "│", "╯", "─", "╰", "│" }, input.border)
        assert.equal("center", input.title_pos)
        assert.equal("%#SidecarSearchPrompt#> ", vim.wo[_get_input()].statuscolumn)
        assert.equal("prompt", vim.bo[vim.api.nvim_win_get_buf(_get_input())].buftype)
        assert.same({ "<h1>" }, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(_get_input()), 0, -1, false))
        assert_h1_lines()
    end)

    it("searches in the sidebar when search.provider asks for it", function()
        configuration.set_data({ checklist = { provider = "quickfix" }, search = { provider = "sidebar" } })

        require("sidecar").search("files")

        assert.equal("search", assert(sidebar.view()).name)
    end)

    it("titles grep mode with a badge for each kind of line, and counts the matching lines", function()
        require("sidecar").search("grep", "<h1>")

        assert.equal(" Grep  +   -   =  ", _get_title())
        assert.equal("3/7", _get_counter())
    end)

    it("lists the lines with the typed text under their files, as plain text, with the match highlighted", function()
        require("sidecar").search("grep", "<h1>")

        assert.same({ "<h1>", "<h1>", "<h1>" }, _get_matches())
        assert.equal(" │ └╴- 1 <h1>Legacy</h1>", _get_cursor_line())

        _type("h1.")

        assert.same({ "", "", "", sidebar.PADDING .. vim.fs.basename(root) }, _get_lines())
        assert.equal("0/7", _get_counter())
    end)

    it("lists nothing in grep mode before something is typed", function()
        require("sidecar").search("grep")

        assert.same({ "", "", "", sidebar.PADDING .. vim.fs.basename(root) }, _get_lines())
        assert.equal("0/7", _get_counter())
    end)

    it("searches as you type and puts the sidebar cursor on the first match", function()
        require("sidecar").search("grep")

        _type("title")

        assert.same({ "title" }, _get_matches())
        assert.equal("   └╴+ 2 <h1>{{ title }}</h1>", _get_cursor_line())
    end)

    it("leaves out the indent of a line, unless the match starts in it", function()
        repo.write(root, "page.html", { "<html>", "    <h1>{{ title }}</h1>", "</html>" })
        require("sidecar").search("grep", "title")

        assert.equal("   └╴+ 2 <h1>{{ title }}</h1>", _get_cursor_line())

        _type("  <h1")

        assert.same({ "  <h1" }, _get_matches())
        assert.equal("   └╴+ 2   <h1>{{ title }}</h1>", _get_cursor_line())
    end)

    it("lists the changed files whose path matches fuzzily in files mode, the matched letters highlighted", function()
        require("sidecar").search("files")

        assert.equal(" Files ", _get_title())
        assert.equal("3/3", _get_counter())

        _type("view")

        assert.same({
            "",
            "",
            "",
            sidebar.PADDING .. vim.fs.basename(root),
            " └╴▼ lua/search",
            "   └╴M view.lua",
        }, _get_lines())
        assert.same({ "view" }, _get_matches())
        assert.equal("1/3", _get_counter())
        assert.equal("   └╴M view.lua", _get_cursor_line())
    end)

    it("switches between files and grep with <C-g>, keeping the typed text", function()
        require("sidecar").search("files", "<h1>")

        _press("<C-g>")

        assert.equal(" Grep  +   -   =  ", _get_title())
        assert_h1_lines()

        _press("<C-g>")

        assert.equal(" Files ", _get_title())
        assert.same({ "<h1>" }, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(_get_input()), 0, -1, false))
    end)

    it("shows and hides kinds of lines with <A-a>, <A-r>, and <A-u>, but never the last one shown", function()
        require("sidecar").search("grep", "<h1>")

        _press("<A-a>")
        _press("<A-u>")

        assert.equal(" Grep  -  ", _get_title())
        assert.same({ "<h1>", "<h1>" }, _get_matches())
        assert.equal("2/3", _get_counter())

        _press("<A-r>")

        assert.equal(" Grep  -  ", _get_title())

        _press("<A-a>")

        assert.equal(" Grep  +   -  ", _get_title())
        assert.same(
            { added = true, removed = true, unchanged = true },
            configuration.DATA.search.include,
            "The toggles must not change the configuration."
        )
    end)

    it("starts grep mode with search.include and ignores the toggles in files mode", function()
        configuration.set_data({ search = { include = { unchanged = false } } })
        require("sidecar").search("files")

        _press("<A-a>")
        _press("<C-g>")

        assert.equal(" Grep  +   -  ", _get_title())
    end)

    it("moves the sidebar cursor with <C-n> and <C-p>, wrapping around", function()
        require("sidecar").search("grep", "<h1>")

        _press("<C-n>")

        assert.equal(" └╴M page.html", _get_cursor_line())

        _press("<C-p>")
        _press("<C-p>")

        assert.equal(" ├╴D gone.html", _get_cursor_line())
        assert.equal(_get_input(), vim.api.nvim_get_current_win())
    end)

    it("opens the line under the sidebar cursor with <CR>, its inline diff shown, and keeps searching", function()
        local editor = vim.api.nvim_get_current_win()
        require("sidecar").search("grep", "Welcome")

        _press("<CR>")

        assert.equal(editor, vim.api.nvim_get_current_win())
        assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(0))
        assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
        assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
        assert.is_true(vim.api.nvim_win_is_valid(_get_input()))
        assert.equal("   └╴- 2 <h1>Welcome</h1>", _get_cursor_line())
    end)

    it("opens a line of a deleted file in its scratch buffer", function()
        require("sidecar").search("grep", "Legacy")

        _press("<CR>")

        assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(0))
    end)

    it("opens a file in files mode at its first change", function()
        require("sidecar").search("files", "page")

        _press("<CR>")

        assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(0))
        assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
    end)

    it("moves to the sidebar with <Esc>, and back to the input with /", function()
        require("sidecar").search("grep", "<h1>")

        _press("<Esc>")

        assert.equal(_get_sidebar(), vim.api.nvim_get_current_win())

        _press("j")
        _press("/")

        assert.equal(_get_input(), vim.api.nvim_get_current_win())
        assert.equal(" └╴M page.html", _get_cursor_line())
        assert.equal(" Grep  +   -   =  ", _get_title())
    end)

    it("starts a search with / in the checklist and goes back to it with q", function()
        require("sidecar").review()
        vim.api.nvim_set_current_win(_get_sidebar())

        _press("/")

        assert.equal(" Files ", _get_title())
        assert.equal("search", assert(sidebar.view()).name)

        _press("<Esc>")
        _press("q")

        assert.equal("checklist", assert(sidebar.view()).name)
        assert.equal(" Sidecar review  ✓ 0/3", _get_lines()[1])
        _assert_no_float()
    end)

    it("goes back to the checklist with <C-c>", function()
        require("sidecar").review()
        require("sidecar").search("grep", "<h1>")

        _press("<C-c>")

        assert.equal("checklist", assert(sidebar.view()).name)
        _assert_no_float()
    end)

    it("closes the sidebar when leaving a search that opened it", function()
        require("sidecar").search("grep", "<h1>")

        _press("<C-c>")

        assert.is_nil(sidebar.window())
        _assert_no_float()
    end)

    it("keeps the view to go back to when searching again", function()
        require("sidecar").review()
        require("sidecar").search("grep", "<h1>")
        require("sidecar").search("files")

        _press("<C-c>")

        assert.equal("checklist", assert(sidebar.view()).name)
    end)

    it("closes the input when the sidebar shows the checklist", function()
        require("sidecar").review()
        require("sidecar").search("grep", "<h1>")

        require("sidecar").checklist()

        assert.equal("checklist", assert(sidebar.view()).name)
        _assert_no_float()
    end)

    it("closes the input with the sidebar", function()
        require("sidecar").search("grep", "<h1>")

        vim.api.nvim_win_close(_get_sidebar(), true)
        vim.wait(100, function()
            return search.input_window() == nil
        end)

        _assert_no_float()
    end)

    it("leaves the search when the input is closed", function()
        require("sidecar").search("grep", "<h1>")

        vim.api.nvim_win_close(_get_input(), true)
        vim.wait(100, function()
            return sidebar.window() == nil
        end)

        assert.is_nil(sidebar.window())
    end)

    it("closes with the sidebar when the review ends", function()
        require("sidecar").review()
        require("sidecar").search("grep", "<h1>")

        require("sidecar").done()

        assert.is_nil(sidebar.window())
        _assert_no_float()
    end)

    it("keeps the input as wide as the sidebar", function()
        require("sidecar").search("files")

        vim.api.nvim_win_set_width(_get_sidebar(), 50)
        vim.api.nvim_exec_autocmds("WinResized", {})

        assert.equal(48, vim.api.nvim_win_get_config(_get_input()).width)
    end)

    it("keeps the sidebar cursor below the input when the list scrolls", function()
        local lines = {}

        for index = 1, 100 do
            lines[index] = "<h1>" .. index .. "</h1>"
        end

        repo.write(root, "page.html", lines)
        require("sidecar").search("grep", "<h1>")
        local window = _get_sidebar()

        for _ = 1, 60 do
            sidebar.move_cursor(1)
        end

        for _ = 1, 30 do
            sidebar.move_cursor(-1)
        end

        assert.equal(3, vim.wo[window].scrolloff)
        assert.equal(4, vim.api.nvim_win_call(window, vim.fn.winline))
    end)

    it("shows the files written after it opened when it is reloaded", function()
        require("sidecar").search("grep", "<h1>")

        repo.write(root, "page.html", { "<h1>Rewritten</h1>" })
        vim.api.nvim_set_current_win(_get_sidebar())
        _press("R")

        local lines = _get_lines()

        assert.equal("   └╴+ 1 <h1>Rewritten</h1>", lines[#lines])
    end)

    it("uses the configured keys", function()
        vim.g.sidecar_configuration = { search = { sidebar = { keys = { toggle_mode = "<C-t>", open = false } } } }
        require("sidecar").search("files", "<h1>")

        _press("<C-t>")

        assert.equal(" Grep  +   -   =  ", _get_title())
        assert.equal("", vim.fn.maparg("<CR>", "i", false, false))
    end)

    it("reports nothing on the way", function()
        require("sidecar").search("grep", "<h1>")
        _press("<C-g>")
        _press("<C-c>")

        assert.same({}, messages)
    end)
end)
