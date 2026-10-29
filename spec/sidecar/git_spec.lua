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

describe("git.parse_changed_lines", function()
    it("numbers removed lines by the line the inline diff draws them next to", function()
        local output = table.concat({
            "diff --git a/a.lua b/a.lua",
            "index d00491f..0cfbf08 100644",
            "--- a/a.lua",
            "+++ b/a.lua",
            "@@ -2 +2,2 @@ local a",
            "-old",
            "+new",
            "+more",
            "@@ -6,2 +6,0 @@",
            "--- a comment",
            "-x",
            "@@ -1 +0,0 @@",
            "-top",
            "@@ -9,0 +8 @@",
            "+++ not a header",
            "\\ No newline at end of file",
            "",
        }, "\n")

        assert.same({
            { path = "a.lua", side = "removed", text = "old", lnum = 2, old_lnum = 2, below = false },
            { path = "a.lua", side = "added", text = "new", lnum = 2 },
            { path = "a.lua", side = "added", text = "more", lnum = 3 },
            { path = "a.lua", side = "removed", text = "-- a comment", lnum = 6, old_lnum = 6, below = true },
            { path = "a.lua", side = "removed", text = "x", lnum = 6, old_lnum = 7, below = true },
            { path = "a.lua", side = "removed", text = "top", lnum = 1, old_lnum = 1, below = false },
            { path = "a.lua", side = "added", text = "++ not a header", lnum = 8 },
        }, git.parse_changed_lines(output))
    end)

    it("keeps the old line numbers of a deleted file and reads quoted paths", function()
        local output = table.concat({
            'diff --git "a/\\303\\244 b.lua" "b/\\303\\244 b.lua"',
            "deleted file mode 100644",
            '--- "a/\\303\\244 b.lua"',
            "+++ /dev/null",
            "@@ -1,2 +0,0 @@",
            "-one",
            "-two",
            "diff --git a/image.png b/image.png",
            "index 1111111..2222222 100644",
            "Binary files a/image.png and b/image.png differ",
            "",
        }, "\n")

        assert.same({
            { path = "ä b.lua", side = "removed", text = "one", lnum = 1, old_lnum = 1, below = false },
            { path = "ä b.lua", side = "removed", text = "two", lnum = 2, old_lnum = 2, below = false },
        }, git.parse_changed_lines(output))
    end)

    it("returns nothing when nothing changed", function()
        assert.same({}, git.parse_changed_lines(""))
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

    it("reads renamed and copied files with their old path", function()
        local output = table.concat(
            { "R100", "old name.lua", "new name.lua", "C075", "source.lua", "copy.lua", "M", "after.lua", "" },
            "\0"
        )

        assert.same({
            { path = "new name.lua", status = "renamed", stage = "unstaged", old_path = "old name.lua" },
            { path = "copy.lua", status = "added", stage = "unstaged", old_path = "source.lua" },
            { path = "after.lua", status = "modified", stage = "unstaged" },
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

        local files = assert(git.changed_files(root, base, 50))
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

    it("lists a moved file once, as renamed from its old path", function()
        repo.git(root, { "mv", "kept.lua", "moved.lua" })
        repo.git(root, { "commit", "-q", "-m", "move" })

        assert.same(
            { { path = "moved.lua", status = "renamed", stage = "unstaged", old_path = "kept.lua" } },
            git.changed_files(root, base, 50)
        )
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

        assert.same({ ["changed.lua"] = { line = 1, hunks = 1 } }, git.changes(root, base, 50))
        assert.same({}, git.changes(root, "HEAD", 50))
    end)

    it("compares a moved and changed file with its old path", function()
        repo.write(root, "long.lua", { "1", "2", "3", "4", "5" })
        repo.git(root, { "add", "long.lua" })
        repo.git(root, { "commit", "-q", "-m", "long" })
        local before = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
        repo.git(root, { "mv", "long.lua", "moved.lua" })
        repo.write(root, "moved.lua", { "1", "2", "three", "4", "5" })
        repo.git(root, { "commit", "-q", "-am", "move" })

        assert.same({ ["moved.lua"] = { line = 3, hunks = 1 } }, git.changes(root, before, 50))
        assert.same({ "1", "2", "3", "4", "5" }, git.show_old_version(root, before, "moved.lua", 50))
    end)

    it("finds no changes in a file that was only moved", function()
        repo.git(root, { "mv", "kept.lua", "moved.lua" })

        assert.same({}, git.changes(root, "HEAD", 50))
        assert.same({ "kept" }, git.show_old_version(root, "HEAD", "moved.lua", 50))
    end)

    it("finds a rename only when the file is as similar as the threshold asks", function()
        repo.write(root, "long.lua", { "1", "2", "3", "4", "5" })
        repo.git(root, { "add", "long.lua" })
        repo.git(root, { "commit", "-q", "-m", "long" })
        local before = vim.trim(repo.git(root, { "rev-parse", "HEAD" }))
        repo.git(root, { "mv", "long.lua", "moved.lua" })
        repo.write(root, "moved.lua", { "1", "2", "x", "y", "z" })
        repo.git(root, { "commit", "-q", "-am", "move" })

        assert.same({
            { path = "long.lua", status = "deleted", stage = "unstaged" },
            { path = "moved.lua", status = "added", stage = "unstaged" },
        }, git.changed_files(root, before, 50))
        assert.same({ nil, nil }, { git.show_old_version(root, before, "moved.lua", 50) })

        assert.same(
            { { path = "moved.lua", status = "renamed", stage = "unstaged", old_path = "long.lua" } },
            git.changed_files(root, before, 30)
        )
        assert.same({ ["moved.lua"] = { line = 3, hunks = 1 } }, git.changes(root, before, 30))
        assert.same({ "1", "2", "3", "4", "5" }, git.show_old_version(root, before, "moved.lua", 30))
    end)

    it("uses the rename threshold from the git config of the repository, else the fallback", function()
        assert.same({ 50, nil }, { git.rename_threshold(root, 50) })

        repo.git(root, { "config", "sidecar.renameThreshold", "30" })

        assert.same({ 30, nil }, { git.rename_threshold(root, 50) })
    end)

    it("reports a rename threshold that is not an integer from 1 to 100, naming where it is set", function()
        assert.same(
            { nil, "checklist.rename_threshold: expected an integer from 1 to 100, got 0." },
            { git.rename_threshold(root, 0) }
        )

        repo.git(root, { "config", "sidecar.renameThreshold", "30%" })

        assert.same(
            { nil, 'git config sidecar.renameThreshold: expected an integer from 1 to 100, got "30%".' },
            { git.rename_threshold(root, 50) }
        )
    end)

    it("reads the old version of a file that was not moved, and nothing for a new file", function()
        repo.write(root, "changed.lua", { "b" })
        repo.write(root, "new.lua", { "new" })
        repo.git(root, { "add", "new.lua" })

        assert.same({ "a" }, git.show_old_version(root, "HEAD", "changed.lua", 50))
        assert.same({ nil, nil }, { git.show_old_version(root, "HEAD", "new.lua", 50) })
    end)

    it("reads nothing before the first commit", function()
        repo.git(root, { "update-ref", "-d", "HEAD" })

        assert.same({ nil, nil }, { git.show_old_version(root, "HEAD", "kept.lua", 50) })
    end)
end)

describe("git.hash_objects", function()
    local repo = require("helpers.repo")
    local root

    before_each(function()
        root = repo.create({ ["file.lua"] = { "file" } })
    end)

    after_each(function()
        repo.remove(root)
    end)

    it("hashes files and symlinks the same way git stores them", function()
        assert(vim.uv.fs_symlink("file.lua", vim.fs.joinpath(root, "link")))
        repo.git(root, { "add", "link" })

        assert.same({
            ["file.lua"] = vim.trim(repo.git(root, { "rev-parse", ":file.lua" })),
            link = vim.trim(repo.git(root, { "rev-parse", ":link" })),
        }, git.hash_objects(root, { "file.lua", "link" }))
    end)

    it("does not read through a symlink to a device", function()
        assert(vim.uv.fs_symlink("/dev/zero", vim.fs.joinpath(root, "zero")))
        repo.git(root, { "add", "zero" })

        assert.same({ zero = vim.trim(repo.git(root, { "rev-parse", ":zero" })) }, git.hash_objects(root, { "zero" }))
    end)

    it("does not run the clean filter that .gitattributes picks", function()
        local marker = root .. "/.git/filtered"
        repo.git(root, { "config", "filter.marker.clean", string.format("touch '%s'; cat", marker) })
        repo.write(root, ".gitattributes", { "*.lua filter=marker" })

        assert.same(
            { ["file.lua"] = vim.trim(repo.git(root, { "hash-object", "--no-filters", "file.lua" })) },
            git.hash_objects(root, { "file.lua" })
        )
        assert.equal(0, vim.fn.filereadable(marker))
    end)

    it("reports a file that does not exist", function()
        local hashes, message = git.hash_objects(root, { "missing.lua" })

        assert.is_nil(hashes)
        assert.matches("missing.lua", message or "")
    end)
end)

describe("git.stage", function()
    local repo = require("helpers.repo")
    local root

    before_each(function()
        root = repo.create({ ["a1.lua"] = { "a" }, ["a[1].lua"] = { "a" } })
        repo.write(root, "a1.lua", { "b" })
        repo.write(root, "a[1].lua", { "b" })
    end)

    after_each(function()
        repo.remove(root)
    end)

    it("stages and unstages only the named file, even when its name looks like a pattern", function()
        assert.is_nil(git.stage(root, { "a[1].lua" }))

        assert.equal(" M a1.lua\nM  a[1].lua\n", repo.git(root, { "status", "--porcelain" }))

        repo.git(root, { "add", "a1.lua" })

        assert.is_nil(git.unstage(root, { "a[1].lua" }))

        assert.equal("M  a1.lua\n M a[1].lua\n", repo.git(root, { "status", "--porcelain" }))
    end)
end)

describe("git.changes", function()
    local repo = require("helpers.repo")
    local root

    before_each(function()
        root = repo.create({ ["file.lua"] = { "a" } })
    end)

    after_each(function()
        repo.remove(root)
    end)

    it("does not rewrite the index of a file whose timestamp changed", function()
        local index = vim.fn.readblob(root .. "/.git/index")
        -- git refreshes the cached timestamp in the index when it is free to write it.
        local later = os.time() + 60
        assert(vim.uv.fs_utime(vim.fs.joinpath(root, "file.lua"), later, later))

        assert.same({}, git.changes(root, "HEAD", 50))
        assert.same({}, git.changes(root, "index", 50))

        assert.equal(index, vim.fn.readblob(root .. "/.git/index"))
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
