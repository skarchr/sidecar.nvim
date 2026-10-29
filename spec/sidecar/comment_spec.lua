--- Make sure review comments are written, drawn, saved, restored, and deleted.

local comment = require("sidecar._commands.comment.runner")
local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify
local _ORIGINAL_SELECT = vim.ui.select

--- Get the virtual lines of the comments drawn in a buffer.
---
---@param bufnr integer The buffer.
---@return table<integer, table[]> # 0-based row to the virtual lines drawn below it.
local function _get_virtual_lines(bufnr)
    local drawn = {}

    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, comment.NAMESPACE, 0, -1, { details = true })) do
        if mark[4].virt_lines then
            drawn[mark[2]] = mark[4].virt_lines
        end
    end

    return drawn
end

--- Get the text of the comments drawn in a buffer.
---
---@param bufnr integer The buffer.
---@return table<integer, string[]> # 0-based row to the virtual lines drawn below it.
local function _get_drawn(bufnr)
    return vim.tbl_map(function(lines)
        return vim.tbl_map(function(line)
            return table.concat(vim.tbl_map(function(chunk)
                return chunk[1]
            end, line))
        end, lines)
    end, _get_virtual_lines(bufnr))
end

--- Get the highlight groups of each chunk of the first two lines of a drawn comment.
---
---@param bufnr integer The buffer.
---@param row integer The 0-based row the comment is drawn under.
---@return string[][] # The groups of the top border and of the first line of text.
local function _get_box_highlights(bufnr, row)
    return vim.tbl_map(function(line)
        return vim.tbl_map(function(chunk)
            return chunk[2]
        end, line)
    end, { _get_virtual_lines(bufnr)[row][1], _get_virtual_lines(bufnr)[row][2] })
end

--- Build the lines of a rounded comment box that is 24 cells wide inside.
---
---@param top string The start of the top border, up to and including the title.
---@param body string[] The lines of text in the box.
---@return string[] # The lines of the box.
local function _box(top, body)
    local lines = { top .. string.rep("─", 25 - vim.fn.strdisplaywidth(top)) .. "╮" }

    for _, text in ipairs(body) do
        table.insert(lines, "│ " .. text .. string.rep(" ", 22 - vim.fn.strdisplaywidth(text)) .. " │")
    end

    table.insert(lines, "╰" .. string.rep("─", 24) .. "╯")

    return lines
end

--- Get the signs drawn next to comments in a buffer.
---
---@param bufnr integer The buffer.
---@return table<integer, { text: string, highlight: string }> # 0-based row to its sign.
local function _get_signs(bufnr)
    local signs = {}

    for _, mark in
        ipairs(vim.api.nvim_buf_get_extmarks(bufnr, comment.NAMESPACE, 0, -1, { details = true, type = "sign" }))
    do
        signs[mark[2]] = { text = vim.trim(mark[4].sign_text), highlight = mark[4].sign_hl_group }
    end

    return signs
end

--- Read the saved comments of the repository.
---
---@param root string The repository root.
---@return sidecar.Comment[] # The comments.
local function _get_saved(root)
    local path = root .. "/.git/sidecar/comments.json"

    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).comments
end

--- Read the saved summary of the repository.
---
---@param root string The repository root.
---@return string? # The summary.
local function _get_saved_summary(root)
    local path = root .. "/.git/sidecar/comments.json"

    return vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).summary
end

--- Type `lines` into the open comment editor and save.
---
---@param lines string[] The comment text.
local function _type_and_save(lines)
    assert.matches("^sidecar://comment/", vim.api.nvim_buf_get_name(0))
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd.write()
end

describe("comments", function()
    local root
    local path
    local messages

    before_each(function()
        configuration.reset()
        -- Keep the drawn boxes short.
        vim.g.sidecar_configuration = { comment = { width = 24 }, checklist = { provider = "quickfix" } }
        messages = repo.capture_notifications()
        root = repo.create({ ["file.lua"] = { "local a = 1", "    local b = 2", "local c = 3", "return a" } })
        path = vim.fs.joinpath(root, "file.lua")
        vim.cmd.edit(path)
    end)

    after_each(function()
        vim.notify = _ORIGINAL_NOTIFY
        vim.ui.select = _ORIGINAL_SELECT
        repo.remove(root)
    end)

    it("saves and draws a comment on a range of lines", function()
        require("sidecar").comment({ first_line = 2, last_line = 3, column = 5 })
        _type_and_save({ "Rename these.", "They shadow globals." })

        assert.same({
            {
                id = 1,
                path = "file.lua",
                start_line = 2,
                end_line = 3,
                col = 5,
                body = "Rename these.\nThey shadow globals.",
                anchor_text = "    local b = 2",
            },
        }, _get_saved(root))
        assert.same({ [2] = _box("├─ L2-3 ", { "Rename these.", "They shadow globals." }) }, _get_drawn(0))
    end)

    it("toggles comment boxes from the command and mapping while keeping signs and saved comments", function()
        require("sidecar").comment({ first_line = 1, last_line = 2, column = 1 }, "major")
        _type_and_save({ "Keep this." })
        local drawn = _get_drawn(0)
        local signs = _get_signs(0)
        local saved = vim.fn.readfile(root .. "/.git/sidecar/comments.json")

        vim.cmd("Sidecar comments toggle")

        assert.same({}, _get_drawn(0))
        assert.same(signs, _get_signs(0))
        assert.same(saved, vim.fn.readfile(root .. "/.git/sidecar/comments.json"))

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarToggleComments)"), "x", false)

        assert.same(drawn, _get_drawn(0))
        assert.same(signs, _get_signs(0))
        assert.same(saved, vim.fn.readfile(root .. "/.git/sidecar/comments.json"))
    end)

    it("keeps boxes hidden through refreshes, edits, and buffer writes", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Original." })
        require("sidecar").toggle_comments()
        require("sidecar").refresh_comments()
        require("sidecar").comment()
        _type_and_save({ "Updated." })
        vim.cmd.write()

        assert.same({}, _get_drawn(0))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
        require("sidecar").toggle_comments()
        assert.same({ [0] = _box("├─ L1 ", { "Updated." }) }, _get_drawn(0))
    end)

    it("tracks unsaved line changes while toggling hidden comments", function()
        require("sidecar").comment({ first_line = 2, last_line = 3, column = 1 })
        _type_and_save({ "Moved." })
        vim.api.nvim_buf_set_lines(0, 0, 0, false, { "-- inserted" })
        require("sidecar").toggle_comments()
        vim.api.nvim_buf_set_lines(0, 0, 0, false, { "-- another" })
        require("sidecar").toggle_comments()

        assert.same({ [4] = _box("├─ L4-5 ", { "Moved." }) }, _get_drawn(0))
        vim.cmd.write()
        assert.same({ 4, 5 }, { _get_saved(root)[1].start_line, _get_saved(root)[1].end_line })
    end)

    it("toggles all buffers and keeps reopened files hidden", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "First." })
        local first = vim.api.nvim_get_current_buf()
        repo.write(root, "other.lua", { "return 2" })
        vim.cmd.edit(root .. "/other.lua")
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Other." })

        vim.cmd("Sidecar comments toggle")

        assert.same({}, _get_drawn(first))
        assert.same({}, _get_drawn(0))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(first))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
        local other = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_delete(first, { force = true })
        vim.cmd.edit(path)
        assert.same({}, _get_drawn(0))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))

        require("sidecar").toggle_comments()

        assert.same({ [0] = _box("├─ L1 ", { "First." }) }, _get_drawn(0))
        assert.same({ [0] = _box("├─ L1 ", { "Other." }) }, _get_drawn(other))
    end)

    it("applies hidden visibility to newly opened files and toggles from non-file buffers", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Saved." })
        vim.cmd("silent! %bwipeout!")
        vim.cmd.enew()
        vim.bo.buftype = "nofile"

        require("sidecar").toggle_comments()
        vim.cmd.edit(path)

        assert.same({}, _get_drawn(0))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
        require("sidecar").toggle_comments()
        assert.same({ [0] = _box("├─ L1 ", { "Saved." }) }, _get_drawn(0))
    end)

    it("can hide boxes before adding the first comment", function()
        require("sidecar").toggle_comments()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "New." })

        assert.same({}, _get_drawn(0))
        assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
        require("sidecar").toggle_comments()
        assert.same({ [0] = _box("├─ L1 ", { "New." }) }, _get_drawn(0))
    end)

    it("lets other plugins forget the editor buffer when it is saved with :w", function()
        -- Like a markdown language server or linter that reports diagnostics in the editor.
        local namespace = vim.api.nvim_create_namespace("sidecar_test_editor_diagnostics")

        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        local editor = vim.api.nvim_get_current_buf()
        vim.diagnostic.set(namespace, editor, { { lnum = 0, col = 0, message = "Spelling." } })
        _type_and_save({ "Fine." })

        assert.is_false(vim.api.nvim_buf_is_valid(editor))
        assert.same({}, vim.diagnostic.get(nil, { namespace = namespace }))
    end)

    it("comments on the cursor line from the command", function()
        vim.api.nvim_win_set_cursor(0, { 3, 6 })

        vim.cmd("Sidecar comment")
        _type_and_save({ "Why 3?" })

        local saved = _get_saved(root)[1]
        assert.same({ 3, 3, 7 }, { saved.start_line, saved.end_line, saved.col })
    end)

    it("comments on a visual selection from the command", function()
        vim.cmd("normal! 2GVj")
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

        vim.cmd("'<,'>Sidecar comment")
        _type_and_save({ "Both lines." })

        local saved = _get_saved(root)[1]
        assert.same({ 2, 3, 1 }, { saved.start_line, saved.end_line, saved.col })
    end)

    it("comments on a visual selection from the <Plug> mapping", function()
        vim.api.nvim_win_set_cursor(0, { 1, 6 })
        vim.api.nvim_feedkeys("vj" .. vim.keycode("<Plug>(SidecarComment)"), "x", false)
        _type_and_save({ "Selection." })

        local saved = _get_saved(root)[1]
        assert.same({ 1, 2, 7 }, { saved.start_line, saved.end_line, saved.col })
    end)

    it("edits the comment on the cursor line", function()
        require("sidecar").comment({ first_line = 1, last_line = 2, column = 1 })
        _type_and_save({ "First." })
        vim.api.nvim_win_set_cursor(0, { 2, 0 })

        require("sidecar").comment()

        assert.same({ "First." }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
        _type_and_save({ "Second." })
        assert.equal(1, #_get_saved(root))
        assert.equal("Second.", _get_saved(root)[1].body)
    end)

    it("hides the box of the comment being edited and keeps other comments drawn", function()
        local source = vim.api.nvim_get_current_buf()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "First." })
        require("sidecar").comment({ first_line = 3, last_line = 3, column = 1 })
        _type_and_save({ "Other." })
        local signs = _get_signs(source)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        require("sidecar").comment()

        assert.same({ [2] = _box("├─ L3 ", { "Other." }) }, _get_drawn(source))
        assert.same(signs, _get_signs(source))
        _type_and_save({ "Second." })
        assert.same({
            [0] = _box("├─ L1 ", { "Second." }),
            [2] = _box("├─ L3 ", { "Other." }),
        }, _get_drawn(source))
    end)

    it("draws the box of the edited comment again when the editor is cancelled", function()
        local source = vim.api.nvim_get_current_buf()
        require("sidecar").comment({ first_line = 2, last_line = 2, column = 1 })
        _type_and_save({ "Keep me." })
        vim.api.nvim_buf_set_lines(source, 0, 0, false, { "-- inserted" })
        vim.api.nvim_win_set_cursor(0, { 3, 0 })

        require("sidecar").comment()

        assert.same({}, _get_drawn(source))
        vim.cmd.close()
        assert.same({ [2] = _box("╭───┴─ L3 ", { "Keep me." }) }, _get_drawn(source))
    end)

    it("cancels an unchanged comment with q without asking", function()
        local source = vim.api.nvim_get_current_buf()
        local asked = false
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function()
            asked = true
        end

        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        vim.api.nvim_feedkeys("q", "x", false)

        assert.is_false(asked)
        assert.equal(source, vim.api.nvim_get_current_buf())
    end)

    it("keeps the editor open when discarding unsaved text is declined", function()
        local question = nil
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(items, options, on_choice)
            question = { items = items, prompt = options.prompt }
            on_choice("No", 1)
        end

        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        local editor = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_lines(editor, 0, -1, false, { "Draft." })
        vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "x", false)

        assert.same({ items = { "No", "Yes" }, prompt = "Discard the unsaved comment?" }, question)
        assert.equal(editor, vim.api.nvim_get_current_buf())
        assert.same({ "Draft." }, vim.api.nvim_buf_get_lines(editor, 0, -1, false))
    end)

    it("discards unsaved text with q when confirmed", function()
        local source = vim.api.nvim_get_current_buf()
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("Yes", 2)
        end

        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Draft." })
        vim.api.nvim_feedkeys("q", "x", false)

        assert.equal(source, vim.api.nvim_get_current_buf())
        assert.equal(0, vim.fn.filereadable(root .. "/.git/sidecar/comments.json"))
    end)

    it("does not save an empty comment", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "", "" })

        assert.equal(0, vim.fn.filereadable(root .. "/.git/sidecar/comments.json"))
    end)

    it("keeps comments with their code when lines are added above", function()
        require("sidecar").comment({ first_line = 3, last_line = 3, column = 1 })
        _type_and_save({ "About c." })

        vim.api.nvim_buf_set_lines(0, 0, 0, false, { "-- new first line" })
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "About the header." })

        local saved = _get_saved(root)
        assert.equal(4, saved[1].start_line)
        assert.equal(1, saved[2].start_line)
    end)

    it("saves moved positions when the file is written", function()
        require("sidecar").comment({ first_line = 3, last_line = 3, column = 1 })
        _type_and_save({ "About c." })
        vim.api.nvim_buf_set_lines(0, 0, 0, false, { "-- one", "-- two" })

        vim.cmd("silent write")

        assert.equal(5, _get_saved(root)[1].start_line)
        assert.same({ [4] = _box("├─ L5 ", { "About c." }) }, _get_drawn(0))

        vim.cmd.edit({ bang = true })

        assert.same({ [4] = _box("├─ L5 ", { "About c." }) }, _get_drawn(0))
    end)

    it("draws saved comments again when the file is opened", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Saved." })
        vim.cmd("silent! %bwipeout!")

        vim.cmd.edit(path)

        assert.same({ [0] = _box("├─ L1 ", { "Saved." }) }, _get_drawn(0))
    end)

    describe("in a worktree", function()
        local worktree

        before_each(function()
            worktree = root .. "-worktree"
            repo.git(root, { "worktree", "add", "-q", "--detach", worktree })
        end)

        after_each(function()
            vim.cmd("silent! %bwipeout!")
            vim.fn.delete(worktree, "rf")
        end)

        it("draws saved comments when a file opens", function()
            local git_dir = vim.trim(repo.git(worktree, { "rev-parse", "--absolute-git-dir" }))
            local saved = {
                id = 1,
                path = "file.lua",
                start_line = 1,
                end_line = 1,
                col = 1,
                body = "Saved.",
                anchor_text = "local a = 1",
            }
            local file = git_dir .. "/sidecar/comments.json"
            vim.fn.mkdir(vim.fs.dirname(file), "p")
            vim.fn.writefile({ vim.json.encode({ next_id = 2, comments = { saved } }) }, file)

            vim.cmd.edit(vim.fs.joinpath(worktree, "file.lua"))

            assert.same({ [0] = _box("├─ L1 ", { "Saved." }) }, _get_drawn(0))
        end)

        it("does not load the comments when the worktree has none", function()
            local sidecar = require("sidecar")
            local original = sidecar.refresh_comments
            local calls = 0
            ---@diagnostic disable-next-line: duplicate-set-field Restored below.
            sidecar.refresh_comments = function()
                calls = calls + 1
            end

            finally(function()
                sidecar.refresh_comments = original
            end)

            vim.cmd.edit(vim.fs.joinpath(worktree, "file.lua"))

            assert.equal(0, calls)
        end)
    end)

    it("points the box at the first character of the line above it", function()
        require("sidecar").comment({ first_line = 2, last_line = 2, column = 5 })
        _type_and_save({ "Indented." })

        assert.same({ [1] = _box("╭───┴─ L2 ", { "Indented." }) }, _get_drawn(0))
        assert.same({
            { "SidecarCommentBorder", "SidecarCommentTitle", "SidecarCommentBorder" },
            { "SidecarCommentBorder", "SidecarCommentText", "SidecarCommentBorder" },
        }, _get_box_highlights(0, 1))
    end)

    it("wraps long comments at spaces", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "one two three four five six seven", "", "abcdefghijklmnopqrstuvwxyz0" })

        assert.same({
            [0] = _box("├─ L1 ", { "one two three four", "five six seven", "", "abcdefghijklmnopqrstuv", "wxyz0" }),
        }, _get_drawn(0))
    end)

    it("draws the box with the configured border", function()
        vim.g.sidecar_configuration = { comment = { width = 24, border = "single" } }
        require("sidecar").comment({ first_line = 2, last_line = 2, column = 5 })
        _type_and_save({ "Single." })

        local drawn = _get_drawn(0)[1]
        assert.equal("┌───┴─ L2 " .. string.rep("─", 15) .. "┐", drawn[1])
        assert.equal("└" .. string.rep("─", 24) .. "┘", drawn[3])
    end)

    it("fits the box and the editor into a narrow window", function()
        vim.g.sidecar_configuration = nil
        vim.cmd.vsplit()
        vim.cmd("vertical resize 30")
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Narrow." })

        local drawn = _get_drawn(0)[0]
        assert.equal(30, vim.fn.strdisplaywidth(drawn[1]))
        assert.equal(30, vim.fn.strdisplaywidth(drawn[2]))

        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        require("sidecar").comment()

        assert.equal(28, vim.api.nvim_win_get_config(0).width)
        vim.cmd.close()
        vim.cmd.only()
    end)

    it("shows a sign on the line the comment is drawn under", function()
        require("sidecar").comment({ first_line = 1, last_line = 2, column = 1 })
        _type_and_save({ "Two lines." })

        assert.same({ [1] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
    end)

    it("uses the configured sign", function()
        vim.g.sidecar_configuration = { comment = { width = 24, sign = "󰆉" } }
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Icon." })

        assert.same({ [0] = { text = "󰆉", highlight = "SidecarComment" } }, _get_signs(0))
    end)

    it("hides the sign when it is false", function()
        vim.g.sidecar_configuration = { comment = { width = 24, sign = false } }
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "No sign." })

        assert.same({}, _get_signs(0))
        assert.same({ [0] = _box("├─ L1 ", { "No sign." }) }, _get_drawn(0))
    end)

    it("marks comments stale when their code changed", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Saved." })
        vim.cmd("silent! %bwipeout!")
        repo.write(root, "file.lua", { "local a = 100", "return a" })

        vim.cmd.edit(path)

        assert.same({ [0] = _box("├─ L1 · stale ", { "Saved." }) }, _get_drawn(0))
        assert.same({
            { "SidecarCommentStale", "SidecarCommentStale", "SidecarCommentStale" },
            { "SidecarCommentStale", "SidecarCommentText", "SidecarCommentStale" },
        }, _get_box_highlights(0, 0))
        assert.same({ [0] = { text = "c", highlight = "SidecarCommentStale" } }, _get_signs(0))
    end)

    describe("severity", function()
        it("draws a major comment in red and names its severity in the title", function()
            require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 }, "major")
            _type_and_save({ "Crashes." })

            assert.equal("major", _get_saved(root)[1].severity)
            assert.same({ [0] = _box("├─ L1 · major ", { "Crashes." }) }, _get_drawn(0))
            assert.same({
                { "SidecarCommentMajor", "SidecarCommentMajor", "SidecarCommentMajor" },
                { "SidecarCommentMajor", "SidecarCommentText", "SidecarCommentMajor" },
            }, _get_box_highlights(0, 0))
            assert.same({ [0] = { text = "c", highlight = "SidecarCommentMajor" } }, _get_signs(0))
        end)

        it("draws a minor comment written from the command in yellow", function()
            vim.api.nvim_win_set_cursor(0, { 3, 6 })

            vim.cmd("Sidecar comment minor")
            _type_and_save({ "Slow." })

            local saved = _get_saved(root)[1]
            assert.same({ 3, 3, 7, "minor" }, { saved.start_line, saved.end_line, saved.col, saved.severity })
            assert.same({ [2] = _box("├─ L3 · minor ", { "Slow." }) }, _get_drawn(0))
            assert.same({
                { "SidecarCommentMinor", "SidecarCommentMinor", "SidecarCommentMinor" },
                { "SidecarCommentMinor", "SidecarCommentText", "SidecarCommentMinor" },
            }, _get_box_highlights(0, 2))
            assert.same({ [2] = { text = "c", highlight = "SidecarCommentMinor" } }, _get_signs(0))
        end)

        it("comments on a visual selection with a severity from the command", function()
            vim.cmd("normal! 2GVj")
            vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

            vim.cmd("'<,'>Sidecar comment major")
            _type_and_save({ "Both lines." })

            local saved = _get_saved(root)[1]
            assert.same({ 2, 3, 1, "major" }, { saved.start_line, saved.end_line, saved.col, saved.severity })
        end)

        it("names the severity in the title of the editor", function()
            vim.cmd("Sidecar comment major")

            assert.equal(" Sidecar major comment (:w save, q cancel) ", vim.api.nvim_win_get_config(0).title[1][1])
        end)

        it("saves a nit without a severity and draws it like any other comment", function()
            vim.cmd("Sidecar comment nit")
            _type_and_save({ "Style." })

            assert.is_nil(_get_saved(root)[1].severity)
            assert.same({ [0] = _box("├─ L1 ", { "Style." }) }, _get_drawn(0))
            assert.same({ [0] = { text = "c", highlight = "SidecarComment" } }, _get_signs(0))
        end)

        it("changes the severity of the comment on the cursor line without opening the editor", function()
            require("sidecar").comment({ first_line = 1, last_line = 2, column = 1 })
            _type_and_save({ "Look again." })
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            vim.cmd("Sidecar comment major")

            assert.equal(path, vim.api.nvim_buf_get_name(0))
            assert.same({ "Look again.", "major" }, { _get_saved(root)[1].body, _get_saved(root)[1].severity })
            assert.same({ [1] = _box("╭───┴─ L1-2 · major ", { "Look again." }) }, _get_drawn(0))

            vim.cmd("Sidecar comment nit")

            assert.equal(1, #_get_saved(root))
            assert.is_nil(_get_saved(root)[1].severity)
            assert.same({ [1] = _box("╭───┴─ L1-2 ", { "Look again." }) }, _get_drawn(0))
        end)

        it("draws a private comment written from the command in its own color", function()
            vim.cmd("Sidecar comment private")

            assert.equal(" Sidecar private comment (:w save, q cancel) ", vim.api.nvim_win_get_config(0).title[1][1])
            _type_and_save({ "Ask Kim." })

            assert.equal("private", _get_saved(root)[1].severity)
            assert.same({ [0] = _box("├─ L1 · private ", { "Ask Kim." }) }, _get_drawn(0))
            assert.same({
                { "SidecarCommentPrivate", "SidecarCommentPrivate", "SidecarCommentPrivate" },
                { "SidecarCommentPrivate", "SidecarCommentText", "SidecarCommentPrivate" },
            }, _get_box_highlights(0, 0))
            assert.same({ [0] = { text = "c", highlight = "SidecarCommentPrivate" } }, _get_signs(0))
        end)

        it("makes the comment on the cursor line private and public again", function()
            require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 }, "minor")
            _type_and_save({ "Follow up." })
            vim.api.nvim_win_set_cursor(0, { 1, 0 })

            vim.cmd("Sidecar comment private")

            assert.same({ "Follow up.", "private" }, { _get_saved(root)[1].body, _get_saved(root)[1].severity })

            vim.cmd("Sidecar comment minor")

            assert.same({ "Follow up.", "minor" }, { _get_saved(root)[1].body, _get_saved(root)[1].severity })
        end)

        it("keeps the severity when the comment is edited", function()
            require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 }, "minor")
            _type_and_save({ "First." })
            vim.api.nvim_win_set_cursor(0, { 1, 0 })

            require("sidecar").comment()

            assert.equal(" Sidecar minor comment (:w save, q cancel) ", vim.api.nvim_win_get_config(0).title[1][1])
            _type_and_save({ "Second." })
            assert.same({ "Second.", "minor" }, { _get_saved(root)[1].body, _get_saved(root)[1].severity })
        end)

        it("keeps the severity color of a stale comment and marks its title stale", function()
            require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 }, "major")
            _type_and_save({ "Saved." })
            vim.cmd("silent! %bwipeout!")
            repo.write(root, "file.lua", { "local a = 100", "return a" })

            vim.cmd.edit(path)

            assert.same({ [0] = _box("├─ L1 · major · stale ", { "Saved." }) }, _get_drawn(0))
            assert.same({
                { "SidecarCommentMajor", "SidecarCommentStale", "SidecarCommentMajor" },
                { "SidecarCommentMajor", "SidecarCommentText", "SidecarCommentMajor" },
            }, _get_box_highlights(0, 0))
            assert.same({ [0] = { text = "c", highlight = "SidecarCommentMajor" } }, _get_signs(0))
        end)

        it("reports an unknown severity and opens no editor", function()
            require("sidecar").comment(nil, "blocker")

            assert.same({
                message = 'Sidecar: Unknown comment severity "blocker". '
                    .. 'Expected "major", "minor", "nit", or "private".',
                level = vim.log.levels.ERROR,
            }, messages[1])
            assert.equal(path, vim.api.nvim_buf_get_name(0))
        end)

        it("completes the severities after :Sidecar comment", function()
            local completions = vim.fn.getcompletion("Sidecar comment m", "cmdline")
            table.sort(completions)

            assert.same({ "major", "minor" }, completions)
            assert.same({ "private" }, vim.fn.getcompletion("Sidecar comment pr", "cmdline"))
        end)

        it("lists major, minor, and private comments as errors, warnings, and notes in quickfix", function()
            require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 }, "major")
            _type_and_save({ "Major." })
            require("sidecar").comment({ first_line = 2, last_line = 2, column = 1 }, "private")
            _type_and_save({ "Private." })
            require("sidecar").comment({ first_line = 3, last_line = 3, column = 1 }, "minor")
            _type_and_save({ "Minor." })
            require("sidecar").comment({ first_line = 4, last_line = 4, column = 1 })
            _type_and_save({ "Nit." })

            vim.cmd("Sidecar comments")

            assert.same(
                { { "Major.", "E" }, { "Private.", "N" }, { "Minor.", "W" }, { "Nit.", "" } },
                vim.tbl_map(function(item)
                    return { item.text, item.type }
                end, vim.fn.getqflist())
            )
        end)
    end)

    it("deletes the comment on the cursor line", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "Gone soon." })
        vim.api.nvim_win_set_cursor(0, { 1, 0 })

        vim.cmd("Sidecar comment delete")

        assert.same({}, _get_saved(root))
        assert.same({}, _get_drawn(0))
    end)

    it("warns when there is no comment to delete", function()
        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarCommentDelete)"), "x", false)

        assert.same(
            { message = "Sidecar: There is no comment on line 1 of file.lua.", level = vim.log.levels.WARN },
            messages[1]
        )
    end)

    it("lists every comment in the quickfix list", function()
        require("sidecar").comment({ first_line = 2, last_line = 3, column = 5 })
        _type_and_save({ "Second line.", "More." })

        vim.cmd("Sidecar comments")

        local items = vim.fn.getqflist()
        assert.equal(1, #items)
        assert.same({ 2, 3, 5, "Second line." }, { items[1].lnum, items[1].end_lnum, items[1].col, items[1].text })
        assert.equal("Sidecar comments", vim.fn.getqflist({ title = 0 }).title)
    end)

    it("lists every comment from the <Plug> mapping", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "First line." })
        vim.cmd.wincmd("p")

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarComments)"), "x", false)

        assert.equal("Sidecar comments", vim.fn.getqflist({ title = 0 }).title)
        assert.same(
            { "First line." },
            vim.tbl_map(function(item)
                return item.text
            end, vim.fn.getqflist())
        )
    end)

    it("clears every comment after confirmation", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "One." })
        local items = nil
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(choices, _, on_choice)
            items = choices
            on_choice("Yes", 2)
        end

        vim.cmd("Sidecar comments clear")

        assert.same({ "No", "Yes" }, items)
        assert.same({}, _get_saved(root))
        assert.same({}, _get_drawn(0))
    end)

    it("keeps comments when clearing is not confirmed", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "One." })
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("No", 1)
        end

        require("sidecar").clear_comments()

        assert.equal(1, #_get_saved(root))
    end)

    it("keeps comments when the question is cancelled", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "One." })

        require("sidecar").clear_comments()

        assert.equal(1, #_get_saved(root))
    end)

    it("writes the summary in an editor in the middle of the screen", function()
        vim.cmd("Sidecar comment summary")

        assert.equal("editor", vim.api.nvim_win_get_config(0).relative)
        _type_and_save({ "Looks good overall.", "", "Error handling is inconsistent." })

        assert.equal("Looks good overall.\n\nError handling is inconsistent.", _get_saved_summary(root))
        assert.same({}, _get_saved(root))
    end)

    it("opens the summary editor with the summary height, capped to fit the screen", function()
        configuration.reset()
        vim.g.sidecar_configuration = { comment = { summary_height = 12 } }

        require("sidecar").summary()

        assert.equal(12, vim.api.nvim_win_get_height(0))
        vim.cmd.stopinsert()
        vim.cmd.close()
        configuration.reset()
        vim.g.sidecar_configuration = { comment = { summary_height = 1000 } }

        require("sidecar").summary()

        assert.equal(vim.o.lines - 4, vim.api.nvim_win_get_height(0))
    end)

    it("edits the saved summary and deletes it when saved empty", function()
        require("sidecar").summary()
        _type_and_save({ "First." })

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarSummary)"), "x", false)

        assert.same({ "First." }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
        _type_and_save({ "" })
        assert.is_nil(_get_saved_summary(root))
    end)

    it("keeps the summary when the editor is cancelled", function()
        require("sidecar").summary()
        _type_and_save({ "Keep me." })
        require("sidecar").summary()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Changed." })
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("Yes", 2)
        end

        vim.api.nvim_feedkeys("q", "x", false)

        assert.matches("^" .. vim.pesc(root), vim.api.nvim_buf_get_name(0))
        assert.equal("Keep me.", _get_saved_summary(root))
    end)

    it("clears the summary with the comments", function()
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        _type_and_save({ "One." })
        require("sidecar").summary()
        _type_and_save({ "Summary." })
        local question = nil
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, options, on_choice)
            question = options.prompt
            on_choice("Yes", 2)
        end

        require("sidecar").clear_comments()

        assert.equal("Delete all 1 sidecar comments and the summary?", question)
        assert.same({}, _get_saved(root))
        assert.is_nil(_get_saved_summary(root))
    end)

    it("clears a summary when there are no comments", function()
        require("sidecar").summary()
        _type_and_save({ "Summary." })
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("Yes", 2)
        end

        require("sidecar").clear_comments()

        assert.is_nil(_get_saved_summary(root))
        assert.same(
            { message = "Sidecar: Deleted 0 comments and the summary.", level = vim.log.levels.INFO },
            messages[#messages]
        )
    end)

    it("reports buffers that are not files", function()
        vim.cmd.enew()
        vim.bo.buftype = "nofile"

        require("sidecar").comment()

        assert.equal(vim.log.levels.ERROR, messages[1].level)
        assert.matches("Only files can have comments", messages[1].message)
    end)

    describe("saved comments file", function()
        --- Build a comments file with one comment on the first line of `file.lua` that sidecar accepts.
        ---
        ---@return table # The whole file.
        local function _valid_data()
            return {
                next_id = 2,
                comments = {
                    {
                        id = 1,
                        path = "file.lua",
                        start_line = 1,
                        end_line = 1,
                        col = 1,
                        body = "Note.",
                        anchor_text = "local a = 1",
                    },
                },
            }
        end

        --- Save `data` as the comments file of the repository, the way an agent writes it.
        ---
        ---@param data table The whole file.
        local function _write_file(data)
            repo.write(root, ".git/sidecar/comments.json", { vim.json.encode(data) })
        end

        it("reports a comments file that is a symlink and draws nothing", function()
            vim.fn.mkdir(root .. "/.git/sidecar", "p")
            assert(vim.uv.fs_symlink("/dev/zero", root .. "/.git/sidecar/comments.json"))

            require("sidecar").refresh_comments()

            assert.equal(1, #messages)
            assert.equal(vim.log.levels.ERROR, messages[1].level)
            assert.matches('comments.json": it is a link, not a file.', messages[1].message, 1, true)
            assert.same({}, _get_drawn(0))
        end)

        it("gives a new comment an id that no saved comment has when next_id is too low", function()
            local data = _valid_data()
            data.next_id = nil
            _write_file(data)
            require("sidecar").refresh_comments()

            require("sidecar").comment({ first_line = 3, last_line = 3, column = 1 })
            _type_and_save({ "Mine." })

            local saved = vim.tbl_map(function(saved_comment)
                return { saved_comment.id, saved_comment.body }
            end, _get_saved(root))

            assert.same({ { 1, "Note." }, { 2, "Mine." } }, saved)
        end)

        it("draws comments on files whose name contains two dots", function()
            local data = _valid_data()
            table.insert(data.comments, vim.tbl_extend("force", data.comments[1], { id = 2, path = "dir/a..b.lua" }))
            _write_file(data)

            require("sidecar").refresh_comments()

            assert.same({}, messages)
            assert.same(_box("├─ L1 ", { "Note." }), _get_drawn(0)[0])
        end)

        it("draws comments that an agent marked with any severity", function()
            local data = _valid_data()
            data.comments[1].severity = "nit"
            table.insert(
                data.comments,
                vim.tbl_extend("force", data.comments[1], { id = 2, start_line = 2, end_line = 2 })
            )
            data.comments[2].severity = "minor"
            data.comments[2].anchor_text = "    local b = 2"
            _write_file(data)

            require("sidecar").refresh_comments()

            assert.same({}, messages)
            assert.same(
                { [0] = _box("├─ L1 ", { "Note." }), [1] = _box("╭───┴─ L2 · minor ", { "Note." }) },
                _get_drawn(0)
            )
        end)

        for _, case in ipairs({
            {
                name = "a path above the repository",
                field = "path",
                shown = '"../outside.lua"',
                edit = function(data)
                    data.comments[1].path = "../outside.lua"
                end,
            },
            {
                name = "a path that climbs out through a directory",
                field = "path",
                shown = '"a/../../outside.lua"',
                edit = function(data)
                    data.comments[1].path = "a/../../outside.lua"
                end,
            },
            {
                name = "an absolute path",
                field = "path",
                shown = '"/etc/hosts"',
                edit = function(data)
                    data.comments[1].path = "/etc/hosts"
                end,
            },
            {
                name = "an empty path",
                field = "path",
                shown = '""',
                edit = function(data)
                    data.comments[1].path = ""
                end,
            },
            {
                name = "a start line of 0",
                field = "start_line",
                shown = "0",
                edit = function(data)
                    data.comments[1].start_line = 0
                end,
            },
            {
                name = "an end line above the start line",
                field = "end_line",
                shown = "1",
                edit = function(data)
                    data.comments[1].start_line = 2
                end,
            },
            {
                name = "a null column",
                field = "col",
                shown = "vim.NIL",
                edit = function(data)
                    data.comments[1].col = vim.NIL
                end,
            },
            {
                name = "a comment without a body",
                field = "body",
                shown = "nil",
                edit = function(data)
                    data.comments[1].body = nil
                end,
            },
            {
                name = "an unknown severity",
                field = "severity",
                shown = '"critical"',
                edit = function(data)
                    data.comments[1].severity = "critical"
                end,
            },
            {
                name = "a null summary",
                field = "summary",
                shown = "vim.NIL",
                edit = function(data)
                    data.summary = vim.NIL
                end,
            },
            {
                name = "two comments with the same id",
                field = "id",
                shown = "1",
                edit = function(data)
                    table.insert(data.comments, vim.tbl_extend("force", data.comments[1], { body = "Other." }))
                end,
            },
            {
                name = "a next_id that is a string",
                field = "next_id",
                shown = '"3"',
                edit = function(data)
                    data.next_id = "3"
                end,
            },
        }) do
            it("reports " .. case.name .. " and draws nothing", function()
                local data = _valid_data()
                case.edit(data)
                _write_file(data)

                require("sidecar").refresh_comments()

                assert.equal(1, #messages)
                assert.equal(vim.log.levels.ERROR, messages[1].level)
                assert.matches("comments.json", messages[1].message, 1, true)
                assert.matches(string.format('"%s" = %s', case.field, case.shown), messages[1].message, 1, true)
                assert.same({}, _get_drawn(0))
            end)
        end
    end)
end)
