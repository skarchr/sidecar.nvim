--- Run `git` and parse its output.
---
--- Functions that can fail return their result, or `nil` and an error message.

local M = {}

--- Run `git` with `arguments` in `cwd`.
---
---@param arguments string[] The arguments after `git`.
---@param cwd string The directory to run in.
---@param stdin string? The text to send to git's standard input.
---@return vim.SystemCompleted? # The finished process, or nil if it could not start.
---@return string? # The error message when git could not start.
local function _run(arguments, cwd, stdin)
    -- Paths are file names, never patterns: staging "a[1].lua" must not stage "a1.lua".
    local command = vim.list_extend({ "git", "--literal-pathspecs" }, arguments)
    local ok, result = pcall(function()
        return vim.system(command, { cwd = cwd, text = true, stdin = stdin }):wait()
    end)

    if not ok then
        return nil, string.format('Could not run "%s" in "%s": %s', table.concat(command, " "), cwd, result)
    end

    return result, nil
end

--- Run `git` and return its output, or an error if it exits with a failure.
---
---@param arguments string[] The arguments after `git`.
---@param cwd string The directory to run in.
---@param stdin string? The text to send to git's standard input.
---@return string? # The standard output.
---@return string? # The error message.
local function _output(arguments, cwd, stdin)
    local result, message = _run(arguments, cwd, stdin)

    if not result then
        return nil, message
    end

    if result.code ~= 0 then
        return nil, string.format('"git %s" failed: %s', table.concat(arguments, " "), vim.trim(result.stderr or ""))
    end

    return result.stdout or "", nil
end

--- Build the argument that makes git find renames at least `threshold` percent similar.
---
---@param threshold integer The least similarity in percent, from `rename_threshold`.
---@return string # The argument, e.g. `--find-renames=50%`.
local function _find_renames(threshold)
    return string.format("--find-renames=%d%%", threshold)
end

--- Split `text` into lines the same way a buffer stores them.
---
---@param text string The file contents.
---@return string[] # One entry per line, without the final empty line.
function M.split_lines(text)
    local lines = vim.split(text, "\n", { plain = true })

    if lines[#lines] == "" then
        table.remove(lines)
    end

    return lines
end

--- Find the top directory of the repository that contains `cwd`.
---
---@param cwd string A directory inside the repository.
---@return string? # The absolute repository root.
---@return string? # The error message.
function M.root(cwd)
    local output, message = _output({ "rev-parse", "--show-toplevel" }, cwd)

    if not output then
        return nil, message
    end

    return vim.trim(output), nil
end

--- Find the `.git` directory of the repository that contains `cwd`.
---
--- For a worktree this is the worktree's own git directory.
---
---@param cwd string A directory inside the repository.
---@return string? # The absolute git directory.
---@return string? # The error message.
function M.git_dir(cwd)
    local output, message = _output({ "rev-parse", "--absolute-git-dir" }, cwd)

    if not output then
        return nil, message
    end

    return vim.trim(output), nil
end

--- Find the repository that holds `path` and the path relative to its root.
---
---@param path string An absolute file path. The file does not need to exist.
---@return string? # The repository root.
---@return string? # `path` relative to the root, or an error message if the root was not found.
function M.locate(path)
    local directory = vim.fs.dirname(path)
    local real_directory = vim.uv.fs_realpath(directory)

    if not real_directory then
        return nil, string.format('The directory "%s" does not exist.', directory)
    end

    local root, message = M.root(real_directory)

    if not root then
        return nil, message
    end

    local real_path = vim.fs.joinpath(real_directory, vim.fs.basename(path))

    if not vim.startswith(real_path, root .. "/") then
        return nil, string.format('"%s" is not inside the repository "%s".', path, root)
    end

    return root, real_path:sub(#root + 2)
end

--- Get the commit hash of HEAD.
---
---@param root string The repository root.
---@return string? # The hash, or nil if the repository has no commits yet.
function M.head_sha(root)
    local output = _output({ "rev-parse", "--verify", "--quiet", "HEAD" }, root)

    if not output or output == "" then
        return nil
    end

    return vim.trim(output)
end

--- Resolve a revision, e.g. a branch name or a short hash, to the full hash of its commit.
---
---@param root string The repository root.
---@param rev string The revision.
---@return string? # The full commit hash.
---@return string? # The error message, naming `rev`, if it is not a commit.
function M.resolve(root, rev)
    local output = _output({ "rev-parse", "--verify", "--quiet", "--end-of-options", rev .. "^{commit}" }, root)

    if not output or output == "" then
        return nil, string.format('"%s" is not a commit in "%s".', rev, root)
    end

    return vim.trim(output), nil
end

--- Read a file as it is in a commit.
---
---@param root string The repository root.
---@param rev string The commit, e.g. `"HEAD"` or a hash.
---@param path string The path relative to `root`.
---@return string[]? # The lines of the file, or nil if the file is not in the commit.
---@return string? # The error message if git failed.
function M.show_file(root, rev, path)
    local blob = _output({ "rev-parse", "--verify", "--quiet", rev .. ":" .. path }, root)

    if not blob or blob == "" then
        return nil, nil
    end

    local output, message = _output({ "cat-file", "blob", vim.trim(blob) }, root)

    if not output then
        return nil, message
    end

    return M.split_lines(output), nil
end

--- Compute the git content hash of files in the working tree.
---
--- A symlink is hashed as the path it points to, the way git stores it. Other files that git cannot
--- track, e.g. a FIFO, are left out. Files are hashed as they are on disk, without git's filters.
---
---@param root string The repository root.
---@param paths string[] Paths relative to `root`.
---@return table<string, string>? # Each path mapped to its hash.
---@return string? # The error message.
function M.hash_objects(root, paths)
    local hashes = {}
    local files = {}

    for _, path in ipairs(paths) do
        local absolute = vim.fs.joinpath(root, path)
        local stat = vim.uv.fs_lstat(absolute)
        local kind = stat and stat.type

        if kind == "link" then
            -- `hash-object <path>` reads through a link, and a link to e.g. /dev/zero never ends.
            local target, message = vim.uv.fs_readlink(absolute)

            if not target then
                return nil, string.format('Could not read the symlink "%s": %s', absolute, message)
            end

            local output
            output, message = _output({ "hash-object", "--stdin" }, root, target)

            if not output then
                return nil, message
            end

            hashes[path] = vim.trim(output)
        elseif kind == "file" or kind == nil then
            -- Missing files are left to hash-object, which reports them.
            table.insert(files, path)
        end
    end

    if vim.tbl_isempty(files) then
        return hashes, nil
    end

    -- The hash is only compared with the one saved by the last refresh, so skip the clean filters that
    -- .gitattributes may pick, e.g. git-lfs, which can be slow and run on every refresh.
    local output, message = _output(vim.list_extend({ "hash-object", "--no-filters", "--" }, files), root)

    if not output then
        return nil, message
    end

    for index, hash in ipairs(M.split_lines(output)) do
        hashes[files[index]] = hash
    end

    return hashes, nil
end

--- Convert a two-letter `git status --porcelain` code into a status name.
---
---@param code string The two status letters, e.g. `" M"` or `"??"`.
---@return sidecar.FileStatus # The status.
local function _get_status(code)
    if code == "??" then
        return "untracked"
    end

    if code:find("D", 1, true) then
        return "deleted"
    end

    if code:find("R", 1, true) then
        return "renamed"
    end

    if code:find("[AC]") then
        return "added"
    end

    return "modified"
end

--- Find how much of a file's changes are in the index.
---
---@param code string The two status letters, e.g. `"M "`, `"MM"`, or `"??"`.
---@return sidecar.StageState # `"staged"` when only the index column has a change, `"partly_staged"`
---    when both columns do, and `"unstaged"` otherwise.
local function _get_stage(code)
    local index, worktree = code:sub(1, 1), code:sub(2, 2)

    if index == " " or index == "?" then
        return "unstaged"
    end

    if worktree == " " then
        return "staged"
    end

    return "partly_staged"
end

--- Parse the output of `git status --porcelain=v1 -z`.
---
---@param output string The raw output.
---@return sidecar.ChangedFile[] # The changed files in the order git printed them.
function M.parse_status(output)
    local fields = vim.split(output, "\0", { plain = true })
    local files = {}
    local index = 1

    while index <= #fields do
        local field = fields[index]

        if field ~= "" then
            local code = field:sub(1, 2)
            ---@type sidecar.ChangedFile
            local file = { path = field:sub(4), status = _get_status(code), stage = _get_stage(code) }

            if code:find("[RC]") then
                -- Renames and copies are followed by the old path.
                index = index + 1
                file.old_path = fields[index]
            end

            table.insert(files, file)
        end

        index = index + 1
    end

    return files
end

--- List every changed, added, deleted, and untracked file compared to HEAD.
---
--- Does not write the index, so it does not wake up watchers of the index file.
---
---@param root string The repository root.
---@param threshold integer The least similarity in percent of a staged rename.
---@return sidecar.ChangedFile[]? # The changed files.
---@return string? # The error message.
function M.status(root, threshold)
    local output, message = _output(
        { "--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=all", _find_renames(threshold) },
        root
    )

    if not output then
        return nil, message
    end

    return M.parse_status(output), nil
end

--- The characters that git escapes with a backslash in quoted paths.
local _ESCAPES = { a = "\a", b = "\b", t = "\t", n = "\n", v = "\v", f = "\f", r = "\r", ['"'] = '"', ["\\"] = "\\" }

--- Undo the C-style quoting that git applies to paths with unusual characters, e.g. `"b/\303\244.lua"`.
---
---@param text string The path as git printed it.
---@return string # The path.
local function _unquote(text)
    if text:sub(1, 1) ~= '"' or text:sub(-1) ~= '"' then
        return text
    end

    local bytes = {}
    local index = 2

    while index < #text do
        local character = text:sub(index, index)

        if character ~= "\\" then
            table.insert(bytes, character)
            index = index + 1
        else
            local octal = text:match("^[0-7][0-7][0-7]", index + 1)

            if octal then
                table.insert(bytes, string.char(tonumber(octal, 8)))
                index = index + 4
            else
                local escaped = text:sub(index + 1, index + 1)
                table.insert(bytes, _ESCAPES[escaped] or escaped)
                index = index + 2
            end
        end
    end

    return table.concat(bytes)
end

--- Parse the output of `git diff-index` or `git diff-files` with `--patch -U0 --src-prefix=a/ --dst-prefix=b/`
--- into the changes of each file.
---
---@param output string The raw output.
---@return table<string, sidecar.FileChanges> # Each changed path mapped to its changes. Binary files are left out.
function M.parse_changes(output)
    local changes = {}
    local path = nil
    local in_header = false

    for _, line in ipairs(vim.split(output, "\n", { plain = true })) do
        if vim.startswith(line, "diff --git ") then
            path = nil
            in_header = true
        elseif in_header and vim.startswith(line, "+++ ") then
            -- git adds a tab after paths that contain a space.
            local name = _unquote((line:sub(5):gsub("\t$", "")))
            path = vim.startswith(name, "b/") and name:sub(3) or nil
        elseif vim.startswith(line, "@@ ") then
            in_header = false
            local start = line:match("^@@ %-[%d,]+ %+(%d+)")

            if path and start then
                if changes[path] then
                    changes[path].hunks = changes[path].hunks + 1
                else
                    -- A pure deletion starts at the line above the removed lines, or at 0 for the top of the file.
                    changes[path] = { line = math.max(tonumber(start) or 1, 1), hunks = 1 }
                end
            end
        end
    end

    return changes
end

--- Find the changes of every file, with hunks cut the same way as the inline diff.
---
--- A renamed file is compared with its old path, the same way the inline diff compares it. A file
--- that was only renamed has no hunks.
---
---@param root string The repository root.
---@param base "HEAD" | "index" | string Compare the working tree with HEAD, with the index to find unstaged
---    changes, or with the commit of this hash.
---@param threshold integer The least similarity in percent of a rename.
---@return table<string, sidecar.FileChanges>? # Each changed path mapped to its changes. Empty without commits
---    when `base` is HEAD.
---@return string? # The error message.
function M.changes(root, base, threshold)
    if base == "HEAD" and not M.head_sha(root) then
        return {}, nil
    end

    -- Unlike `git diff`, the plumbing commands never rewrite the index, which would wake up the
    -- index watcher and hold index.lock while other tools try to stage. They give the same hunks.
    local arguments = {
        base == "index" and "diff-files" or "diff-index",
        "--patch",
        "-U0",
        "--no-color",
        "--no-ext-diff",
        "--no-textconv",
        _find_renames(threshold),
        "--histogram",
        "--src-prefix=a/",
        "--dst-prefix=b/",
    }

    if base ~= "index" then
        table.insert(arguments, base)
    end

    table.insert(arguments, "--")

    local output, message = _output(arguments, root)

    if not output then
        return nil, message
    end

    return M.parse_changes(output), nil
end

--- Parse the output of `git diff-index --patch -U0 --src-prefix=a/ --dst-prefix=b/` into the added and
--- removed lines of each file.
---
--- A removed line is drawn by the inline diff as a virtual line next to a line of the new version, so its
--- `lnum` is that line. A deleted file only exists in its scratch buffer, so its lines keep their old numbers.
---
---@param output string The raw output.
---@return sidecar.ChangedLine[] # The lines in the order git printed them. Binary files have none.
function M.parse_changed_lines(output)
    local lines = {}
    local path = nil
    local old_path = nil
    local deleted = false
    local in_header = false
    local old_lnum = 0
    local new_lnum = 0
    local anchor = 1
    local below = false

    for _, line in ipairs(vim.split(output, "\n", { plain = true })) do
        if vim.startswith(line, "diff --git ") then
            path = nil
            old_path = nil
            deleted = false
            in_header = true
        elseif in_header and vim.startswith(line, "--- ") then
            -- git adds a tab after paths that contain a space.
            local name = _unquote((line:sub(5):gsub("\t$", "")))
            old_path = vim.startswith(name, "a/") and name:sub(3) or nil
        elseif in_header and vim.startswith(line, "+++ ") then
            local name = _unquote((line:sub(5):gsub("\t$", "")))
            deleted = name == "/dev/null"
            path = deleted and old_path or (vim.startswith(name, "b/") and name:sub(3) or nil)
        elseif vim.startswith(line, "@@ ") then
            in_header = false
            local old_start, new_start, new_count = line:match("^@@ %-(%d+),?%d* %+(%d+),?(%d*)")
            old_lnum = tonumber(old_start) or 0
            new_lnum = tonumber(new_start) or 0
            -- The same rule as `diff.render`: removed lines are drawn above the first new line of the hunk.
            -- A pure deletion (`+n,0`) is drawn below line n, or above line 1 when n is 0.
            anchor = math.max(new_lnum, 1)
            below = new_count == "0" and new_lnum > 0
        elseif path and not in_header then
            local sign = line:sub(1, 1)

            if sign == "-" then
                table.insert(lines, {
                    path = path,
                    side = "removed",
                    text = line:sub(2),
                    lnum = deleted and old_lnum or anchor,
                    old_lnum = old_lnum,
                    below = below,
                })
                old_lnum = old_lnum + 1
            elseif sign == "+" then
                table.insert(lines, { path = path, side = "added", text = line:sub(2), lnum = new_lnum })
                new_lnum = new_lnum + 1
            end
        end
    end

    return lines
end

--- List the added and removed lines of every tracked file, cut the same way as the inline diff.
---
--- Untracked files are not included: all their lines are new.
---
---@param root string The repository root.
---@param base string `"HEAD"`, or the hash of the commit to compare with.
---@param threshold integer The least similarity in percent of a rename.
---@return sidecar.ChangedLine[]? # The lines. Empty without commits when `base` is HEAD.
---@return string? # The error message.
function M.changed_lines(root, base, threshold)
    if base == "HEAD" and not M.head_sha(root) then
        return {}, nil
    end

    -- The same arguments as `changes`, so both see the same hunks.
    local output, message = _output({
        "diff-index",
        "--patch",
        "-U0",
        "--no-color",
        "--no-ext-diff",
        "--no-textconv",
        _find_renames(threshold),
        "--histogram",
        "--src-prefix=a/",
        "--dst-prefix=b/",
        base,
        "--",
    }, root)

    if not output then
        return nil, message
    end

    return M.parse_changed_lines(output), nil
end

--- Parse the output of `git diff --name-status -z --find-renames=<n>%`.
---
---@param output string The raw output.
---@return sidecar.ChangedFile[] # The changed files in the order git printed them. None of them is staged.
function M.parse_name_status(output)
    local fields = vim.split(output, "\0", { plain = true })
    local files = {}
    local index = 1

    while index < #fields do
        -- Renames and copies carry a similarity score, e.g. `R100`.
        local code = fields[index]:sub(1, 1)
        ---@type sidecar.ChangedFile
        local file = { path = fields[index + 1], status = "modified", stage = "unstaged" }

        if code == "R" or code == "C" then
            -- Renames and copies are followed by the old path, then the new path.
            file.old_path = fields[index + 1]
            file.path = fields[index + 2]
            file.status = code == "R" and "renamed" or "added"
            index = index + 1
        elseif code == "A" then
            file.status = "added"
        elseif code == "D" then
            file.status = "deleted"
        end

        table.insert(files, file)
        index = index + 2
    end

    return files
end

--- List every file that differs between a commit and the working tree, including untracked files.
---
--- A file moved between tracked paths is one renamed file with its old path. A file moved to an
--- untracked path is a deleted and an untracked file, the same way `git status` shows it.
---
---@param root string The repository root.
---@param base string The hash of the commit to compare with.
---@param threshold integer The least similarity in percent of a rename.
---@return sidecar.ChangedFile[]? # The changed files.
---@return string? # The error message.
function M.changed_files(root, base, threshold)
    local output, message = _output({ "diff", "--name-status", "-z", _find_renames(threshold), base, "--" }, root)

    if not output then
        return nil, message
    end

    local files = M.parse_name_status(output)
    local untracked
    untracked, message = _output({ "ls-files", "--others", "--exclude-standard", "-z" }, root)

    if not untracked then
        return nil, message
    end

    for _, path in ipairs(vim.split(untracked, "\0", { plain = true, trimempty = true })) do
        table.insert(files, { path = path, status = "untracked", stage = "unstaged" })
    end

    return files, nil
end

--- Read the old version of a file: as it is in a commit, or at its old path if it was renamed since.
---
--- Renames are found the same way as in `changes`, so the inline diff and the hunk counts agree.
---
---@param root string The repository root.
---@param rev string The commit, e.g. `"HEAD"` or a hash.
---@param path string The current path relative to `root`.
---@param threshold integer The least similarity in percent of a rename.
---@return string[]? # The lines of the old version, or nil if the file is new.
---@return string? # The error message if git failed.
function M.show_old_version(root, rev, path, threshold)
    local lines, message = M.show_file(root, rev, path)

    if lines or message or (rev == "HEAD" and not M.head_sha(root)) then
        return lines, message
    end

    local output
    output, message =
        _output({ "diff", "--name-status", "-z", _find_renames(threshold), "--diff-filter=R", rev, "--" }, root)

    if not output then
        return nil, message
    end

    for _, file in ipairs(M.parse_name_status(output)) do
        if file.path == path then
            return M.show_file(root, rev, assert(file.old_path))
        end
    end

    return nil, nil
end

--- Find how similar a file must be to its old path to count as renamed: `sidecar.renameThreshold` from the git
--- config of the repository, or `fallback` when it is not set.
---
---@param root string The repository root.
---@param fallback integer The value of `checklist.rename_threshold`.
---@return integer? # The least similarity in percent, from 1 to 100.
---@return string? # The error message, naming the setting, when the value is not an integer from 1 to 100.
function M.rename_threshold(root, fallback)
    local result, message = _run({ "config", "--get", "sidecar.renameThreshold" }, root)

    if not result then
        return nil, message
    end

    -- git config exits with 1 when the key is not set.
    if result.code ~= 0 and result.code ~= 1 then
        return nil,
            string.format('"git config --get sidecar.renameThreshold" failed: %s', vim.trim(result.stderr or ""))
    end

    local name = "checklist.rename_threshold"
    ---@type integer | string
    local value = fallback

    if result.code == 0 then
        name, value = "git config sidecar.renameThreshold", vim.trim(result.stdout or "")
    end

    local threshold = tonumber(value)

    if not threshold or threshold ~= math.floor(threshold) or threshold < 1 or threshold > 100 then
        return nil, string.format("%s: expected an integer from 1 to 100, got %s.", name, vim.inspect(value))
    end

    return threshold, nil
end

--- Find the main branch: the one `origin/HEAD` points to, else `main` or `master`.
---
---@param root string The repository root.
---@return string? # The branch name, e.g. `"origin/main"`, or nil if there is none.
function M.main_branch(root)
    local remote_head = _output({ "symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD" }, root)

    if remote_head and remote_head ~= "" then
        return vim.trim(remote_head)
    end

    for _, name in ipairs({ "main", "master" }) do
        if M.resolve(root, "refs/heads/" .. name) then
            return name
        end
    end

    return nil
end

--- Find the newest commit that two revisions share.
---
---@param root string The repository root.
---@param left string A revision.
---@param right string Another revision.
---@return string? # The full hash, or nil if they share no commit.
---@return string? # The error message if git failed.
function M.merge_base(root, left, right)
    local result, message = _run({ "merge-base", left, right }, root)

    if not result then
        return nil, message
    end

    -- Exit code 1 without output means the revisions have no common commit.
    if result.code == 1 and vim.trim(result.stdout or "") == "" then
        return nil, nil
    end

    if result.code ~= 0 then
        return nil, string.format('"git merge-base %s %s" failed: %s', left, right, vim.trim(result.stderr or ""))
    end

    return vim.trim(result.stdout or ""), nil
end

--- List the commits reachable from `from` that are not reachable from any of `excludes`.
---
---@param root string The repository root.
---@param from string The revision to start from.
---@param excludes string[] The revisions whose commits to leave out.
---@return table<string, true>? # The full hashes.
---@return string? # The error message.
local function _get_commits_not_in(root, from, excludes)
    local arguments = { "rev-list", from }

    for _, exclude in ipairs(excludes) do
        table.insert(arguments, "^" .. exclude)
    end

    table.insert(arguments, "--")

    local output, message = _output(arguments, root)

    if not output then
        return nil, message
    end

    local hashes = {}

    for _, hash in ipairs(M.split_lines(output)) do
        hashes[hash] = true
    end

    return hashes, nil
end

--- List the local and remote branches that HEAD may branch off from.
---
--- These are the branches that do not contain HEAD, e.g. the feature branch that the current branch
--- was started from. The upstream of the current branch and the remote branches of the same name are
--- left out, since they are the same branch.
---
---@param root string The repository root.
---@return string[]? # The full ref names, e.g. `refs/heads/feature`.
---@return string? # The error message.
local function _get_other_branches(root)
    local output, message =
        _output({ "for-each-ref", "--no-contains=HEAD", "--format=%(refname)", "refs/heads", "refs/remotes" }, root)

    if not output then
        return nil, message
    end

    local upstream = _output({ "rev-parse", "--symbolic-full-name", "@{upstream}" }, root)
    upstream = upstream and vim.trim(upstream)
    local branch = _output({ "symbolic-ref", "--quiet", "--short", "HEAD" }, root)
    branch = branch and vim.trim(branch)

    return vim.tbl_filter(function(ref)
        return ref ~= upstream and not (branch and ref:match("^refs/remotes/[^/]+/(.+)$") == branch)
    end, M.split_lines(output)),
        nil
end

--- List the newest commits of a revision and where each one is.
---
--- A commit is `"main"` when it is in the main branch, and `"other"` when it is in another branch
--- that HEAD branches off from. Otherwise it is `"local"` when it is not in the upstream of the
--- current branch (or there is no upstream), and `"pushed"` when it is.
---
---@param root string The repository root.
---@param from string The revision to start from, e.g. `"HEAD"`.
---@param limit integer The number of commits to list.
---@param main string? The main branch, from `main_branch()`.
---@return sidecar.Commit[]? # The commits, newest first.
---@return string? # The error message.
function M.commits(root, from, limit, main)
    local output, message = _output({ "log", "-n", tostring(limit), "--format=%H%x00%h%x00%s", from, "--" }, root)

    if not output then
        return nil, message
    end

    local not_in_main = nil

    if main then
        not_in_main, message = _get_commits_not_in(root, from, { main })

        if not not_in_main then
            return nil, message
        end
    end

    local others
    others, message = _get_other_branches(root)

    if not others then
        return nil, message
    end

    -- The commits of the current branch itself, in neither the main branch nor another branch.
    local own
    own, message = _get_commits_not_in(root, from, vim.list_extend({ main }, others))

    if not own then
        return nil, message
    end

    -- Without an upstream, nothing is pushed: every commit of the current branch is local.
    local has_upstream = M.resolve(root, "@{upstream}") ~= nil
    local not_pushed = nil

    if has_upstream then
        not_pushed, message = _get_commits_not_in(root, from, { "@{upstream}" })

        if not not_pushed then
            return nil, message
        end
    end

    ---@type sidecar.Commit[]
    local commits = {}

    for _, line in ipairs(M.split_lines(output)) do
        local hash, short, subject = unpack(vim.split(line, "\0", { plain = true }))
        ---@type sidecar.CommitState
        local state

        if main and not assert(not_in_main)[hash] then
            state = "main"
        elseif not own[hash] then
            state = "other"
        elseif not not_pushed or not_pushed[hash] then
            state = "local"
        else
            state = "pushed"
        end

        table.insert(commits, { hash = hash, short = short, subject = subject or "", state = state })
    end

    return commits, nil
end

--- Stage every change of files, including deletions.
---
---@param root string The repository root.
---@param paths string[] Paths relative to `root`. Each must exist in the working tree or the index.
---@return string? # The error message.
function M.stage(root, paths)
    local _, message = _output(vim.list_extend({ "add", "--all", "--" }, paths), root)

    return message
end

--- Remove files from the index, keeping their changes in the working tree.
---
--- Works in a repository without commits too.
---
---@param root string The repository root.
---@param paths string[] Paths relative to `root`.
---@return string? # The error message.
function M.unstage(root, paths)
    local _, message = _output(vim.list_extend({ "reset", "--quiet", "--" }, paths), root)

    return message
end

return M
