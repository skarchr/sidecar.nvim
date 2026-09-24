--- Make sure `git status` output is parsed into the right file statuses.

local git = require("sidecar._core.git")

describe("git.parse_status", function()
    it("reads every kind of change", function()
        local output = table.concat({
            " M modified.lua",
            "M  staged.lua",
            "A  added.lua",
            " D deleted.lua",
            "R  new name.lua",
            "old name.lua",
            "?? dir/untracked.lua",
            "",
        }, "\0")

        assert.same({
            { path = "modified.lua", status = "modified" },
            { path = "staged.lua", status = "modified" },
            { path = "added.lua", status = "added" },
            { path = "deleted.lua", status = "deleted" },
            { path = "new name.lua", status = "renamed", old_path = "old name.lua" },
            { path = "dir/untracked.lua", status = "untracked" },
        }, git.parse_status(output))
    end)

    it("returns nothing for a clean repository", function()
        assert.same({}, git.parse_status(""))
    end)
end)

describe("git.split_lines", function()
    it("drops the final newline", function()
        assert.same({ "a", "b" }, git.split_lines("a\nb\n"))
    end)

    it("keeps empty lines in the middle", function()
        assert.same({ "a", "", "b" }, git.split_lines("a\n\nb"))
    end)
end)
