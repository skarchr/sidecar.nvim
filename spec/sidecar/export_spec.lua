--- Make sure comments are exported as text an AI agent can act on.

local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

--- Write a comment through the public API.
---
---@param range sidecar.CommentRange The commented code.
---@param lines string[] The comment text.
---@param severity sidecar.CommentSeverity? The severity of the comment.
local function _add_comment(range, lines, severity)
    require("sidecar").comment(range, severity)
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd.write()
end

--- Write the review summary through the public API.
---
---@param lines string[] The summary text.
local function _add_summary(lines)
    require("sidecar").summary()
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd.write()
end

describe("export", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { export = { register = "a" } }
        messages = repo.capture_notifications()
        root = repo.create({
            ["b.lua"] = { "local x = 1", "local y = 2", "return x + y" },
            ["a.lua"] = { "return 1" },
        })
        vim.fn.setreg("a", "")
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        vim.g.sidecar_configuration = nil
        repo.remove(root)
    end)

    it("copies numbered, self-contained comments sorted by file and line", function()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        _add_comment({ first_line = 3, last_line = 3, column = 1 }, { "Missing nil check." })
        _add_comment({ first_line = 1, last_line = 2, column = 7 }, { "Rename these.", "", "They are unclear." })
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })

        vim.cmd("Sidecar export")

        local expected = {
            "Notes on things to improve:",
            "",
            "1. a.lua:1",
            "   Why 1?",
            "2. b.lua:1-2 (col 7)",
            "   Rename these.",
            "",
            "   They are unclear.",
            "3. b.lua:3",
            "   Missing nil check.",
        }
        assert.equal(table.concat(expected, "\n") .. "\n", vim.fn.getreg("a"))
        assert.same(expected, vim.fn.readfile(root .. "/.git/sidecar/review.md"))
        assert.equal(vim.log.levels.INFO, messages[#messages].level)
        assert.matches("Exported 3 comments from 2 files as notes to register a", messages[#messages].message)
    end)

    it("uses the review header while a review session is running", function()
        repo.write(root, "a.lua", { "return 2" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 2?" })

        vim.cmd("Sidecar export")

        assert.equal("Please address these review comments:", vim.split(vim.fn.getreg("a"), "\n")[1])
        assert.matches("as review to register a", messages[#messages].message)
    end)

    it("uses the lens given as an argument", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })

        vim.cmd("Sidecar export review")
        assert.equal("Please address these review comments:", vim.split(vim.fn.getreg("a"), "\n")[1])

        require("sidecar").export("notes")
        assert.equal("Notes on things to improve:", vim.split(vim.fn.getreg("a"), "\n")[1])
    end)

    it("uses the headers from the configuration", function()
        require("sidecar").setup({ export = { register = "a", header = { review = "Fix:", notes = "Later:" } } })
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })

        require("sidecar").export()
        assert.equal("Later:", vim.split(vim.fn.getreg("a"), "\n")[1])

        require("sidecar").export("review")
        assert.equal("Fix:", vim.split(vim.fn.getreg("a"), "\n")[1])
    end)

    it("puts the summary first and uses the review header after the review ended", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })
        _add_summary({ "Looks good.", "", "One question." })

        vim.cmd("Sidecar export")

        local expected = {
            "Looks good.",
            "",
            "One question.",
            "",
            "Please address these review comments:",
            "",
            "1. a.lua:1",
            "   Why 1?",
        }
        assert.equal(table.concat(expected, "\n") .. "\n", vim.fn.getreg("a"))
        assert.matches("Exported 1 comments from 1 files with a summary as review", messages[#messages].message)
    end)

    it("exports a summary without comments and without a header", function()
        _add_summary({ "Ship it." })

        require("sidecar").export("notes")

        assert.equal("Ship it.\n", vim.fn.getreg("a"))
        assert.same({ "Ship it." }, vim.fn.readfile(root .. "/.git/sidecar/review.md"))
    end)

    it("warns when there is neither a summary nor a comment", function()
        require("sidecar").export()

        assert.same(
            { message = "Sidecar: There are no comments to export.", level = vim.log.levels.WARN },
            messages[#messages]
        )
    end)

    it("asks for the summary before a review export when summary_prompt is export", function()
        vim.g.sidecar_configuration = { export = { register = "a" }, comment = { summary_prompt = "export" } }
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })

        require("sidecar").export("review")

        assert.equal("", vim.fn.getreg("a"))
        assert.equal("editor", vim.api.nvim_win_get_config(0).relative)
        vim.cmd.stopinsert()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Overall fine." })
        vim.cmd.write()

        assert.equal("Overall fine.", vim.split(vim.fn.getreg("a"), "\n")[1])

        require("sidecar").export("review")
        vim.api.nvim_feedkeys("q", "x", false)

        assert.equal("Overall fine.", vim.split(vim.fn.getreg("a"), "\n")[1])
        assert.equal(2, #vim.tbl_filter(function(message)
            return message.message:match("^Sidecar: Exported") ~= nil
        end, messages))
    end)

    it("exports notes right away when summary_prompt is export", function()
        vim.g.sidecar_configuration = { export = { register = "a" }, comment = { summary_prompt = "export" } }
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })

        require("sidecar").export()

        assert.equal("Notes on things to improve:", vim.split(vim.fn.getreg("a"), "\n")[1])
    end)

    it("reports an unknown lens", function()
        vim.cmd("Sidecar export draft")
        require("sidecar").export("draft")

        assert.same({
            { message = 'Sidecar export: Unknown argument "draft".', level = vim.log.levels.ERROR },
            {
                message = 'Sidecar export: Unknown lens "draft". Expected "review" or "notes".',
                level = vim.log.levels.ERROR,
            },
        }, messages)
    end)

    it("adds the commented code when include_snippet is on", function()
        require("sidecar").setup({ export = { register = "a", include_snippet = true, header = { notes = "Fix:" } } })
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        _add_comment({ first_line = 1, last_line = 2, column = 1 }, { "Rename." })

        require("sidecar").export()

        assert.same({
            "Fix:",
            "",
            "1. b.lua:1-2",
            "   Rename.",
            "   ```lua",
            "   local x = 1",
            "   local y = 2",
            "   ```",
            "",
        }, vim.split(vim.fn.getreg("a"), "\n"))
    end)

    it("does not export code from files outside the repository", function()
        require("sidecar").setup({ export = { register = "a", include_snippet = true } })
        local outside = root .. "-outside.txt"
        assert(vim.fn.writefile({ "secret" }, outside) == 0, "Could not write " .. outside)

        finally(function()
            vim.fn.delete(outside)
        end)

        local comment = {
            id = 1,
            path = "../" .. vim.fs.basename(outside),
            start_line = 1,
            end_line = 1,
            col = 1,
            body = "Look.",
            anchor_text = "secret",
        }
        repo.write(root, ".git/sidecar/comments.json", { vim.json.encode({ next_id = 2, comments = { comment } }) })

        require("sidecar").export()

        assert.equal("", vim.fn.getreg("a"))
        assert.equal(1, #messages)
        assert.equal(vim.log.levels.ERROR, messages[1].level)
        assert.matches('"path" = "../', messages[1].message, 1, true)
        assert.equal(0, vim.fn.filereadable(root .. "/.git/sidecar/review.md"))
    end)

    it("does not export code that a symlink in the repository points to outside it", function()
        require("sidecar").setup({ export = { register = "a", include_snippet = true } })
        local outside = root .. "-outside.txt"
        assert(vim.fn.writefile({ "secret" }, outside) == 0, "Could not write " .. outside)

        finally(function()
            vim.fn.delete(outside)
        end)

        assert(vim.uv.fs_symlink(outside, vim.fs.joinpath(root, "key")))
        local comment =
            { id = 1, path = "key", start_line = 1, end_line = 1, col = 1, body = "Look.", anchor_text = "secret" }
        repo.write(root, ".git/sidecar/comments.json", { vim.json.encode({ next_id = 2, comments = { comment } }) })

        require("sidecar").export()

        local exported = vim.fn.getreg("a")
        assert.matches("1. key:1", exported, 1, true)
        assert.is_nil(exported:find("secret", 1, true))
    end)

    it("exports code through a symlink that stays inside the repository", function()
        require("sidecar").setup({ export = { register = "a", include_snippet = true } })
        assert(vim.uv.fs_symlink("a.lua", vim.fs.joinpath(root, "alias.lua")))
        local comment = {
            id = 1,
            path = "alias.lua",
            start_line = 1,
            end_line = 1,
            col = 1,
            body = "Why?",
            anchor_text = "return 1",
        }
        repo.write(root, ".git/sidecar/comments.json", { vim.json.encode({ next_id = 2, comments = { comment } }) })

        require("sidecar").export()

        assert.matches("   return 1\n", vim.fn.getreg("a"), 1, true)
    end)

    it("replaces a symlink at review.md instead of writing to the file it points to", function()
        local outside = root .. "-outside.txt"
        assert(vim.fn.writefile({ "keep" }, outside) == 0, "Could not write " .. outside)

        finally(function()
            vim.fn.delete(outside)
        end)

        vim.fn.mkdir(root .. "/.git/sidecar", "p")
        assert(vim.uv.fs_symlink(outside, root .. "/.git/sidecar/review.md"))
        _add_summary({ "Ship it." })

        require("sidecar").export()

        assert.same({ "keep" }, vim.fn.readfile(outside))
        assert.equal("file", vim.uv.fs_lstat(root .. "/.git/sidecar/review.md").type)
        assert.same({ "Ship it." }, vim.fn.readfile(root .. "/.git/sidecar/review.md"))
    end)

    it("does not write through a storage directory that is a symlink", function()
        local outside = vim.fn.tempname()
        vim.fn.mkdir(outside, "p")

        finally(function()
            vim.fn.delete(outside, "rf")
        end)

        assert(vim.uv.fs_symlink(outside, root .. "/.git/sidecar"))
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        require("sidecar").comment({ first_line = 1, last_line = 1, column = 1 })
        vim.cmd.stopinsert()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Why 1?" })
        vim.cmd.write()

        assert.same({}, vim.fn.readdir(outside))
        assert.equal(vim.log.levels.ERROR, messages[#messages].level)
        assert.matches('sidecar": it is a link, not a directory.', messages[#messages].message, 1, true)
    end)

    it("exports the code of the commented file, not of an open file whose name looks alike", function()
        require("sidecar").setup({ export = { register = "a", include_snippet = true } })
        repo.write(root, "a[1].lua", { "return 'a[1]'" })
        repo.write(root, "a1.lua", { "return 'a1'" })
        vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(root, "a1.lua")))
        local comment = {
            id = 1,
            path = "a[1].lua",
            start_line = 1,
            end_line = 1,
            col = 1,
            body = "Why?",
            anchor_text = "return 'a[1]'",
        }
        repo.write(root, ".git/sidecar/comments.json", { vim.json.encode({ next_id = 2, comments = { comment } }) })

        require("sidecar").export()

        assert.matches("   return 'a[1]'\n", vim.fn.getreg("a"), 1, true)
    end)

    it("flags comments whose code changed", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Why 1?" })
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "return 2" })

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarExport)"), "x", false)

        assert.equal("1. a.lua:1 [stale: code moved]", vim.split(vim.fn.getreg("a"), "\n")[3])
    end)

    it("names the severity of major and minor comments", function()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Crashes." }, "major")
        _add_comment({ first_line = 2, last_line = 2, column = 1 }, { "Slow." }, "minor")
        _add_comment({ first_line = 3, last_line = 3, column = 1 }, { "Style." })
        vim.api.nvim_buf_set_text(0, 0, 10, 0, 11, { "10" })

        require("sidecar").export("notes")

        assert.same({
            "Notes on things to improve:",
            "",
            "1. b.lua:1 [major] [stale: code moved]",
            "   Crashes.",
            "2. b.lua:2 [minor]",
            "   Slow.",
            "3. b.lua:3",
            "   Style.",
            "",
        }, vim.split(vim.fn.getreg("a"), "\n"))
    end)

    it("leaves private comments out", function()
        vim.cmd.edit(vim.fs.joinpath(root, "b.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Ask Kim about this." }, "private")
        _add_comment({ first_line = 2, last_line = 2, column = 1 }, { "Slow." }, "minor")
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Remember to benchmark." }, "private")

        require("sidecar").export("notes")

        local expected = { "Notes on things to improve:", "", "1. b.lua:2 [minor]", "   Slow." }
        assert.equal(table.concat(expected, "\n") .. "\n", vim.fn.getreg("a"))
        assert.same(expected, vim.fn.readfile(root .. "/.git/sidecar/review.md"))
        assert.matches("Exported 1 comments from 1 files as notes", messages[#messages].message)
    end)

    it("exports only the summary when every comment is private", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Remember to benchmark." }, "private")
        _add_summary({ "Ship it." })

        require("sidecar").export("review")

        assert.equal("Ship it.\n", vim.fn.getreg("a"))
    end)

    it("warns when every comment is private and there is no summary", function()
        vim.cmd.edit(vim.fs.joinpath(root, "a.lua"))
        _add_comment({ first_line = 1, last_line = 1, column = 1 }, { "Remember to benchmark." }, "private")

        require("sidecar").export()

        assert.same(
            { message = "Sidecar: There are no comments to export.", level = vim.log.levels.WARN },
            messages[#messages]
        )
        assert.equal("", vim.fn.getreg("a"))
    end)

    it("warns when there is nothing to export", function()
        require("sidecar").export()

        assert.same({ message = "Sidecar: There are no comments to export.", level = vim.log.levels.WARN }, messages[1])
        assert.equal("", vim.fn.getreg("a"))
    end)
end)

describe("export open", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { export = { register = "a" } }
        messages = repo.capture_notifications()
        root = repo.create({ ["a.lua"] = { "return 1" } })
    end)

    after_each(function()
        vim.notify = _ORIGINAL_NOTIFY
        vim.g.sidecar_configuration = nil
        repo.remove(root)
    end)

    it("opens the last export in the current window", function()
        _add_summary({ "Ship it." })
        require("sidecar").export()
        local window = vim.api.nvim_get_current_win()

        vim.cmd("Sidecar export open")

        assert.equal(window, vim.api.nvim_get_current_win())
        assert.equal(root .. "/.git/sidecar/review.md", vim.api.nvim_buf_get_name(0))
        assert.same({ "Ship it." }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    end)

    it("saves edits to the export file", function()
        _add_summary({ "Ship it." })
        require("sidecar").export()

        require("sidecar").open_export()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { "Ship it now." })
        vim.cmd.write()

        assert.same({ "Ship it now." }, vim.fn.readfile(root .. "/.git/sidecar/review.md"))
    end)

    it("opens the export from the <Plug> mapping", function()
        _add_summary({ "Ship it." })
        require("sidecar").export()

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarExportOpen)"), "x", false)

        assert.equal(root .. "/.git/sidecar/review.md", vim.api.nvim_buf_get_name(0))
    end)

    it("opens the export even when comments.json is invalid", function()
        repo.write(root, ".git/sidecar/review.md", { "Old export." })
        repo.write(root, ".git/sidecar/comments.json", { "not json" })

        require("sidecar").open_export()

        assert.same({ "Old export." }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
        assert.same({}, messages)
    end)

    it("warns when nothing was exported yet", function()
        local bufnr = vim.api.nvim_get_current_buf()

        require("sidecar").open_export()

        assert.equal(bufnr, vim.api.nvim_get_current_buf())
        assert.same({
            {
                message = string.format(
                    'Sidecar: There is no export in "%s/.git/sidecar/review.md" yet. Run :Sidecar export first.',
                    root
                ),
                level = vim.log.levels.WARN,
            },
        }, messages)
    end)

    it("does not open a symlink at review.md", function()
        local outside = root .. "-outside.txt"
        assert(vim.fn.writefile({ "keep" }, outside) == 0, "Could not write " .. outside)

        finally(function()
            vim.fn.delete(outside)
        end)

        vim.fn.mkdir(root .. "/.git/sidecar", "p")
        assert(vim.uv.fs_symlink(outside, root .. "/.git/sidecar/review.md"))
        local bufnr = vim.api.nvim_get_current_buf()

        require("sidecar").open_export()

        assert.equal(bufnr, vim.api.nvim_get_current_buf())
        assert.equal(1, #messages)
        assert.equal(vim.log.levels.ERROR, messages[1].level)
        assert.matches('review.md": it is a link, not a file.', messages[1].message, 1, true)
    end)

    it("reports an error outside a git repository", function()
        local outside = vim.fn.tempname()
        vim.fn.mkdir(outside, "p")
        vim.fn.chdir(outside)

        finally(function()
            vim.fn.chdir(root)
            vim.fn.delete(outside, "rf")
        end)

        require("sidecar").open_export()

        assert.equal(1, #messages)
        assert.equal(vim.log.levels.ERROR, messages[1].level)
    end)
end)
