--- Make sure the review checklist lists changed files and remembers what was reviewed.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify
local _ORIGINAL_SELECT = vim.ui.select

--- Get the text of every item in the current quickfix list, keyed by file name.
---
---@param root string The repository root.
---@return table<string, string> # Relative path to item text.
local function _get_items(root)
    local items = {}

    for _, item in ipairs(vim.fn.getqflist()) do
        local name = vim.api.nvim_buf_get_name(item.bufnr)
        local path = name:gsub("^sidecar://HEAD/", ""):gsub("^" .. vim.pesc(root) .. "/", "")
        items[path] = item.text
    end

    return items
end

describe("checklist", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix" } }
        checklist.reset()
        messages = repo.capture_notifications()
        root = repo.create({
            ["modified.lua"] = { "one", "two" },
            ["deleted.lua"] = { "gone" },
            ["old.lua"] = { "moved" },
        })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        vim.ui.select = _ORIGINAL_SELECT
        repo.remove(root)
    end)

    it("lists every changed file", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        repo.write(root, "new.lua", { "new" })
        vim.fn.delete(vim.fs.joinpath(root, "deleted.lua"))
        repo.git(root, { "mv", "old.lua", "renamed.lua" })

        require("sidecar").review()

        assert.same({
            ["deleted.lua"] = "[ ] deleted",
            ["modified.lua"] = "[ ] modified",
            ["new.lua"] = "[ ] untracked",
            ["renamed.lua"] = "[ ] renamed from old.lua",
        }, _get_items(root))
        assert.equal("Sidecar review", vim.fn.getqflist({ title = 0 }).title)
    end)

    it("lists a symlink without reading the file it points to", function()
        -- Reading through this link would never finish.
        assert(vim.uv.fs_symlink("/dev/zero", vim.fs.joinpath(root, "zero")))

        require("sidecar").review()

        assert.equal("[ ] untracked", _get_items(root)["zero"])
    end)

    it("shows deleted files in a read-only buffer with their HEAD content", function()
        vim.fn.delete(vim.fs.joinpath(root, "deleted.lua"))

        require("sidecar").review()

        local bufnr = vim.fn.getqflist()[1].bufnr
        assert.equal("sidecar://HEAD/deleted.lua", vim.api.nvim_buf_get_name(bufnr))
        assert.same({ "gone" }, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
        assert.is_false(vim.bo[bufnr].modifiable)
    end)

    it("shows each deleted file's own content when one name starts with another", function()
        repo.write(root, "deleted.lua.bak", { "backup" })
        repo.git(root, { "add", "deleted.lua.bak" })
        repo.git(root, { "commit", "-q", "-m", "backup" })
        vim.fn.delete(vim.fs.joinpath(root, "deleted.lua.bak"))
        require("sidecar").review()
        vim.fn.delete(vim.fs.joinpath(root, "deleted.lua"))

        require("sidecar").review()

        local contents = {}

        for _, item in ipairs(vim.fn.getqflist()) do
            local name = vim.api.nvim_buf_get_name(item.bufnr)
            contents[name] = vim.api.nvim_buf_get_lines(item.bufnr, 0, -1, false)
        end

        assert.same({
            ["sidecar://HEAD/deleted.lua"] = { "gone" },
            ["sidecar://HEAD/deleted.lua.bak"] = { "backup" },
        }, contents)
    end)

    it("does not show the checklist when nothing changed", function()
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.ui.select = function(_, _, on_choice)
            on_choice("No")
        end

        require("sidecar").review()

        for _, window in ipairs(vim.api.nvim_list_wins()) do
            assert.are_not.equal("quickfix", vim.bo[vim.api.nvim_win_get_buf(window)].buftype)
        end
    end)

    it("toggles the reviewed mark of the current file and saves it", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "modified.lua"))

        vim.cmd("Sidecar toggle")

        assert.equal("[x] modified", _get_items(root)["modified.lua"])

        local saved = vim.json.decode(table.concat(vim.fn.readfile(root .. "/.git/sidecar/reviewed.json"), "\n"))
        assert.is_string(saved["modified.lua"])

        vim.cmd("Sidecar toggle")

        assert.equal("[ ] modified", _get_items(root)["modified.lua"])
    end)

    it("toggles the entry under the cursor in the quickfix window", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        repo.write(root, "new.lua", { "new" })
        require("sidecar").review()
        vim.cmd.copen()
        assert.equal("quickfix", vim.bo.buftype)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })

        vim.api.nvim_feedkeys(vim.keycode("<Plug>(SidecarToggleReviewed)"), "x", false)

        assert.equal("[ ] modified", _get_items(root)["modified.lua"])
        assert.equal("[x] untracked", _get_items(root)["new.lua"])
    end)

    it("clears the reviewed mark when the file changes again", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "modified.lua"))
        vim.cmd("Sidecar toggle")

        repo.write(root, "modified.lua", { "one", "TWO", "three" })
        require("sidecar").review()

        assert.equal("[ ] modified", _get_items(root)["modified.lua"])
    end)

    it("reports files that are not in the checklist", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "old.lua"))

        vim.cmd("Sidecar toggle")

        assert.equal(vim.log.levels.ERROR, messages[#messages].level)
        assert.matches("is not in the review checklist", messages[#messages].message)
    end)

    it("reports toggling before a review started", function()
        vim.cmd("Sidecar toggle")

        assert.same({
            message = "Sidecar: There is no review checklist. Run :Sidecar review.",
            level = vim.log.levels.ERROR,
        }, messages[1])
    end)
end)

describe("checklist with stage_reviewed", function()
    local root
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = { checklist = { provider = "quickfix", stage_reviewed = true } }
        checklist.reset()
        messages = repo.capture_notifications()
        root = repo.create({
            ["modified.lua"] = { "one", "two" },
            ["deleted.lua"] = { "gone" },
            ["old.lua"] = { "moved" },
        })
    end)

    after_each(function()
        pcall(require("sidecar").done)
        vim.notify = _ORIGINAL_NOTIFY
        vim.g.sidecar_configuration = nil
        repo.remove(root)
    end)

    --- Toggle the reviewed mark of the quickfix item of a file.
    ---
    ---@param path string The file path relative to the repository root.
    local function toggle(path)
        for line, item in ipairs(vim.fn.getqflist()) do
            if vim.tbl_get(item, "user_data", "sidecar", "path") == path then
                vim.cmd.copen()
                vim.api.nvim_win_set_cursor(0, { line, 0 })
                vim.cmd("Sidecar toggle")

                return
            end
        end

        error(string.format('"%s" is not in the checklist.', path))
    end

    it("stages a file when it is marked reviewed and unstages it when the mark is cleared", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        repo.write(root, "new.lua", { "new" })
        vim.fn.delete(vim.fs.joinpath(root, "deleted.lua"))
        require("sidecar").review()

        toggle("modified.lua")
        toggle("new.lua")
        toggle("deleted.lua")

        assert.equal("D  deleted.lua\nM  modified.lua\nA  new.lua\n", repo.git(root, { "status", "--porcelain" }))
        assert.same({
            ["deleted.lua"] = "[x] deleted",
            ["modified.lua"] = "[x] modified",
            ["new.lua"] = "[x] added",
        }, _get_items(root))
        assert.equal(0, vim.fn.filereadable(root .. "/.git/sidecar/reviewed.json"))

        toggle("modified.lua")
        toggle("new.lua")
        toggle("deleted.lua")

        assert.equal(" D deleted.lua\n M modified.lua\n?? new.lua\n", repo.git(root, { "status", "--porcelain" }))
        assert.same({
            ["deleted.lua"] = "[ ] deleted",
            ["modified.lua"] = "[ ] modified",
            ["new.lua"] = "[ ] untracked",
        }, _get_items(root))
        assert.same({}, messages)
    end)

    it("unstages both paths of a renamed file", function()
        repo.git(root, { "mv", "old.lua", "renamed.lua" })
        require("sidecar").review()
        assert.equal("[x] renamed from old.lua", _get_items(root)["renamed.lua"])

        toggle("renamed.lua")

        assert.equal(" D old.lua\n?? renamed.lua\n", repo.git(root, { "status", "--porcelain" }))
        assert.same({ ["old.lua"] = "[ ] deleted", ["renamed.lua"] = "[ ] untracked" }, _get_items(root))
    end)

    it("stages the current file on :Sidecar next", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        repo.write(root, "new.lua", { "new" })
        require("sidecar").review()
        vim.cmd.edit(vim.fs.joinpath(root, "modified.lua"))

        vim.cmd("Sidecar next")

        assert.equal("M  modified.lua\n?? new.lua\n", repo.git(root, { "status", "--porcelain" }))
        assert.equal(vim.fs.joinpath(root, "new.lua"), vim.api.nvim_buf_get_name(0))
    end)

    it("marks a file reviewed only when all its changes are staged", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        repo.git(root, { "add", "modified.lua" })
        require("sidecar").review()
        assert.equal("[x] modified", _get_items(root)["modified.lua"])

        repo.write(root, "modified.lua", { "one", "TWO", "three" })
        checklist.refresh()

        assert.equal("[ ] modified", _get_items(root)["modified.lua"])
    end)

    it("reloads the checklist when files are staged outside of sidecar", function()
        repo.write(root, "modified.lua", { "one", "TWO" })
        require("sidecar").review()
        assert.equal("[ ] modified", _get_items(root)["modified.lua"])

        repo.git(root, { "add", "modified.lua" })

        assert.is_true(vim.wait(5000, function()
            return _get_items(root)["modified.lua"] == "[x] modified"
        end, 20))
    end)
end)
