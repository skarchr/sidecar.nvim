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

    it("reports skip without a review", function()
        vim.cmd("Sidecar skip")

        assert.same(
            { message = "Sidecar: No review in progress. Run :Sidecar review.", level = vim.log.levels.ERROR },
            messages[1]
        )
    end)

    it("skips to the next unreviewed file without marking the current file reviewed", function()
        require("sidecar").review()

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarSkip)"), "x", false)

        assert.equal("b.lua", _current_file(root))
        assert.same(
            { "[ ] modified", "[ ] modified" },
            vim.tbl_map(function(item)
                return item.text
            end, vim.fn.getqflist())
        )
    end)

    it("skips past reviewed files and wraps around", function()
        repo.write(root, "c.lua", { "C" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").next()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))

        vim.cmd("Sidecar skip")

        assert.equal("c.lua", _current_file(root))

        vim.cmd("Sidecar skip")

        assert.equal("a.lua", _current_file(root))
    end)

    it("says when no other file is unreviewed", function()
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        require("sidecar").next()

        require("sidecar").skip()

        assert.equal("a.lua", _current_file(root))
        assert.same(
            { message = "Sidecar: No other unreviewed files.", level = vim.log.levels.INFO },
            messages[#messages]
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

describe("review against a base commit", function()
    local root
    local base
    local messages

    --- Get the text of every checklist item, keyed by file path.
    ---
    ---@return table<string, string> # Relative path to item text.
    local function get_items()
        local items = {}

        for _, item in ipairs(vim.fn.getqflist()) do
            local name = vim.api.nvim_buf_get_name(item.bufnr)
            local path = name:gsub("^sidecar://[^/]+/", ""):gsub("^" .. vim.pesc(root) .. "/", "")
            items[path] = item.text
        end

        return items
    end

    --- Replace `vim.ui.select` with a function that records each call and answers with `answer`.
    ---
    ---@param answer fun(items: any[], call: integer): any The choice for each call.
    ---@return { items: any[], opts: table }[] # The recorded calls.
    local function stub_select(answer)
        local calls = {}

        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(items, opts, on_choice)
            table.insert(calls, { items = items, opts = opts })
            on_choice(answer(items, #calls))
        end

        return calls
    end

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix" } }
        checklist.reset()
        messages = repo.capture_notifications()
        root = repo.create({ ["a.lua"] = { "a" }, ["b.lua"] = { "b" }, ["gone.lua"] = { "gone" } })
        repo.git(root, { "branch", "-M", "main" })
        base = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
        repo.git(root, { "checkout", "-q", "-b", "feature" })
        repo.write(root, "a.lua", { "A" })
        repo.git(root, { "rm", "-q", "gone.lua" })
        repo.git(root, { "commit", "-q", "-am", "work" })
    end)

    after_each(function()
        -- Restore vim.ui.select first: a stub that picks the first item would answer Yes to the summary prompt.
        vim.ui.select = _ORIGINAL_SELECT
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        repo.remove(root)
    end)

    it("lists the committed changes since the base when nothing is uncommitted", function()
        vim.cmd("Sidecar review " .. base:sub(1, 7))

        assert.same({ ["a.lua"] = "[ ] modified", ["gone.lua"] = "[ ] deleted" }, get_items())
        assert.equal("a.lua", _current_file(root))
        assert.same({}, messages)
    end)

    it("lists a file moved since the base as renamed, without its old path as deleted", function()
        vim.fn.mkdir(vim.fs.joinpath(root, "moved"))
        repo.git(root, { "mv", "b.lua", "moved/b.lua" })
        repo.git(root, { "commit", "-q", "-m", "move" })

        require("sidecar").review(base)

        assert.same({
            ["a.lua"] = "[ ] modified",
            ["gone.lua"] = "[ ] deleted",
            ["moved/b.lua"] = "[ ] renamed from b.lua",
        }, get_items())
        assert.same({}, messages)
    end)

    it("finds renames as similar as the git config of the repository asks", function()
        repo.git(root, { "mv", "b.lua", "moved.lua" })
        repo.write(root, "moved.lua", { "b", "x", "y" })
        repo.git(root, { "commit", "-q", "-am", "move" })

        require("sidecar").review(base)

        assert.equal("[ ] added", get_items()["moved.lua"])
        require("sidecar").done()

        repo.git(root, { "config", "sidecar.renameThreshold", "30" })
        require("sidecar").review(base)

        assert.equal("[ ] renamed from b.lua", get_items()["moved.lua"])
        assert.is_nil(get_items()["b.lua"])
    end)

    it("reports a rename threshold in the git config that is not a number", function()
        repo.git(root, { "config", "sidecar.renameThreshold", "many" })

        require("sidecar").review(base)

        assert.same({
            message = 'Sidecar: git config sidecar.renameThreshold: expected an integer from 1 to 100, got "many".',
            level = vim.log.levels.ERROR,
        }, messages[1])
    end)

    it("shows no changes in a file that was only moved since the base", function()
        repo.git(root, { "mv", "b.lua", "moved.lua" })
        repo.git(root, { "commit", "-q", "-m", "move" })
        require("sidecar").review(base)

        vim.cmd.edit(vim.fs.joinpath(root, "moved.lua"))

        assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
        assert.same({}, vim.api.nvim_buf_get_extmarks(0, diff.NAMESPACE, 0, -1, {}))
        local entry = checklist.entries()[assert(checklist.find(0))]
        assert.same({ "moved.lua", 1, 1 }, { entry.path, entry.line, entry.hunks })
    end)

    it("shows the inline diff against the base, also after toggling it", function()
        require("sidecar").review(base)
        local bufnr = vim.api.nvim_get_current_buf()

        assert.is_true(diff.is_enabled(bufnr))
        assert.is_true(#vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, {}) > 0)

        vim.cmd("Sidecar diff")
        vim.cmd("Sidecar diff")

        assert.is_true(#vim.api.nvim_buf_get_extmarks(bufnr, diff.NAMESPACE, 0, -1, {}) > 0)
    end)

    it("shows deleted files with their content in the base", function()
        require("sidecar").review(base)

        local bufnr = vim.fn.bufnr("sidecar://" .. base:sub(1, 7) .. "/gone.lua")
        assert.is_not.equal(-1, bufnr)
        assert.same({ "gone" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
    end)

    it("never stages a file marked reviewed, even with stage_reviewed", function()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix", stage_reviewed = true } }
        repo.write(root, "b.lua", { "B" })
        require("sidecar").review(base)

        require("sidecar").next()

        assert.equal("", repo.git(root, { "diff", "--cached", "--name-only" }))
        assert.equal("[x] modified", get_items()["a.lua"])
        assert.equal("[ ] modified", get_items()["b.lua"])
    end)

    it("keeps the reviewed marks of each base apart", function()
        repo.write(root, "a.lua", { "AA" })
        require("sidecar").review(base)
        require("sidecar").toggle_reviewed()
        require("sidecar").done()
        stub_select(function()
            return "No"
        end)

        require("sidecar").review()
        assert.same({ ["a.lua"] = "[ ] modified" }, get_items())
        require("sidecar").done()

        require("sidecar").review(base)
        assert.equal("[x] modified", get_items()["a.lua"])
    end)

    describe("after Neovim restarts", function()
        local review = require("sidecar._commands.review.runner")

        --- Write the saved review session as if an earlier Neovim had saved it.
        ---
        ---@param text string The contents of `session.json`.
        local function write_session(text)
            vim.fn.mkdir(vim.fs.joinpath(root, ".git", "sidecar"), "p")
            repo.write(root, ".git/sidecar/session.json", { text })
        end

        it("resumes the unfinished review against its base with its reviewed marks", function()
            repo.write(root, "b.lua", { "B" })
            require("sidecar").review(base)
            require("sidecar").next()
            review.reset()

            vim.cmd("Sidecar review")

            assert.same(
                { ["a.lua"] = "[x] modified", ["b.lua"] = "[ ] modified", ["gone.lua"] = "[ ] deleted" },
                get_items()
            )
            assert.equal(base:sub(1, 7), require("sidecar").status().base)
            assert.same({
                message = string.format("Sidecar: Resumed the review since %s.", base:sub(1, 7)),
                level = vim.log.levels.INFO,
            }, messages[#messages])
        end)

        it("resumes the commit a branch name pointed at, even after the branch moved", function()
            require("sidecar").review("main")
            review.reset()
            repo.git(root, { "branch", "-f", "main", "feature" })

            require("sidecar").review()

            assert.equal(base:sub(1, 7), require("sidecar").status().base)
        end)

        it("reviews the uncommitted changes after the review ends", function()
            repo.write(root, "b.lua", { "B" })
            require("sidecar").review(base)
            stub_select(function()
                return "No"
            end)
            require("sidecar").done()
            review.reset()

            require("sidecar").review()

            assert.same({ ["b.lua"] = "[ ] modified" }, get_items())
            assert.is_nil(require("sidecar").status().base)
        end)

        it("reviews the given commit instead of the unfinished review", function()
            repo.write(root, "b.lua", { "B" })
            require("sidecar").review(base)
            review.reset()

            require("sidecar").review("HEAD")

            local head = vim.trim(repo.git(root, { "rev-parse", "--short=7", "HEAD" }))
            assert.equal(head, require("sidecar").status().base)
            review.reset()
            require("sidecar").review()
            assert.equal(head, require("sidecar").status().base)
        end)

        it("forgets the unfinished review when nothing changed since its base", function()
            require("sidecar").review(base)
            review.reset()
            repo.git(root, { "checkout", "-q", "main" })
            local calls = stub_select(function()
                return "No"
            end)

            require("sidecar").review()
            require("sidecar").review()

            assert.same({
                message = string.format("Sidecar: There are no changes since %s to review.", base:sub(1, 7)),
                level = vim.log.levels.INFO,
            }, messages[#messages])
            assert.equal(1, #calls)
            assert.equal("No uncommitted changes. Pick a commit to review against?", calls[1].opts.prompt)
        end)

        it("reviews the uncommitted changes when the base is no longer a commit", function()
            repo.write(root, "b.lua", { "B" })
            write_session('{"base":"' .. string.rep("0", 40) .. '"}')

            require("sidecar").review()

            assert.same({
                message = "Sidecar: The unfinished review compares with 0000000, which is no longer a commit. "
                    .. "Reviewing the uncommitted changes instead.",
                level = vim.log.levels.WARN,
            }, messages[1])
            assert.same({ ["b.lua"] = "[ ] modified" }, get_items())
            assert.is_nil(require("sidecar").status().base)
        end)

        it("reports a saved session whose base is not a hash", function()
            write_session('{"base":5}')

            require("sidecar").review()

            assert.same({
                {
                    message = string.format(
                        'Sidecar review: Could not read "%s": "base" must be a commit hash, got 5.',
                        vim.fs.joinpath(root, ".git", "sidecar", "session.json")
                    ),
                    level = vim.log.levels.ERROR,
                },
            }, messages)
            assert.is_nil(require("sidecar").status())
        end)
    end)

    it("reports a revision that is not a commit", function()
        vim.cmd("Sidecar review nope")

        assert.same({
            {
                message = string.format('Sidecar review: "nope" is not a commit in "%s".', root),
                level = vim.log.levels.ERROR,
            },
        }, messages)
        assert.is_nil(require("sidecar").status())
    end)

    it("says so when nothing changed since the base", function()
        require("sidecar").review("HEAD")

        local head = vim.trim(repo.git(root, { "rev-parse", "--short=7", "HEAD" }))
        assert.same({
            {
                message = string.format("Sidecar: There are no changes since %s to review.", head),
                level = vim.log.levels.INFO,
            },
        }, messages)
    end)

    it("reports the base in the status", function()
        require("sidecar").review(base)

        assert.same({ reviewed = 0, total = 2, current = false, base = base:sub(1, 7) }, require("sidecar").status())
    end)

    it("lists the newest commits in commit order with their marks, and labels the merge-base with main", function()
        local calls = stub_select(function()
            return nil
        end)

        vim.cmd("Sidecar review pick")

        local format_item = calls[1].opts.format_item
        local short = base:sub(1, #calls[1].items[2].short)
        local work = vim.trim(repo.git(root, { "rev-parse", "--short", "HEAD" }))
        assert.same({
            "○ " .. work .. " work",
            "✓ " .. short .. " (merge-base with main) initial",
        }, vim.tbl_map(format_item, calls[1].items))
        assert.same({
            { "○ ", "SidecarCommitLocal" },
            { work .. " ", "SidecarCommitLocal" },
            { "", "SidecarChecklistStatus" },
            { "work" },
        }, format_item(calls[1].items[1], true))
        assert.is_nil(require("sidecar").status())
    end)

    it("adds the merge-base last when it is older than the listed commits", function()
        local selector = require("sidecar._commands.review.selector")
        local limit = selector.LIMIT
        selector.LIMIT = 1
        local calls = stub_select(function()
            return nil
        end)

        vim.cmd("Sidecar review pick")
        selector.LIMIT = limit

        assert.same(
            { "work", "initial" },
            vim.tbl_map(function(item)
                return item.subject
            end, calls[1].items)
        )
        assert.equal("merge-base with main", calls[1].items[2].label)
    end)

    describe("with a remote main branch", function()
        local remote

        --- Get the label of the merge-base in the selector.
        ---
        ---@return string? # The label.
        local function get_merge_base_label()
            local calls = stub_select(function()
                return nil
            end)

            vim.cmd("Sidecar review pick")

            return calls[1].items[2].label
        end

        before_each(function()
            remote = vim.fn.tempname()
            repo.git(root, { "init", "-q", "--bare", remote })
            repo.git(root, { "remote", "add", "origin", remote })
            repo.git(root, { "push", "-q", "origin", "main" })
            repo.git(root, { "remote", "set-head", "origin", "main" })
        end)

        after_each(function()
            vim.fn.delete(remote, "rf")
        end)

        it("names origin/main while it is at the merge-base", function()
            assert.equal("merge-base with origin/main", get_merge_base_label())
        end)

        it("names main without the remote once origin/main has moved on", function()
            repo.git(root, { "checkout", "-q", "main" })
            repo.write(root, "b.lua", { "B" })
            repo.git(root, { "commit", "-q", "-am", "later" })
            repo.git(root, { "push", "-q", "origin", "main" })
            repo.git(root, { "checkout", "-q", "feature" })

            assert.equal("merge-base with main", get_merge_base_label())
        end)

        --- Get the mark of each commit in the selector.
        ---
        ---@return string[] # The marks, newest commit first.
        local function get_marks()
            local calls = stub_select(function()
                return nil
            end)

            vim.cmd("Sidecar review pick")

            return vim.tbl_map(function(item)
                return vim.fn.split(calls[1].opts.format_item(item))[1]
            end, calls[1].items)
        end

        it("marks local commits with an empty circle and pushed commits with a filled one", function()
            repo.git(root, { "push", "-q", "-u", "origin", "feature" })
            repo.write(root, "a.lua", { "later" })
            repo.git(root, { "commit", "-q", "-am", "later" })

            assert.same({ "○", "●", "✓" }, get_marks())
        end)

        it("marks the commits of the branch that HEAD branches off from with a diamond", function()
            repo.git(root, { "checkout", "-q", "-b", "child" })
            repo.write(root, "a.lua", { "child" })
            repo.git(root, { "commit", "-q", "-am", "child" })

            assert.same({ "○", "◆", "✓" }, get_marks())
        end)
    end)

    it("reviews the commit chosen in the selector", function()
        stub_select(function(items)
            return items[2]
        end)

        vim.cmd("Sidecar review pick")

        assert.equal(base:sub(1, 7), require("sidecar").status().base)
        assert.same({ ["a.lua"] = "[ ] modified", ["gone.lua"] = "[ ] deleted" }, get_items())
    end)

    it("offers the selector when there are no uncommitted changes", function()
        local calls = stub_select(function(items, call)
            return call == 1 and "Yes" or items[2]
        end)

        vim.cmd("Sidecar review")

        assert.equal("No uncommitted changes. Pick a commit to review against?", calls[1].opts.prompt)
        assert.equal("Review changes since", calls[2].opts.prompt)
        assert.equal(base:sub(1, 7), require("sidecar").status().base)
    end)

    it("does not open the selector when the answer is No", function()
        local calls = stub_select(function()
            return "No"
        end)

        vim.cmd("Sidecar review")

        assert.equal(1, #calls)
        assert.is_nil(require("sidecar").status())
    end)

    it("leaves out the merge-base on the main branch", function()
        repo.git(root, { "checkout", "-q", "main" })
        local calls = stub_select(function()
            return nil
        end)

        vim.cmd("Sidecar review pick")

        assert.equal(1, #calls[1].items)
        assert.is_nil(calls[1].items[1].label)
    end)
end)
