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

describe("git.parse_name_status", function()
    it("reads added, deleted, and modified files, none of them staged", function()
        local output = table.concat({ "M", "a b.lua", "A", "new.lua", "D", "gone.lua", "T", "link", "" }, "\0")

        assert.same({
            { path = "a b.lua", status = "modified", stage = "unstaged" },
            { path = "new.lua", status = "added", stage = "unstaged" },
            { path = "gone.lua", status = "deleted", stage = "unstaged" },
            { path = "link", status = "modified", stage = "unstaged" },
        }, git.parse_name_status(output))
    end)

    it("returns nothing when nothing changed", function()
        assert.same({}, git.parse_name_status(""))
    end)
end)

describe("git with a base commit", function()
    local repo = require("helpers.repo")
    local root
    local base

    before_each(function()
        root = repo.create({ ["kept.lua"] = { "kept" }, ["changed.lua"] = { "a" }, ["gone.lua"] = { "gone" } })
        base = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
    end)

    after_each(function()
        repo.remove(root)
    end)

    it("resolves a revision to the full hash of its commit", function()
        assert.equal(base, git.resolve(root, base:sub(1, 7)))
        assert.equal(base, git.resolve(root, "HEAD"))
    end)

    it("reports a revision that is not a commit, naming it", function()
        local hash, message = git.resolve(root, "--nope")

        assert.is_nil(hash)
        assert.equal(string.format('"--nope" is not a commit in "%s".', root), message)
    end)

    it("lists committed, uncommitted, and untracked changes since the base", function()
        repo.write(root, "changed.lua", { "b" })
        repo.git(root, { "rm", "-q", "gone.lua" })
        repo.write(root, "added.lua", { "added" })
        repo.git(root, { "add", "added.lua" })
        repo.git(root, { "commit", "-q", "-am", "work" })
        repo.write(root, "kept.lua", { "edited" })
        repo.write(root, "untracked.lua", { "new" })

        local files = assert(git.changed_files(root, base))
        table.sort(files, function(left, right)
            return left.path < right.path
        end)

        assert.same({
            { path = "added.lua", status = "added", stage = "unstaged" },
            { path = "changed.lua", status = "modified", stage = "unstaged" },
            { path = "gone.lua", status = "deleted", stage = "unstaged" },
            { path = "kept.lua", status = "modified", stage = "unstaged" },
            { path = "untracked.lua", status = "untracked", stage = "unstaged" },
        }, files)
    end)

    it("reads a file as it is in the base", function()
        repo.write(root, "changed.lua", { "b" })
        repo.git(root, { "commit", "-q", "-am", "work" })

        assert.same({ "a" }, git.show_file(root, base, "changed.lua"))
        assert.same({ "b" }, git.show_file(root, "HEAD", "changed.lua"))
        assert.is_nil(git.show_file(root, base, "missing.lua"))
    end)

    it("finds the changes of each file since the base", function()
        repo.write(root, "changed.lua", { "b" })
        repo.git(root, { "commit", "-q", "-am", "work" })

        assert.same({ ["changed.lua"] = { line = 1, hunks = 1 } }, git.changes(root, base))
        assert.same({}, git.changes(root, "HEAD"))
    end)
end)

describe("git commits", function()
    local repo = require("helpers.repo")
    local root
    local remote
    local hashes

    --- Commit a change to `file.lua` and return the new hash.
    ---
    ---@param message string The commit message.
    ---@return string # The full hash.
    local function commit(message)
        repo.write(root, "file.lua", { message })
        repo.git(root, { "commit", "-q", "-am", message })

        return vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
    end

    before_each(function()
        root = repo.create({ ["file.lua"] = { "initial" } })
        repo.git(root, { "branch", "-M", "main" })
        remote = vim.fn.tempname()
        repo.git(root, { "init", "-q", "--bare", remote })
        repo.git(root, { "remote", "add", "origin", remote })
        repo.git(root, { "push", "-q", "origin", "main" })
        repo.git(root, { "remote", "set-head", "origin", "main" })
        repo.git(root, { "checkout", "-q", "-b", "feature" })
        hashes = { initial = vim.trim(repo.git(root, { "rev-parse", "HEAD" })) }
        hashes.pushed = commit("pushed")
        repo.git(root, { "push", "-q", "-u", "origin", "feature" })
        hashes.unpushed = commit("unpushed")
    end)

    after_each(function()
        repo.remove(root)
        vim.fn.delete(remote, "rf")
    end)

    it("finds the main branch through origin/HEAD", function()
        assert.equal("origin/main", git.main_branch(root))
    end)

    it("finds a local main branch without a remote", function()
        repo.git(root, { "remote", "remove", "origin" })

        assert.equal("main", git.main_branch(root))
    end)

    it("finds the merge-base of the branch and main", function()
        assert.equal(hashes.initial, git.merge_base(root, "HEAD", "origin/main"))
    end)

    it("marks each commit local, pushed, or in main", function()
        local commits = assert(git.commits(root, "HEAD", 10, "origin/main"))

        assert.same({
            {
                hash = hashes.unpushed,
                short = hashes.unpushed:sub(1, #commits[1].short),
                subject = "unpushed",
                state = "local",
            },
            {
                hash = hashes.pushed,
                short = hashes.pushed:sub(1, #commits[2].short),
                subject = "pushed",
                state = "pushed",
            },
            {
                hash = hashes.initial,
                short = hashes.initial:sub(1, #commits[3].short),
                subject = "initial",
                state = "main",
            },
        }, commits)
    end)

    it("marks every commit outside main local when the branch has no upstream", function()
        repo.git(root, { "branch", "--unset-upstream" })

        local states = vim.tbl_map(function(commit_)
            return commit_.state
        end, assert(git.commits(root, "HEAD", 10, "origin/main")))

        assert.same({ "local", "local", "main" }, states)
    end)

    it("marks the commits of another branch that HEAD branches off from", function()
        repo.git(root, { "checkout", "-q", "-b", "child" })
        local child = commit("child")

        local states = vim.tbl_map(function(commit_)
            return { commit_.hash, commit_.state }
        end, assert(git.commits(root, "HEAD", 10, "origin/main")))

        assert.same({
            { child, "local" },
            { hashes.unpushed, "other" },
            { hashes.pushed, "other" },
            { hashes.initial, "main" },
        }, states)
    end)

    it("does not count branches that contain HEAD, the upstream, or its remote copies as other branches", function()
        repo.git(root, { "branch", "copy" })
        repo.git(root, { "checkout", "-q", "-b", "ahead" })
        commit("ahead")
        repo.git(root, { "checkout", "-q", "feature" })

        local states = vim.tbl_map(function(commit_)
            return commit_.state
        end, assert(git.commits(root, "HEAD", 10, "origin/main")))

        assert.same({ "local", "pushed", "main" }, states)
    end)

    it("marks a commit in main even when the branch has not pushed it", function()
        repo.git(root, { "checkout", "-q", "main" })
        repo.write(root, "later.lua", { "later" })
        repo.git(root, { "add", "later.lua" })
        repo.git(root, { "commit", "-q", "-m", "later" })
        local later = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
        repo.git(root, { "push", "-q", "origin", "main" })
        repo.git(root, { "checkout", "-q", "feature" })
        repo.git(root, { "rebase", "-q", "origin/main" })

        local commits = assert(git.commits(root, "HEAD", 10, "origin/main"))

        assert.same({ later, "main" }, { commits[3].hash, commits[3].state })
    end)

    it("lists no more commits than asked for, starting from any revision", function()
        local commits = assert(git.commits(root, hashes.pushed, 1, "origin/main"))

        assert.same({ hashes.pushed }, { commits[1].hash })
        assert.equal(1, #commits)
    end)
end)
