--- Make sure a review session steps through unreviewed files with their diffs shown.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify
local _ORIGINAL_SELECT = vim.ui.select

--- Get the current file relative to the repository root.
---
---@param root string The repository root.
---@return string # The relative path.
local function _current_file(root)
    return (vim.api.nvim_buf_get_name(0):gsub("^" .. vim.pesc(root) .. "/", ""))
end

describe("review session", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix" } }
        checklist.reset()
        messages = repo.capture_notifications()
        root = repo.create({ ["a.lua"] = { "a" }, ["b.lua"] = { "b" }, ["c.lua"] = { "c" } })
        repo.write(root, "a.lua", { "A" })
        repo.write(root, "b.lua", { "B" })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        vim.ui.select = _ORIGINAL_SELECT
        repo.remove(root)
    end)

    it("reports next without a review", function()
        vim.cmd("Sidecar next")

        assert.same(
            { message = "Sidecar: No review in progress. Run :Sidecar review.", level = vim.log.levels.ERROR },
            messages[1]
        )
    end)

    it("opens and focuses the first file with its diff shown", function()
        vim.cmd("Sidecar review")

        assert.equal("a.lua", _current_file(root))
        assert.equal("", vim.bo.buftype)
        assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
    end)

    it("puts the cursor on the first change of the file it opens and scrolls to it", function()
        local lines = {}

        for number = 1, 100 do
            table.insert(lines, tostring(number))
        end

        repo.write(root, "c.lua", lines)
        repo.git(root, { "commit", "-q", "-m", "long", "c.lua" })
        lines[80] = "eighty"
        lines[90] = "ninety"
        repo.write(root, "c.lua", lines)
        require("sidecar").review()

        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").next()

        assert.equal("c.lua", _current_file(root))
        assert.same({ 80, 0 }, vim.api.nvim_win_get_cursor(0))
        assert.is_true(vim.fn.line("w0") <= 80 and 80 <= vim.fn.line("w$"))
        assert.equal(80, vim.fn.getqflist()[3].lnum)
    end)

    it("marks the current file reviewed and moves to the next unreviewed file", function()
        require("sidecar").review()

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarNext)"), "x", false)

        assert.equal("b.lua", _current_file(root))
        assert.same(
            { "[x] modified", "[ ] modified" },
            vim.tbl_map(function(item)
                return item.text
            end, vim.fn.getqflist())
        )
    end)

    it("says when every file is reviewed", function()
        require("sidecar").review()
        require("sidecar").next()

        require("sidecar").next()

        assert.same(
            { message = "Sidecar: All 2 files are reviewed.", level = vim.log.levels.INFO },
            messages[#messages]
        )
    end)

    it("wraps around to unreviewed files earlier in the list", function()
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))

        require("sidecar").next()

        assert.equal("a.lua", _current_file(root))
        assert.same(
            { "[ ] modified", "[x] modified" },
            vim.tbl_map(function(item)
                return item.text
            end, vim.fn.getqflist())
        )
    end)

    it("goes to the previous file, reviewed or not", function()
        require("sidecar").review()
        require("sidecar").next()

        vim.cmd("Sidecar prev")

        assert.equal("a.lua", _current_file(root))
    end)

    it("reports checklist without a review", function()
        vim.cmd("Sidecar checklist")

        assert.same(
            { message = "Sidecar: No review in progress. Run :Sidecar review.", level = vim.log.levels.ERROR },
            messages[1]
        )
    end)

    it("shows the checklist again after it was closed and replaced", function()
        require("sidecar").review()
        vim.cmd.cclose()
        vim.fn.setqflist({}, " ", { title = "Other", items = { { filename = "x.lua", lnum = 1, text = "x" } } })

        vim.cmd("Sidecar checklist")

        assert.equal(checklist.list_id(), vim.fn.getqflist({ id = 0 }).id)
        assert.is_true(vim.fn.getqflist({ winid = 0 }).winid ~= 0)
    end)

    it("shows the checklist again from the <Plug> mapping", function()
        require("sidecar").review()
        vim.cmd.cclose()

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarChecklist)"), "x", false)

        assert.is_true(vim.fn.getqflist({ winid = 0 }).winid ~= 0)
        assert.equal("Sidecar review", vim.fn.getqflist({ title = 0 }).title)
    end)

    it("hides every diff when the review ends", function()
        require("sidecar").review()
        require("sidecar").next()
        local bufnr = vim.api.nvim_get_current_buf()

        vim.cmd("Sidecar done")

        assert.is_false(diff.is_enabled(bufnr))
        assert.same({}, vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, {}))
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        assert.is_false(diff.is_enabled(vim.api.nvim_get_current_buf()))
    end)

    it("offers to write the review summary after the review ends", function()
        local question = nil
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(items, options, on_choice)
            assert.same({ "Yes", "No" }, items)
            question = options.prompt
            on_choice("Yes", 1)
        end
        require("sidecar").review()

        require("sidecar").done()

        assert.equal("Write a review summary?", question)
        assert.is_nil(require("sidecar").status())
        assert.matches("^sidecar://comment/", vim.api.nvim_buf_get_name(0))
        vim.cmd.stopinsert()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Done." })
        vim.cmd.write()
        require("sidecar").review()

        require("sidecar").done()

        assert.equal("Edit the review summary?", question)
        assert.same({ "Done." }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    end)

    it("does not open the summary editor when the answer is No", function()
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("No", 2)
        end
        require("sidecar").review()

        require("sidecar").done()

        assert.is_nil(vim.api.nvim_buf_get_name(0):match("^sidecar://comment/"))
    end)

    it("does not offer the summary when summary_prompt is never", function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix" }, comment = { summary_prompt = "never" } }
        local asked = false
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function()
            asked = true
        end
        require("sidecar").review()

        require("sidecar").done()

        assert.is_false(asked)
        assert.is_nil(require("sidecar").status())
    end)

    describe("status", function()
        it("is nil when no review is running", function()
            assert.is_nil(require("sidecar").status())
        end)

        it("counts the reviewed files while a review runs", function()
            require("sidecar").review()

            assert.same({ reviewed = 0, total = 2, current = false }, require("sidecar").status())
        end)

        it("reports the reviewed mark of the current file or of a given buffer", function()
            require("sidecar").review()
            local first = vim.api.nvim_get_current_buf()

            assert.same({ reviewed = 0, total = 2, current = false }, require("sidecar").status())

            require("sidecar").toggle_reviewed()

            assert.same({ reviewed = 1, total = 2, current = true }, require("sidecar").status())

            vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))

            assert.is_false(require("sidecar").status().current)
            assert.is_true(require("sidecar").status(first).current)
        end)

        it("is nil again after the review ends", function()
            require("sidecar").review()

            require("sidecar").done()

            assert.is_nil(require("sidecar").status())
        end)
    end)
end)
