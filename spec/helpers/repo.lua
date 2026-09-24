--- Create throwaway git repositories for unit tests.

local M = {}

local _PREVIOUS_DIRECTORY = nil

--- Run git in `root` and fail the test if it fails.
---
---@param root string The repository root.
---@param arguments string[] The arguments after `git`.
---@return string # The standard output.
function M.git(root, arguments)
    local command =
        vim.list_extend({ "git", "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false" }, arguments)
    local result = vim.system(command, { cwd = root, text = true }):wait()

    assert(result.code == 0, string.format("%s failed: %s", table.concat(command, " "), result.stderr))

    return result.stdout or ""
end

--- Write a file inside the repository, creating its directory if needed.
---
---@param root string The repository root.
---@param path string The path relative to `root`.
---@param lines string[] The file contents.
function M.write(root, path, lines)
    local absolute = vim.fs.joinpath(root, path)
    vim.fn.mkdir(vim.fs.dirname(absolute), "p")
    assert(vim.fn.writefile(lines, absolute) == 0, "Could not write " .. absolute)
end

--- Create a repository with one commit and make it the current directory.
---
---@param files table<string, string[]> The committed files: path to lines.
---@return string # The repository root, without symlinks.
function M.create(files)
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    root = assert(vim.uv.fs_realpath(root))

    M.git(root, { "init", "-q" })
    M.git(root, { "config", "user.email", "test@example.com" })
    M.git(root, { "config", "user.name", "Sidecar Test" })

    for path, lines in pairs(files) do
        M.write(root, path, lines)
    end

    M.git(root, { "add", "-A" })
    M.git(root, { "commit", "-q", "--allow-empty", "-m", "initial" })

    _PREVIOUS_DIRECTORY = vim.fn.getcwd()
    vim.fn.chdir(root)

    return root
end

--- Close every buffer and window, go back to the original directory, and delete the repository.
---
---@param root string The repository root.
function M.remove(root)
    vim.cmd("silent! only!")
    vim.cmd("silent! %bwipeout!")
    vim.fn.setqflist({}, "f")

    if _PREVIOUS_DIRECTORY then
        vim.fn.chdir(_PREVIOUS_DIRECTORY)
        _PREVIOUS_DIRECTORY = nil
    end

    vim.fn.delete(root, "rf")
end

--- Replace `vim.notify` with a function that records every message.
---
---@return { message: string, level: integer? }[] # The recorded messages. Filled as they arrive.
function M.capture_notifications()
    local messages = {}

    ---@diagnostic disable-next-line: duplicate-set-field Restored by each spec.
    vim.notify = function(message, level)
        table.insert(messages, { message = message, level = level })
    end

    return messages
end

return M
