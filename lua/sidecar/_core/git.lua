--- Run `git` and parse its output.
---
--- Every function returns its result, or `nil` and an error message that
--- names the failing command.

local M = {}

--- Run `git` with `arguments` in `cwd`.
---
---@param arguments string[] The arguments after `git`.
---@param cwd string The directory to run in.
---@return vim.SystemCompleted? # The finished process, or nil if it could not start.
---@return string? # The error message when git could not start.
local function _run(arguments, cwd)
    local command = vim.list_extend({ "git" }, arguments)
    local ok, result = pcall(function()
        return vim.system(command, { cwd = cwd, text = true }):wait()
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
---@return string? # The standard output.
---@return string? # The error message.
local function _output(arguments, cwd)
    local result, message = _run(arguments, cwd)

    if not result then
        return nil, message
    end

    if result.code ~= 0 then
        return nil, string.format('"git %s" failed: %s', table.concat(arguments, " "), vim.trim(result.stderr or ""))
    end

    return result.stdout or "", nil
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

--- Read the HEAD version of a file.
---
---@param root string The repository root.
---@param path string The path relative to `root`.
---@return string[]? # The lines of the file, or nil if the file is not in HEAD.
---@return string? # The error message if git failed.
function M.show_head(root, path)
    local blob = _output({ "rev-parse", "--verify", "--quiet", "HEAD:" .. path }, root)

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
---@param root string The repository root.
---@param paths string[] Paths relative to `root`.
---@return table<string, string>? # Each path mapped to its hash.
---@return string? # The error message.
function M.hash_objects(root, paths)
    if vim.tbl_isempty(paths) then
        return {}, nil
    end

    local output, message = _output(vim.list_extend({ "hash-object", "--" }, paths), root)

    if not output then
        return nil, message
    end

    local hashes = {}

    for index, hash in ipairs(M.split_lines(output)) do
        hashes[paths[index]] = hash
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
---@return sidecar.ChangedFile[]? # The changed files.
---@return string? # The error message.
function M.status(root)
    local output, message =
        _output({ "--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=all" }, root)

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

--- Parse the output of `git diff -U0 --src-prefix=a/ --dst-prefix=b/` into the changes of each file.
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
--- Renames are shown as a new file, the same way the inline diff shows them.
---
---@param root string The repository root.
---@param base "HEAD" | "index" Compare the working tree with HEAD, or with the index to find unstaged changes.
---@return table<string, sidecar.FileChanges>? # Each changed path mapped to its changes. Empty without commits
---    when `base` is HEAD.
---@return string? # The error message.
function M.changes(root, base)
    if base == "HEAD" and not M.head_sha(root) then
        return {}, nil
    end

    local arguments = {
        "diff",
        "-U0",
        "--no-color",
        "--no-ext-diff",
        "--no-textconv",
        "--no-renames",
        "--histogram",
        "--src-prefix=a/",
        "--dst-prefix=b/",
    }

    if base == "HEAD" then
        table.insert(arguments, 2, "HEAD")
    end

    local output, message = _output(arguments, root)

    if not output then
        return nil, message
    end

    return M.parse_changes(output), nil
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
