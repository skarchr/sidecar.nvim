--- Make sure the sidebar, the default provider, shows the checklist and the comments as a tree.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")
local sidebar = require("sidecar._core.sidebar")

local _ORIGINAL_NOTIFY = vim.notify

--- Get the sidebar window of the current tabpage.
---
---@return integer? # The window, or nil when the sidebar is closed.
local function _get_window()
    local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)
    local window = bufnr ~= -1 and vim.fn.bufwinid(bufnr) or -1

    return window ~= -1 and window or nil
end

--- Get the lines of the sidebar.
---
---@return string[] # The lines.
local function _get_lines()
    return vim.api.nvim_buf_get_lines(vim.fn.bufnr(sidebar.BUFFER_NAME), 0, -1, false)
end

--- Get the highlight group of the file status on the sidebar line that contains `text`.
---
---@param text string Plain text on the line.
---@param status string The status letters, e.g. `"M "`.
---@return string? # The highlight group, or nil when the status is not highlighted.
local function _get_status_highlight(text, status)
    local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)

    for line, content in ipairs(_get_lines()) do
        if content:find(text, 1, true) then
            local column = assert(content:find(status, 1, true), "The line has no status: " .. content) - 1
            local marks = vim.api.nvim_buf_get_extmarks(
                bufnr,
                sidebar.NAMESPACE,
                { line - 1, column },
                { line - 1, column },
                { details = true, overlap = true }
            )

            for _, mark in ipairs(marks) do
                if mark[3] <= column and mark[4].end_col > column then
                    return mark[4].hl_group
                end
            end

            return nil
        end
    end

    error(string.format('No sidebar line contains "%s".', text))
end

--- Move into the sidebar and put the cursor on the line that contains `text`.
---
---@param text string Plain text on the line.
local function _go_to(text)
    local window = assert(_get_window(), "The sidebar is not open.")
    vim.api.nvim_set_current_win(window)

    for line, content in ipairs(_get_lines()) do
        if content:find(text, 1, true) then
            vim.api.nvim_win_set_cursor(window, { line, 0 })

            return
        end
    end

    error(string.format('No sidebar line contains "%s".', text))
end

--- Press keys as if the user typed them, with mappings.
---
---@param keys string The keys, e.g. `"<CR>"`.
local function _press(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
end

--- Get the current file relative to the repository root.
---
---@param root string The repository root.
---@return string # The relative path.
local function _current_file(root)
    return (vim.api.nvim_buf_get_name(0):gsub("^" .. vim.pesc(root) .. "/", ""))
end

describe("sidebar", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = nil
        checklist.reset()
        sidebar.reset()
        messages = repo.capture_notifications()
        root = repo.create({
            ["lua/sidecar/one.lua"] = { "one" },
            ["lua/sidecar/two.lua"] = { "two" },
            ["gone.lua"] = { "gone" },
            ["old.lua"] = { "moved" },
        })
        repo.write(root, "lua/sidecar/one.lua", { "ONE" })
        repo.write(root, "src/new.lua", { "new" })
        vim.fn.delete(vim.fs.joinpath(root, "gone.lua"))
        repo.git(root, { "mv", "old.lua", "renamed.lua" })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    it("shows the changed files as a tree on the right when a review starts", function()
        local previous = vim.api.nvim_get_current_win()

        vim.cmd("Sidecar review")

        assert.same({
            "Sidecar review  ✓ 0/4",
            "▼ lua/sidecar",
            "  — M  one.lua",
            "▼ src",
            "  — ?? new.lua",
            "— D  gone.lua",
            "— R  renamed.lua ← old.lua",
        }, _get_lines())

        local window = assert(_get_window())
        assert.equal(previous, vim.api.nvim_get_current_win())
        assert.equal(40, vim.api.nvim_win_get_width(window))
        assert.is_true(vim.fn.win_screenpos(window)[2] > vim.fn.win_screenpos(previous)[2])
        assert.same({}, messages)
    end)

    it("puts the sidebar cursor on the file that the review opened", function()
        require("sidecar").review()

        assert.equal("sidecar://HEAD/gone.lua", _current_file(root))
        local line = vim.api.nvim_win_get_cursor((assert(_get_window())))[1]
        assert.equal("— D  gone.lua", _get_lines()[line])
    end)

    it("opens on the left when configured", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { position = "left", width = 30 } } }
        local previous = vim.api.nvim_get_current_win()

        require("sidecar").review()

        local window = assert(_get_window())
        assert.equal(30, vim.api.nvim_win_get_width(window))
        assert.is_true(vim.fn.win_screenpos(window)[2] < vim.fn.win_screenpos(previous)[2])
    end)

    it("toggles the reviewed mark of the file under the cursor with <Space>", function()
        require("sidecar").review()
        _go_to("one.lua")

        _press("<Space>")

        assert.equal("  ✓ M  one.lua", _get_lines()[3])
        assert.equal("Sidecar review  ✓ 1/4", _get_lines()[1])
        assert.equal("[x] modified", vim.fn.getqflist()[2].text)

        local saved = vim.json.decode(table.concat(vim.fn.readfile(root .. "/.git/sidecar/reviewed.json"), "\n"))
        assert.is_string(saved["lua/sidecar/one.lua"])

        _press("<Space>")

        assert.equal("  — M  one.lua", _get_lines()[3])
    end)

    it("toggles the file under the cursor with :Sidecar toggle", function()
        require("sidecar").review()
        _go_to("new.lua")

        vim.cmd("Sidecar toggle")

        assert.equal("  ✓ ?? new.lua", _get_lines()[5])
    end)

    it("uses the configured keys", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { keys = { toggle_reviewed = "v" } } } }
        require("sidecar").review()
        _go_to("one.lua")

        _press("v")

        assert.equal("  ✓ M  one.lua", _get_lines()[3])
    end)

    it("folds and unfolds a directory with <CR>", function()
        require("sidecar").review()
        _go_to("lua/sidecar")

        _press("<CR>")

        assert.same({ "▶ lua/sidecar", "▼ src" }, { _get_lines()[2], _get_lines()[3] })

        _press("<CR>")

        assert.same({ "▼ lua/sidecar", "  — M  one.lua" }, { _get_lines()[2], _get_lines()[3] })
    end)

    it("opens the file under the cursor in the other window with its diff", function()
        require("sidecar").review()
        _go_to("one.lua")

        _press("<CR>")

        assert.equal("lua/sidecar/one.lua", _current_file(root))
        assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
        assert.is_not_nil(_get_window())
        assert.equal(2, #vim.api.nvim_tabpage_list_wins(0))
    end)

    it("splits a new window when the sidebar is the only window", function()
        require("sidecar").review()
        _go_to("one.lua")
        vim.cmd.only()

        _press("<CR>")

        assert.equal("lua/sidecar/one.lua", _current_file(root))
        assert.equal(2, #vim.api.nvim_tabpage_list_wins(0))
        assert.equal(40, vim.api.nvim_win_get_width((assert(_get_window()))))
        assert.is_false(vim.wo.winfixbuf)
    end)

    it("opens the next unreviewed file from the sidebar", function()
        require("sidecar").review()
        _go_to("one.lua")

        _press("<Plug>(SidecarNext)")

        assert.equal("sidecar://HEAD/gone.lua", vim.api.nvim_buf_get_name(0))
        assert.is_not_nil(_get_window())
    end)

    it("moves its cursor to the current file", function()
        require("sidecar").review()
        _go_to("lua/sidecar")
        _press("<CR>")
        vim.cmd.wincmd("p")

        vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/one.lua"))

        assert.equal("▼ lua/sidecar", _get_lines()[2])
        assert.equal(3, vim.api.nvim_win_get_cursor((assert(_get_window())))[1])
    end)

    it("colors the status of staged, partly staged, and unstaged files differently", function()
        require("sidecar").review()

        assert.equal("SidecarSidebarUnstaged", _get_status_highlight("one.lua", "M "))
        assert.equal("SidecarSidebarUnstaged", _get_status_highlight("new.lua", "??"))
        assert.equal("SidecarSidebarUnstaged", _get_status_highlight("gone.lua", "D "))
        assert.equal("SidecarSidebarStaged", _get_status_highlight("renamed.lua", "R "))

        repo.git(root, { "add", "-A" })
        _go_to("one.lua")
        _press("R")

        assert.equal("SidecarSidebarStaged", _get_status_highlight("one.lua", "M "))
        assert.equal("SidecarSidebarStaged", _get_status_highlight("new.lua", "A "))
        assert.equal("SidecarSidebarStaged", _get_status_highlight("gone.lua", "D "))

        repo.write(root, "lua/sidecar/one.lua", { "ONE", "two" })
        _press("R")

        assert.equal("SidecarSidebarPartlyStaged", _get_status_highlight("one.lua", "M "))
        assert.equal("SidecarSidebarStaged", _get_status_highlight("new.lua", "A "))
    end)

    it("shows files changed after it opened when it is reloaded", function()
        require("sidecar").review()
        repo.write(root, "later.lua", { "later" })
        _go_to("one.lua")

        _press("R")

        assert.is_true(vim.list_contains(_get_lines(), "— ?? later.lua"))
        assert.equal("  — M  one.lua", vim.api.nvim_get_current_line())
    end)

    it("closes and opens again with :Sidecar checklist", function()
        require("sidecar").review()

        vim.cmd("Sidecar checklist")

        assert.is_nil(_get_window())

        _press("<Plug>(SidecarChecklist)")

        assert.is_not_nil(_get_window())
        assert.equal("Sidecar review  ✓ 0/4", _get_lines()[1])
    end)

    it("closes with q", function()
        require("sidecar").review()
        _go_to("one.lua")

        _press("q")

        assert.is_nil(_get_window())
    end)

    it("closes when the review ends", function()
        require("sidecar").review()

        vim.cmd("Sidecar done")

        assert.is_nil(_get_window())
    end)

    describe("comments", function()
        --- Write a comment on the current file through the public API.
        ---
        ---@param range sidecar.CommentRange The commented code.
        ---@param text string The comment text.
        local function _add_comment(range, text)
            require("sidecar").comment(range)
            vim.cmd.stopinsert()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
            vim.cmd.write()
        end

        before_each(function()
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/two.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Rename this.")
        end)

        it("shows every comment under its file", function()
            vim.cmd("Sidecar comments")

            assert.same({
                "Sidecar comments  1",
                "▼ lua/sidecar",
                "  two.lua 1",
                "    L1 Rename this.",
            }, _get_lines())
        end)

        it("jumps to a comment with <CR>", function()
            vim.cmd.edit(vim.fs.joinpath(root, "renamed.lua"))
            vim.cmd("Sidecar comments")
            _go_to("L1")

            _press("<CR>")

            assert.equal("lua/sidecar/two.lua", _current_file(root))
            assert.same({ 1, 0 }, vim.api.nvim_win_get_cursor(0))
        end)

        it("shows new comments while it is open", function()
            vim.cmd("Sidecar comments")
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/one.lua"))

            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Why upper case?")

            assert.same({
                "Sidecar comments  2",
                "▼ lua/sidecar",
                "  one.lua 1",
                "    L1 Why upper case?",
                "  two.lua 1",
                "    L1 Rename this.",
            }, _get_lines())
        end)

        it("closes with :Sidecar comments and switches from the checklist", function()
            require("sidecar").review()

            vim.cmd("Sidecar comments")

            assert.equal("Sidecar comments  1", _get_lines()[1])

            vim.cmd("Sidecar comments")

            assert.is_nil(_get_window())
        end)
    end)
end)
