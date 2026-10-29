--- Make sure the sidebar, the default provider, shows the checklist and the comments as a tree.

local checklist = require("sidecar._commands.checklist.runner")
local comment = require("sidecar._commands.comment.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")
local sidebar = require("sidecar._core.sidebar")

local _ORIGINAL_NOTIFY = vim.notify
local _ORIGINAL_SELECT = vim.ui.select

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

--- Get the root line of the sidebar: the repository folder.
---
---@param root string The repository root.
---@return string # The line.
local function _root_line(root)
    return sidebar.PADDING .. vim.fs.basename(root)
end

--- Get the text drawn at the right edge of each sidebar line, like the reviewed marks.
---
---@return table<integer, string> # 1-based line number to the text.
local function _get_right_text()
    local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)
    local text = {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, sidebar.NAMESPACE, 0, -1, { details = true })) do
        if mark[4].virt_text_pos == "right_align" then
            text[mark[2] + 1] = table.concat(vim.tbl_map(function(chunk)
                return chunk[1]
            end, mark[4].virt_text))
        end
    end

    return text
end

--- Get the text drawn at the right edge of the sidebar line that contains `text`.
---
---@param text string Plain text on the line.
---@return string? # The text at the right edge, or nil when there is none.
local function _get_right_text_of(text)
    for line, content in ipairs(_get_lines()) do
        if content:find(text, 1, true) then
            return _get_right_text()[line]
        end
    end

    error(string.format('No sidebar line contains "%s".', text))
end

--- Commit a file with five lines, then change its first and last line: two hunks.
---
---@param root string The repository root.
---@param path string The path relative to `root`.
local function _write_two_hunks(root, path)
    repo.write(root, path, { "a", "b", "c", "d", "e" })
    repo.git(root, { "add", "--", path })
    repo.git(root, { "commit", "-q", "-m", "five lines", "--", path })
    repo.write(root, path, { "A", "b", "c", "d", "E" })
end

--- Get the highlight group of the file status on the sidebar line that contains `text`.
---
--- A line that is exactly `text` wins over lines that only contain it, e.g. the root line
--- ` 4` over a title that ends in `0/4`.
---
---@param text string Plain text on the line.
---@param status string The status letters, e.g. `"M "`.
---@return string? # The highlight group, or nil when the status is not highlighted.
local function _get_status_highlight(text, status)
    local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)
    local lines = _get_lines()
    local exact = vim.fn.index(lines, text) + 1

    for line, content in ipairs(lines) do
        if (exact > 0 and line == exact) or (exact == 0 and content:find(text, 1, true)) then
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
        vim.ui.select = _ORIGINAL_SELECT
        _G.MiniIcons = nil
        repo.remove(root)
    end)

    it("shows the changed files as a tree on the right when a review starts", function()
        local previous = vim.api.nvim_get_current_win()

        vim.cmd("Sidecar review")

        assert.same({
            " Sidecar review  ✓ 0/4",
            " 2 modified, 1 added, 1 deleted",
            _root_line(root),
            " ├╴▼ lua/sidecar",
            " │ └╴M one.lua",
            " ├╴▼ src",
            " │ └╴? new.lua",
            " ├╴D gone.lua",
            " └╴R renamed.lua",
        }, _get_lines())
        assert.same({ [5] = " — ", [7] = " — ", [8] = " — ", [9] = " — " }, _get_right_text())

        local window = assert(_get_window())
        assert.equal(previous, vim.api.nvim_get_current_win())
        assert.equal(40, vim.api.nvim_win_get_width(window))
        assert.is_true(vim.fn.win_screenpos(window)[2] > vim.fn.win_screenpos(previous)[2])
        assert.same({}, messages)
    end)

    it("shows the base commit in the title and colors the status by kind in a review against it", function()
        repo.git(root, { "add", "-A" })
        repo.git(root, { "commit", "-q", "-m", "work" })
        local base = vim.trim(repo.git(root, { "rev-parse", "HEAD~1" }))

        require("sidecar").review(base)

        assert.equal(string.format(" Sidecar review vs %s  ✓ 0/4", base:sub(1, 7)), _get_lines()[1])
        assert.equal("SidecarSidebarModified", _get_status_highlight("one.lua", "M "))
        assert.equal("SidecarSidebarModified", _get_status_highlight("renamed.lua", "R "))
        assert.equal("SidecarSidebarAdded", _get_status_highlight("new.lua", "A "))
        assert.equal("SidecarSidebarDeleted", _get_status_highlight("gone.lua", "D "))
    end)

    it("puts the sidebar cursor on the file that the review opened", function()
        require("sidecar").review()

        assert.equal("sidecar://HEAD/gone.lua", _current_file(root))
        local line = vim.api.nvim_win_get_cursor((assert(_get_window())))[1]
        assert.equal(" ├╴D gone.lua", _get_lines()[line])
    end)

    it("starts at the top edge and keeps a space between the text and the left and right edges", function()
        require("sidecar").review()
        local lines = _get_lines()

        assert.equal(" Sidecar review  ✓ 0/4", lines[1])

        for line = 1, #lines do
            if lines[line] ~= "" then
                assert.matches("^ %S", lines[line])
            end
        end

        assert.equal(sidebar.PADDING .. "—" .. sidebar.PADDING, _get_right_text()[5])
    end)

    it("shows the repository folder as the root of the tree, below the title", function()
        require("sidecar").review()
        _go_to(_root_line(root))
        local lines = _get_lines()

        _press("l")
        _press("h")

        assert.same(lines, _get_lines())
        assert.equal("SidecarSidebarTitle", _get_status_highlight("Sidecar review", "Sidecar review"))
        local name = vim.fs.basename(root)
        assert.equal("SidecarSidebarDirectory", _get_status_highlight(_root_line(root), name))
    end)

    it("sums up the changed files in muted italics between the title and the root", function()
        repo.write(root, "lua/sidecar/two.lua", { "TWO" })
        repo.write(root, "src/other.lua", { "other" })
        repo.git(root, { "add", "--", "src/other.lua" })

        require("sidecar").review()

        assert.equal(" 3 modified, 2 added, 1 deleted", _get_lines()[2])
        assert.equal("SidecarChecklistStatus", _get_status_highlight("modified", "3 modified"))

        local status = vim.api.nvim_get_hl(0, { name = "SidecarChecklistStatus" })
        assert.is_true(status.italic)
        assert.equal(vim.api.nvim_get_hl(0, { name = "Comment", link = false }).fg, status.fg)
    end)

    it("leaves kinds of changes without files out of the summary", function()
        vim.fn.writefile({ "gone" }, vim.fs.joinpath(root, "gone.lua"))
        repo.git(root, { "mv", "renamed.lua", "old.lua" })
        vim.fn.delete(vim.fs.joinpath(root, "src"), "rf")

        require("sidecar").review()

        assert.equal(" 1 modified", _get_lines()[2])
    end)

    it("draws its background like the snacks explorer", function()
        require("sidecar").review()

        local window = assert(_get_window())
        assert.equal(
            "Normal:SidecarSidebar,NormalNC:SidecarSidebar,CursorLine:SidecarSidebarCursorLine",
            vim.wo[window].winhighlight
        )
        assert.equal("NormalFloat", vim.api.nvim_get_hl(0, { name = "SidecarSidebar" }).link)
    end)

    it("highlights the line under the cursor like the snacks explorer", function()
        require("sidecar").review()

        local window = assert(_get_window())
        assert.is_true(vim.wo[window].cursorline)
        assert.equal("Visual", vim.api.nvim_get_hl(0, { name = "SidecarSidebarCursorLine" }).link)
    end)

    it("shows an open or a folded directory icon instead of an arrow when mini.icons is installed", function()
        _G.MiniIcons = {
            get = function(category)
                return category == "directory" and "D" or "F", "MiniIconsBlue"
            end,
        }

        require("sidecar").review()

        assert.same(
            { " 󰝰 " .. vim.fs.basename(root), " ├╴󰝰 lua/sidecar", " │ └╴M F one.lua" },
            vim.list_slice(_get_lines(), 3, 5)
        )

        _go_to("lua/sidecar")
        _press("h")

        assert.equal(" ├╴D lua/sidecar", _get_lines()[4])
    end)

    it("keeps the cursor line highlight under the reviewed marks", function()
        require("sidecar").review()

        local bufnr = vim.fn.bufnr(sidebar.BUFFER_NAME)
        local marks = vim.api.nvim_buf_get_extmarks(bufnr, sidebar.NAMESPACE, { 4, 0 }, { 4, -1 }, { details = true })
        local right = vim.tbl_filter(function(mark)
            return mark[4].virt_text_pos == "right_align"
        end, marks)

        assert.equal(1, #right)
        assert.equal("combine", right[1][4].hl_mode)
    end)

    it("keeps a space between a long file name and the reviewed mark drawn over it", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { pending_mark = "hunks" } } }
        local name = string.rep("long", 20) .. ".lua"
        repo.write(root, name, { "new" })

        require("sidecar").review()

        assert.equal(sidebar.PADDING .. "1" .. sidebar.PADDING, _get_right_text_of(name))
    end)

    it("puts the reviewed marks before the status when configured", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { mark_position = "left" } } }

        require("sidecar").review()
        _go_to("one.lua")
        _press("<Space>")

        assert.same({ " ├╴▼ lua/sidecar", " │ └╴✓ M one.lua" }, { _get_lines()[4], _get_lines()[5] })
        assert.equal(" ├╴— D gone.lua", _get_lines()[8])
        assert.same({}, _get_right_text())
    end)

    it("shows a dash for files to review by default", function()
        _write_two_hunks(root, "lua/sidecar/two.lua")

        require("sidecar").review()

        assert.equal(sidebar.PADDING .. "—" .. sidebar.PADDING, _get_right_text_of("two.lua"))
    end)

    it("shows the hunks left to review when configured", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { pending_mark = "hunks" } } }
        _write_two_hunks(root, "lua/sidecar/two.lua")

        require("sidecar").review()

        assert.equal(sidebar.PADDING .. "2" .. sidebar.PADDING, _get_right_text_of("two.lua"))
        assert.equal(sidebar.PADDING .. "1" .. sidebar.PADDING, _get_right_text_of("one.lua"))
        assert.equal(sidebar.PADDING .. "1" .. sidebar.PADDING, _get_right_text_of("new.lua"))
        assert.equal(sidebar.PADDING .. "1" .. sidebar.PADDING, _get_right_text_of("gone.lua"))

        _go_to("two.lua")
        _press("<Space>")

        assert.equal(sidebar.PADDING .. "✓" .. sidebar.PADDING, _get_right_text_of("two.lua"))
    end)

    it("shows the reviewed hunks of all hunks when configured", function()
        vim.g.sidecar_configuration =
            { checklist = { sidebar = { pending_mark = "progress", mark_position = "left" } } }
        _write_two_hunks(root, "lua/sidecar/two.lua")

        require("sidecar").review()

        assert.truthy(vim.list_contains(_get_lines(), " │ └╴0/2 M two.lua"))
        assert.truthy(vim.list_contains(_get_lines(), " │ ├╴0/1 M one.lua"))
    end)

    it("counts the staged hunks as reviewed with stage_reviewed", function()
        vim.g.sidecar_configuration = { checklist = { stage_reviewed = true, sidebar = { pending_mark = "progress" } } }
        local path = "lua/sidecar/two.lua"
        _write_two_hunks(root, path)
        -- Stage the first hunk only.
        repo.write(root, path, { "A", "b", "c", "d", "e" })
        repo.git(root, { "add", "--", path })
        repo.write(root, path, { "A", "b", "c", "d", "E" })

        require("sidecar").review()

        assert.equal(sidebar.PADDING .. "1/2" .. sidebar.PADDING, _get_right_text_of("two.lua"))
        assert.equal(sidebar.PADDING .. "0/1" .. sidebar.PADDING, _get_right_text_of("one.lua"))

        _go_to("two.lua")
        _press("<Space>")

        assert.equal(sidebar.PADDING .. "✓" .. sidebar.PADDING, _get_right_text_of("two.lua"))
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

        assert.equal(" ✓ ", _get_right_text()[5])
        assert.equal(" Sidecar review  ✓ 1/4", _get_lines()[1])
        assert.equal("[x] modified", vim.fn.getqflist()[2].text)

        local saved = vim.json.decode(table.concat(vim.fn.readfile(root .. "/.git/sidecar/reviewed.json"), "\n"))
        assert.is_string(saved["lua/sidecar/one.lua"])

        _press("<Space>")

        assert.equal(" — ", _get_right_text()[5])
    end)

    it("toggles the file under the cursor with :Sidecar toggle", function()
        require("sidecar").review()
        _go_to("new.lua")

        vim.cmd("Sidecar toggle")

        assert.equal(" ✓ ", _get_right_text()[7])
    end)

    it("uses the configured keys", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { keys = { toggle_reviewed = "v" } } } }
        require("sidecar").review()
        _go_to("one.lua")

        _press("v")

        assert.equal(" ✓ ", _get_right_text()[5])
    end)

    it("folds and unfolds a directory with <CR>", function()
        require("sidecar").review()
        _go_to("lua/sidecar")

        _press("<CR>")

        assert.same({ " ├╴▶ lua/sidecar", " ├╴▼ src" }, { _get_lines()[4], _get_lines()[5] })

        _press("<CR>")

        assert.same({ " ├╴▼ lua/sidecar", " │ └╴M one.lua" }, { _get_lines()[4], _get_lines()[5] })
    end)

    it("unfolds a directory and opens a file with l and <Right>, like the snacks explorer", function()
        require("sidecar").review()
        _go_to("lua/sidecar")
        _press("<CR>")

        _press("l")

        assert.same({ " ├╴▼ lua/sidecar", " │ └╴M one.lua" }, { _get_lines()[4], _get_lines()[5] })

        _go_to("one.lua")
        _press("<Right>")

        assert.equal("lua/sidecar/one.lua", _current_file(root))
    end)

    it("wraps j and k around between the root folder and the last line", function()
        require("sidecar").review()
        _go_to(_root_line(root))

        _press("k")

        assert.equal(" └╴R renamed.lua", _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])

        _press("j")

        assert.equal(_root_line(root), _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])

        _press("<Up>")
        _press("<Down>")

        assert.equal(_root_line(root), _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])

        _press("2j")

        assert.equal(" │ └╴M one.lua", _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])
    end)

    it("keeps the cursor from moving above the root folder", function()
        require("sidecar").review()
        _go_to(_root_line(root))

        _press("gg")
        -- Neovim fires CursorMoved from its main loop, which doesn't run while keys are fed with "x".
        vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })

        assert.equal(_root_line(root), _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])
    end)

    it("folds the directory under the cursor with h", function()
        require("sidecar").review()
        _go_to("src")

        _press("h")

        assert.same(
            { " ├╴▼ lua/sidecar", " │ └╴M one.lua", " ├╴▶ src", " ├╴D gone.lua" },
            vim.list_slice(_get_lines(), 4, 7)
        )
        assert.equal(6, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it("folds the directory that holds the file under the cursor with <Left> and moves there", function()
        require("sidecar").review()
        _go_to("new.lua")

        _press("<Left>")

        assert.equal(" ├╴▶ src", _get_lines()[6])
        assert.equal(6, vim.api.nvim_win_get_cursor(0)[1])

        -- A folded top-level directory has no directory around it to fold.
        _press("h")

        assert.equal(" ├╴▶ src", _get_lines()[6])
        assert.equal(6, vim.api.nvim_win_get_cursor(0)[1])
    end)

    it("folds every directory with Z, nested ones included, and unfolds them all again", function()
        repo.write(root, "src/lib/deep.lua", { "deep" })
        require("sidecar").review()
        _go_to("deep.lua")

        _press("Z")

        assert.same(
            { " ├╴▶ lua/sidecar", " ├╴▶ src", " ├╴D gone.lua", " └╴R renamed.lua" },
            vim.list_slice(_get_lines(), 4)
        )
        -- The file under the cursor is hidden, so the cursor moves to the top-level directory that holds it.
        assert.equal(5, vim.api.nvim_win_get_cursor(0)[1])

        -- The nested directory is folded too.
        _press("l")

        assert.same(
            { " ├╴▼ src", " │ ├╴▶ lib", " │ └╴? new.lua" },
            vim.list_slice(_get_lines(), 5, 7)
        )

        -- Not every directory is folded, so Z folds them all again.
        _press("Z")

        assert.same({ " ├╴▶ lua/sidecar", " ├╴▶ src" }, vim.list_slice(_get_lines(), 4, 5))

        _press("Z")

        assert.same({
            " ├╴▼ lua/sidecar",
            " │ └╴M one.lua",
            " ├╴▼ src",
            " │ ├╴▼ lib",
            " │ │ └╴? deep.lua",
            " │ └╴? new.lua",
            " ├╴D gone.lua",
            " └╴R renamed.lua",
        }, vim.list_slice(_get_lines(), 4))
        -- The cursor stays on the directory it was on.
        assert.equal(" ├╴▼ src", _get_lines()[vim.api.nvim_win_get_cursor(0)[1]])
    end)

    it("replaces the default keys of an action with a configured list", function()
        vim.g.sidecar_configuration = { checklist = { sidebar = { keys = { collapse = { "-" } } } } }
        require("sidecar").review()
        _go_to("new.lua")

        _press("h")

        assert.equal(" ├╴▼ src", _get_lines()[6])

        _press("-")

        assert.equal(" ├╴▶ src", _get_lines()[6])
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
        assert.equal("", vim.wo.winhighlight)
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

        assert.equal(" ├╴▼ lua/sidecar", _get_lines()[4])
        assert.equal(5, vim.api.nvim_win_get_cursor((assert(_get_window())))[1])
    end)

    it("colors the status of staged, partly staged, and unstaged files differently", function()
        require("sidecar").review()

        assert.equal("SidecarSidebarUnstaged", _get_status_highlight("one.lua", "M "))
        assert.equal("SidecarSidebarUnstaged", _get_status_highlight("new.lua", "?"))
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

        assert.is_true(vim.list_contains(_get_lines(), " ├╴? later.lua"))
        assert.equal(" │ └╴M one.lua", vim.api.nvim_get_current_line())
    end)

    it("closes and opens again with :Sidecar checklist", function()
        require("sidecar").review()

        vim.cmd("Sidecar checklist")

        assert.is_nil(_get_window())

        _press("<Plug>(SidecarChecklist)")

        assert.is_not_nil(_get_window())
        assert.equal(" Sidecar review  ✓ 0/4", _get_lines()[1])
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
        ---@param severity sidecar.CommentSeverity? The severity of the comment.
        local function _add_comment(range, text, severity)
            require("sidecar").comment(range, severity)
            vim.cmd.stopinsert()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { text })
            vim.cmd.write()
        end

        before_each(function()
            require("sidecar._commands.comment.sidebar").reset()
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/two.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Rename this.")
        end)

        after_each(function()
            -- Unlike the checklist, the comment list stays open after a test. Close it, or a test that
            -- leaves the cursor in it leaves a window that the next test cannot edit a file in.
            sidebar.close()
        end)

        it("shows every comment under its file", function()
            vim.cmd("Sidecar comments")

            assert.same({
                " Sidecar comments  1",
                "",
                _root_line(root),
                " └╴▼ lua/sidecar",
                "   └╴two.lua 1",
                "     └╴L1 Rename this.",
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
                " Sidecar comments  2",
                "",
                _root_line(root),
                " └╴▼ lua/sidecar",
                "   ├╴one.lua 1",
                "   │ └╴L1 Why upper case?",
                "   └╴two.lua 1",
                "     └╴L1 Rename this.",
            }, _get_lines())
        end)

        it("colors the lines of major and minor comments by severity", function()
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/one.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Crashes.", "major")
            vim.cmd.edit(vim.fs.joinpath(root, "src/new.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Slow.", "minor")

            vim.cmd("Sidecar comments")

            assert.equal("SidecarCommentMajor", _get_status_highlight("L1 Crashes.", "L1"))
            assert.equal("SidecarCommentMinor", _get_status_highlight("L1 Slow.", "L1"))
            assert.equal("SidecarComment", _get_status_highlight("L1 Rename this.", "L1"))
        end)

        it("groups the comments by severity with s, most important first, and by file again", function()
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/one.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Crashes.", "major")
            vim.cmd.edit(vim.fs.joinpath(root, "src/new.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Also crashes.", "major")
            vim.cmd("Sidecar comments")
            _go_to("Crashes.")

            _press("s")

            assert.same({
                " Sidecar comments  3 by severity",
                "",
                _root_line(root),
                " ├╴Major 2",
                " │ ├╴one.lua:L1 Crashes.",
                " │ └╴new.lua:L1 Also crashes.",
                " └╴Nit 1",
                "   └╴two.lua:L1 Rename this.",
            }, _get_lines())
            assert.equal("SidecarCommentMajor", _get_status_highlight("Major 2", "Major"))
            assert.equal("SidecarCommentMajor", _get_status_highlight("one.lua:L1", "one.lua:L1"))
            assert.equal("SidecarComment", _get_status_highlight("Nit 1", "Nit"))

            _press("s")

            assert.same({
                " Sidecar comments  3",
                "",
                _root_line(root),
                " ├╴▼ lua/sidecar",
                " │ ├╴one.lua 1",
                " │ │ └╴L1 Crashes.",
                " │ └╴two.lua 1",
                " │   └╴L1 Rename this.",
                " └╴▼ src",
                "   └╴new.lua 1",
                "     └╴L1 Also crashes.",
            }, _get_lines())
        end)

        it("colors private comments and groups them last by severity", function()
            vim.cmd.edit(vim.fs.joinpath(root, "src/new.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Ask Kim.", "private")
            vim.cmd("Sidecar comments")

            assert.equal("SidecarCommentPrivate", _get_status_highlight("L1 Ask Kim.", "L1"))

            _go_to("Ask Kim.")
            _press("s")

            assert.same({
                " Sidecar comments  2 by severity",
                "",
                _root_line(root),
                " ├╴Nit 1",
                " │ └╴two.lua:L1 Rename this.",
                " └╴Private 1",
                "   └╴new.lua:L1 Ask Kim.",
            }, _get_lines())
            assert.equal("SidecarCommentPrivate", _get_status_highlight("Private 1", "Private"))
        end)

        it("jumps to a comment grouped by severity with <CR>", function()
            vim.cmd.edit(vim.fs.joinpath(root, "lua/sidecar/one.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Crashes.", "major")
            vim.cmd("Sidecar comments")
            _go_to("Crashes.")
            _press("s")
            _go_to("two.lua:L1")

            _press("<CR>")

            assert.equal("lua/sidecar/two.lua", _current_file(root))
        end)

        --- Replace `vim.ui.select` with a function that records each question and answers with `answer`.
        ---
        ---@param answer string? The item to choose, or nil to cancel.
        ---@return string[] # The prompts asked so far.
        local function _answer(answer)
            local prompts = {}

            vim.ui.select = function(_, options, on_choice)
                table.insert(prompts, options.prompt)
                on_choice(answer)
            end

            return prompts
        end

        it("asks before deleting a comment on code that is still there with d", function()
            local bufnr = vim.api.nvim_get_current_buf()
            vim.cmd("Sidecar comments")
            _go_to("L1 Rename this.")
            local prompts = _answer("No")

            _press("d")

            assert.same({ "Delete the comment on line 1 of lua/sidecar/two.lua?" }, prompts)
            assert.equal(" Sidecar comments  1", _get_lines()[1])

            _answer("Yes")
            _press("d")

            assert.same({
                " Sidecar comments  0",
                "",
                _root_line(root),
            }, _get_lines())
            assert.same({}, vim.api.nvim_buf_get_extmarks(bufnr, comment.NAMESPACE, 0, -1, {}))
        end)

        it("deletes a comment on a deleted file with d without asking", function()
            vim.cmd.edit(vim.fs.joinpath(root, "src/new.lua"))
            _add_comment({ first_line = 1, last_line = 1, column = 1 }, "Remove this file.")
            vim.cmd.bwipeout({ bang = true })
            vim.fn.delete(vim.fs.joinpath(root, "src/new.lua"))
            vim.cmd("Sidecar comments")
            _go_to("L1 Remove this file.")
            local prompts = _answer("No")

            _press("d")

            assert.same({}, prompts)
            assert.same({
                " Sidecar comments  1",
                "",
                _root_line(root),
                " └╴▼ lua/sidecar",
                "   └╴two.lua 1",
                "     └╴L1 Rename this.",
            }, _get_lines())
        end)

        it("deletes a stale comment with d without asking", function()
            vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
            vim.cmd("Sidecar comments")
            _go_to("L1 Rename this.")
            local prompts = _answer("No")

            _press("d")

            assert.same({}, prompts)
            assert.equal(" Sidecar comments  0", _get_lines()[1])
        end)

        it("deletes a comment grouped by severity with d", function()
            vim.cmd("Sidecar comments")
            _go_to("L1 Rename this.")
            _press("s")
            _go_to("two.lua:L1")
            _answer("Yes")

            _press("d")

            assert.equal(" Sidecar comments  0 by severity", _get_lines()[1])
        end)

        it("does nothing on d on a file line", function()
            vim.cmd("Sidecar comments")
            local lines = _get_lines()
            _go_to("two.lua 1")
            local prompts = _answer("Yes")

            _press("d")

            assert.same({}, prompts)
            assert.same(lines, _get_lines())
        end)

        it("does nothing on s or d in the checklist", function()
            require("sidecar").review()
            local lines = _get_lines()
            _go_to("one.lua")

            _press("s")
            _press("d")

            assert.same(lines, _get_lines())
        end)

        it("closes with :Sidecar comments and switches from the checklist", function()
            require("sidecar").review()

            vim.cmd("Sidecar comments")

            assert.equal(" Sidecar comments  1", _get_lines()[1])

            vim.cmd("Sidecar comments")

            assert.is_nil(_get_window())
        end)
    end)
end)
