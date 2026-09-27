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
            "MM partly.lua",
            "AM added then changed.lua",
            "D  removed.lua",
            "",
        }, "\0")

        assert.same({
            { path = "modified.lua", status = "modified", stage = "unstaged" },
            { path = "staged.lua", status = "modified", stage = "staged" },
            { path = "added.lua", status = "added", stage = "staged" },
            { path = "deleted.lua", status = "deleted", stage = "unstaged" },
            { path = "new name.lua", status = "renamed", stage = "staged", old_path = "old name.lua" },
            { path = "dir/untracked.lua", status = "untracked", stage = "unstaged" },
            { path = "partly.lua", status = "modified", stage = "partly_staged" },
            { path = "added then changed.lua", status = "added", stage = "partly_staged" },
            { path = "removed.lua", status = "deleted", stage = "staged" },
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

describe("git.parse_changes", function()
    it("reads the first changed line and the hunk count of each file, whatever its path", function()
        local output = table.concat({
            'diff --git "a/q\\"t.lua" "b/q\\"t.lua"',
            "index d00491f..0cfbf08 100644",
            '--- "a/q\\"t.lua"',
            '+++ "b/q\\"t.lua"',
            "@@ -1 +1 @@",
            "-1",
            "+2",
            "diff --git a/x y.lua b/x y.lua",
            "index de98044..7be73ce 100644",
            "--- a/x y.lua\t",
            "+++ b/x y.lua\t",
            "@@ -2 +2 @@ local a",
            "-b",
            "+++ b/not a header.lua",
            "@@ -9,0 +10,2 @@",
            "+x",
            'diff --git "a/\\303\\244.lua" "b/\\303\\244.lua"',
            "index 7898192..6178079 100644",
            '--- "a/\\303\\244.lua"',
            '+++ "b/\\303\\244.lua"',
            "@@ -1,2 +0,0 @@",
            "-a",
            "-b",
            "diff --git a/gone.lua b/gone.lua",
            "deleted file mode 100644",
            "--- a/gone.lua",
            "+++ /dev/null",
            "@@ -1 +0,0 @@",
            "-gone",
            "diff --git a/image.png b/image.png",
            "index 1111111..2222222 100644",
            "Binary files a/image.png and b/image.png differ",
            "",
        }, "\n")

        assert.same({
            ['q"t.lua'] = { line = 1, hunks = 1 },
            ["x y.lua"] = { line = 2, hunks = 2 },
            ["ä.lua"] = { line = 1, hunks = 1 },
        }, git.parse_changes(output))
    end)

    it("returns nothing when nothing changed", function()
        assert.same({}, git.parse_changes(""))
    end)
end)
