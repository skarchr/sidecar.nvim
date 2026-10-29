--- Make sure search finds every line of the changed files, removed ones included, and shows the matches.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local diff = require("sidecar._commands.diff.runner")
local quickfix = require("sidecar._commands.search.quickfix")
local repo = require("helpers.repo")
local runner = require("sidecar._commands.search.runner")

local _ORIGINAL_NOTIFY = vim.notify
local _ORIGINAL_INPUT = vim.ui.input
local _ORIGINAL_MAX_FILE_BYTES = runner.MAX_FILE_BYTES

--- Get the change, text, and line number of every line of a path.
---
---@param lines sidecar.SearchLine[] The lines of a request.
---@param path string The path to keep.
---@return string[] # One `<change> <lnum> <text>` per line, in order.
local function _describe_lines(lines, path)
    local result = {}

    for _, line in ipairs(lines) do
        if line.path == path then
            table.insert(result, string.format("%s %d %s", line.change, line.lnum, line.text))
        end
    end

    return result
end

--- Get the text of every item in the current quickfix list.
---
---@return string[] # The item texts, in list order.
local function _get_texts()
    return vim.tbl_map(function(item)
        return item.text
    end, vim.fn.getqflist())
end

--- Use the quickfix checklist and these search settings.
---
---@param search sidecar.ConfigurationSearch? The search settings.
local function _configure(search)
    configuration.set_data({ checklist = { provider = "quickfix" }, search = search })
end

--- Search with a function provider and return the request it got.
---
---@param run string | fun() The `:Sidecar` command to run, or a function that searches.
---@param search sidecar.ConfigurationSearch? Other search settings.
---@return sidecar.SearchRequest # The request. Fails the test when the provider was not called.
local function _capture_request(run, search)
    local captured = nil
    _configure(vim.tbl_extend("force", search or {}, {
        provider = function(request)
            captured = request
        end,
    }))

    if type(run) == "string" then
        vim.cmd(run)
    else
        run()
    end

    assert.is_not_nil(captured)
    ---@cast captured -nil

    return captured
end

--- Build a search request, failing the test when it cannot be built.
---
---@param mode sidecar.SearchMode The mode.
---@return sidecar.SearchRequest # The request.
local function _request(mode)
    local request = runner.request(mode)
    assert.is_not_nil(request)
    ---@cast request -nil

    return request
end

--- Find the first line of a request with this text.
---
---@param request sidecar.SearchRequest The request.
---@param text string The text of the line.
---@return sidecar.SearchLine # The line. Fails the test when there is none.
local function _find_line(request, text)
    local found = vim.iter(request.lines()):find(function(line)
        return line.text == text
    end)
    assert.is_not_nil(found)

    return found
end

--- Get the name of a buffer, failing the test when there is no buffer.
---
---@param bufnr integer? The buffer.
---@return string # The name.
local function _buffer_name(bufnr)
    assert.is_not_nil(bufnr)
    ---@cast bufnr -nil

    return vim.api.nvim_buf_get_name(bufnr)
end

describe("search", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        _configure()
        checklist.reset()
        quickfix.reset()
        messages = repo.capture_notifications()
        root = repo.create({
            ["page.html"] = { "<html>", "<h1>Welcome</h1>", "<p>text</p>", "<div><h1>Team</h1></div>", "</html>" },
            ["list.txt"] = { "a", "b", "c" },
            ["gone.html"] = { "<h1>Legacy</h1>", "bye" },
            ["same.txt"] = { "same" },
        })
        repo.write(root, "page.html", { "<html>", "<h1>{{ title }}</h1>", "<div><h1>Team</h1></div>", "</html>" })
        repo.write(root, "list.txt", { "a", "c" })
        repo.write(root, "new.html", { "<h1>New</h1>" })
        repo.git(root, { "rm", "-q", "gone.html" })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        vim.ui.input = _ORIGINAL_INPUT
        runner.MAX_FILE_BYTES = _ORIGINAL_MAX_FILE_BYTES
        repo.remove(root)
    end)

    describe("request", function()
        it("lists every line of a changed file, with removed lines where the inline diff draws them", function()
            local request = _request("grep")

            assert.same({
                "unchanged 1 <html>",
                "removed 2 <h1>Welcome</h1>",
                "removed 2 <p>text</p>",
                "added 2 <h1>{{ title }}</h1>",
                "unchanged 3 <div><h1>Team</h1></div>",
                "unchanged 4 </html>",
            }, _describe_lines(request.lines(), "page.html"))
        end)

        it("lists the lines removed after a line below it", function()
            local request = _request("grep")

            assert.same(
                { "unchanged 1 a", "removed 1 b", "unchanged 2 c" },
                _describe_lines(request.lines(), "list.txt")
            )
        end)

        it("lists the lines of a deleted file in its scratch buffer, and of an untracked file as added", function()
            local request = _request("grep")
            local lines = request.lines()

            assert.same({ "removed 1 <h1>Legacy</h1>", "removed 2 bye" }, _describe_lines(lines, "gone.html"))
            assert.same({ "added 1 <h1>New</h1>" }, _describe_lines(lines, "new.html"))

            local deleted = _find_line(request, "bye")

            assert.is_nil(deleted.filename)
            assert.equal("sidecar://HEAD/gone.html", _buffer_name(deleted.bufnr))
        end)

        it("leaves out files that did not change", function()
            local request = _request("grep")

            assert.same({}, _describe_lines(request.lines(), "same.txt"))
        end)

        it("keeps only the kinds of lines asked for", function()
            local request = _request("grep")

            assert.same(
                { "removed 2 <h1>Welcome</h1>", "removed 2 <p>text</p>" },
                _describe_lines(request.lines({ added = false, removed = true, unchanged = false }), "page.html")
            )
        end)

        it("uses search.include by default", function()
            _configure({ include = { added = true, removed = false, unchanged = false } })
            local request = _request("grep")

            assert.same({ "added 2 <h1>{{ title }}</h1>" }, _describe_lines(request.lines(), "page.html"))
        end)

        it("only searches the removed lines of a file too large to read", function()
            runner.MAX_FILE_BYTES = 10
            local request = _request("grep")

            assert.same(
                { "removed 2 <h1>Welcome</h1>", "removed 2 <p>text</p>" },
                _describe_lines(request.lines(), "page.html")
            )
        end)

        it("lists the changed files in checklist order, a deleted one with its scratch buffer", function()
            local request = _request("files")
            local files = request.files()

            assert.same(
                { "gone.html", "list.txt", "new.html", "page.html" },
                vim.tbl_map(function(file)
                    return file.path
                end, files)
            )
            assert.equal("deleted", files[1].status)
            assert.is_nil(files[1].filename)
            assert.equal("sidecar://HEAD/gone.html", _buffer_name(files[1].bufnr))
            assert.equal(vim.fs.joinpath(root, "page.html"), files[4].filename)
            assert.equal(2, files[4].lnum)
        end)

        it("names the uncommitted changes", function()
            local request = _request("grep")

            assert.equal("Uncommitted changes", request.title)
            assert.equal(root, request.root)
        end)

        it("searches the changes since the base of a running review", function()
            local base = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
            repo.git(root, { "add", "-A" })
            repo.git(root, { "commit", "-q", "-m", "work" })

            require("sidecar").review(base)
            local request = _request("grep")

            assert.equal("Changes since " .. base:sub(1, 7), request.title)
            assert.same({ "removed 1 <h1>Legacy</h1>", "removed 2 bye" }, _describe_lines(request.lines(), "gone.html"))
        end)

        it("reports a directory outside a repository", function()
            -- Neovim's temporary directory is not in a repository. `repo.remove` changes back.
            vim.fn.chdir(vim.fs.dirname(vim.fn.tempname()))

            assert.is_nil(runner.request("grep"))
            assert.equal(vim.log.levels.ERROR, messages[1].level)
            assert.truthy(messages[1].message:find("^Sidecar search: "))
        end)
    end)

    describe("find", function()
        it("matches plain text, so markup and pattern characters match themselves", function()
            assert.equal(3, runner.find("x <h1>Title</h1>", "<h1>"))
            assert.equal(1, runner.find("a.b(c)", "a.b("))
            assert.is_nil(runner.find("axb", "a.b"))
            assert.is_nil(runner.find("abc", "%a"))
        end)

        it("ignores case unless the query has a capital letter", function()
            assert.equal(1, runner.find("<H1>", "<h1>"))
            assert.is_nil(runner.find("<h1>", "<H1>"))
            assert.equal(1, runner.find("<H1>", "<H1>"))
        end)

        it("follows search.case", function()
            _configure({ case = "ignore" })
            assert.equal(1, runner.find("<h1>", "<H1>"))

            _configure({ case = "match" })
            assert.is_nil(runner.find("<H1>", "<h1>"))
        end)
    end)

    describe("open", function()
        it("opens a removed line at the line the inline diff draws it next to, with the diff shown", function()
            local request = _request("grep")
            local removed = _find_line(request, "<p>text</p>")

            request.open(removed)

            assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(0))
            assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
            assert.is_true(diff.is_enabled(vim.api.nvim_get_current_buf()))
        end)

        it("opens a line of a deleted file in its scratch buffer", function()
            local request = _request("grep")
            local removed = _find_line(request, "bye")

            request.open(removed)

            assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(0))
            assert.same({ 2, 0 }, vim.api.nvim_win_get_cursor(0))
        end)
    end)

    describe(":Sidecar search", function()
        it("lists every changed line with the text in the quickfix list, marked by what happened to it", function()
            vim.cmd("Sidecar search grep <h1>")

            assert.same({
                "- <h1>Legacy</h1>",
                "+ <h1>New</h1>",
                "- <h1>Welcome</h1>",
                "+ <h1>{{ title }}</h1>",
                "= <div><h1>Team</h1></div>",
            }, _get_texts())
            assert.equal('Sidecar search: "<h1>"', vim.fn.getqflist({ title = 0 }).title)
            assert.equal("qf", vim.bo[vim.api.nvim_win_get_buf(vim.fn.getqflist({ winid = 0 }).winid)].filetype)
        end)

        it("points each match at its line and column", function()
            vim.cmd("Sidecar search grep h1")

            local items = vim.fn.getqflist()

            -- The deleted file's line is a real line of its scratch buffer.
            assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(items[1].bufnr))
            assert.same({ 1, 2 }, { items[1].lnum, items[1].col })
            -- A removed line of a kept file can only point at the start of the line it is drawn next to.
            assert.equal(vim.fs.joinpath(root, "page.html"), vim.api.nvim_buf_get_name(items[3].bufnr))
            assert.same({ 2, 1 }, { items[3].lnum, items[3].col })
            assert.same({ 2, 2 }, { items[4].lnum, items[4].col })
        end)

        it("replaces the previous search list instead of adding one", function()
            vim.cmd("Sidecar search grep <h1>")
            local count = vim.fn.getqflist({ nr = "$" }).nr

            vim.cmd("Sidecar search grep bye")

            assert.equal(count, vim.fn.getqflist({ nr = "$" }).nr)
            assert.same({ "- bye" }, _get_texts())
        end)

        it("lists the changed files whose path matches", function()
            vim.cmd("Sidecar search files gone")

            assert.same({ "deleted" }, _get_texts())
            assert.equal("sidecar://HEAD/gone.html", vim.api.nvim_buf_get_name(vim.fn.getqflist()[1].bufnr))
        end)

        it("keeps the text after the mode as typed", function()
            local request = _capture_request('Sidecar search grep  a  | "b" ')

            assert.equal(' a  | "b" ', request.query)
            assert.equal("grep", request.mode)
        end)

        it("starts in search.mode without a mode", function()
            local request = _capture_request("Sidecar search", { mode = "grep" })

            assert.equal("grep", request.mode)
            assert.is_nil(request.query)
        end)

        it("asks for the text when none is given", function()
            local prompt = nil

            ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
            vim.ui.input = function(options, on_confirm)
                prompt = options.prompt
                on_confirm("bye")
            end

            vim.cmd("Sidecar search grep")

            assert.equal("Grep changes: ", prompt)
            assert.same({ "- bye" }, _get_texts())
        end)

        it("shows nothing when the question is cancelled", function()
            local before = vim.fn.getqflist({ nr = "$" }).nr

            ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
            vim.ui.input = function(_, on_confirm)
                on_confirm(nil)
            end

            vim.cmd("Sidecar search files")

            assert.equal(before, vim.fn.getqflist({ nr = "$" }).nr)
            assert.same({}, messages)
        end)

        it("says so when nothing matches", function()
            vim.cmd("Sidecar search grep nowhere")

            assert.same({
                { message = 'Sidecar search: No changed lines match "nowhere".', level = vim.log.levels.INFO },
            }, messages)
        end)

        it("reports an unknown mode", function()
            vim.cmd("Sidecar search everything")

            assert.same({
                {
                    message = 'Sidecar search: Unknown mode "everything". Expected "files" or "grep".',
                    level = vim.log.levels.ERROR,
                },
            }, messages)
        end)

        it("completes the mode only", function()
            assert.same({ "grep" }, vim.fn.getcompletion("Sidecar search g", "cmdline"))
            assert.same({}, vim.fn.getcompletion("Sidecar search grep g", "cmdline"))
        end)

        it("reports a provider function that fails", function()
            _configure({
                provider = function()
                    error("broken picker")
                end,
            })

            vim.cmd("Sidecar search grep x")

            assert.equal(vim.log.levels.ERROR, messages[1].level)
            assert.truthy(messages[1].message:find("The search.provider function failed: .*broken picker"))
        end)
    end)

    describe("<Plug>(SidecarSearchWord)", function()
        it("searches the word under the cursor", function()
            vim.cmd.edit(vim.fs.joinpath(root, "list.txt"))
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            local request = _capture_request(function()
                vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarSearchWord)"), "x", false)
            end)

            assert.equal("c", request.query)
            assert.equal("grep", request.mode)
        end)

        it("searches the selected text", function()
            vim.cmd.edit(vim.fs.joinpath(root, "page.html"))
            vim.api.nvim_win_set_cursor(0, { 2, 0 })

            local request = _capture_request(function()
                vim.api.nvim_feedkeys("v3l" .. vim.keycode("<Plug>(SidecarSearchWord)"), "x", false)
            end)

            assert.equal("<h1>", request.query)
        end)

        it("reports a selection over several lines", function()
            vim.cmd.edit(vim.fs.joinpath(root, "page.html"))

            vim.api.nvim_feedkeys("Vj" .. vim.keycode("<Plug>(SidecarSearchWord)"), "x", false)

            assert.same({
                { message = "Sidecar search: Select text on one line to search for.", level = vim.log.levels.ERROR },
            }, messages)
        end)
    end)
end)
