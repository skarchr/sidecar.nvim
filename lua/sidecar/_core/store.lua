--- Save plugin data as JSON inside the repository's git directory.
---
--- Files live in `<git-dir>/sidecar/` so they never show up in `git status`.

local M = {}

--- Get the directory where `sidecar` stores data for the repository at `root`.
---
---@param root string The repository root.
---@return string? # The absolute directory path.
---@return string? # The error message.
function M.directory(root)
    local git_dir, message = require("sidecar._core.git").git_dir(root)

    if not git_dir then
        return nil, message
    end

    return vim.fs.joinpath(git_dir, "sidecar"), nil
end

--- Get the absolute path of the file `name` in the storage directory.
---
---@param root string The repository root.
---@param name string The file name, e.g. `"comments.json"`.
---@return string? # The absolute file path.
---@return string? # The error message.
function M.path(root, name)
    local directory, message = M.directory(root)

    if not directory then
        return nil, message
    end

    return vim.fs.joinpath(directory, name), nil
end

--- Read the JSON file `name`.
---
---@param root string The repository root.
---@param name string The file name, e.g. `"comments.json"`.
---@return table? # The decoded data. An empty table if the file does not exist.
---@return string? # The error message.
function M.read(root, name)
    local path, message = M.path(root, name)

    if not path then
        return nil, message
    end

    local stat = vim.uv.fs_lstat(path)

    if not stat or vim.fn.filereadable(path) == 0 then
        return {}, nil
    end

    -- A symlink could point at e.g. /dev/zero, which never finishes reading.
    if stat.type ~= "file" then
        return nil, string.format('Could not read "%s": it is a %s, not a file.', path, stat.type)
    end

    local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), "\n"))

    if not ok then
        return nil, string.format('Could not read "%s": %s', path, data)
    end

    if type(data) ~= "table" then
        return nil, string.format('Could not read "%s": expected a JSON object.', path)
    end

    return data, nil
end

--- Create the storage directory if needed, and check that it is a real directory, not a symlink.
---
---@param directory string The storage directory.
---@return string? # The error message.
local function _make_directory(directory)
    local stat = vim.uv.fs_lstat(directory)

    if not stat then
        local ok, message = vim.uv.fs_mkdir(directory, tonumber("755", 8))

        return not ok and string.format('Could not create "%s": %s', directory, message) or nil
    end

    if stat.type ~= "directory" then
        return string.format('Could not write to "%s": it is a %s, not a directory.', directory, stat.type)
    end

    return nil
end

--- Write `lines` to the file `name`, creating the storage directory if needed.
---
--- Writes a new file and moves it over the old one. Writing in place would follow a symlink or
--- hard link that someone put there, e.g. one to `~/.bashrc` inside a downloaded repository.
---
---@param root string The repository root.
---@param name string The file name.
---@param lines string[] The file contents.
---@return string? # The absolute path that was written.
---@return string? # The error message.
function M.write_lines(root, name, lines)
    local directory, message = M.directory(root)

    if not directory then
        return nil, message
    end

    message = _make_directory(directory)

    if message then
        return nil, message
    end

    local path = vim.fs.joinpath(directory, name)
    local temporary = path .. ".tmp"
    -- Remove the file a failed write may have left. It usually does not exist, so ignore the result:
    -- opening it below fails if it is still there.
    vim.uv.fs_unlink(temporary)
    -- "x" fails instead of following a symlink at `temporary`.
    local fd, open_message = vim.uv.fs_open(temporary, "wx", tonumber("644", 8))

    if not fd then
        return nil, string.format('Could not write "%s": %s', temporary, open_message)
    end

    local text = #lines == 0 and "" or table.concat(lines, "\n") .. "\n"
    local written, write_message = vim.uv.fs_write(fd, text)
    vim.uv.fs_close(fd)

    if not written then
        vim.uv.fs_unlink(temporary)

        return nil, string.format('Could not write "%s": %s', temporary, write_message)
    end

    local renamed, rename_message = vim.uv.fs_rename(temporary, path)

    if not renamed then
        vim.uv.fs_unlink(temporary)

        return nil, string.format('Could not write "%s": %s', path, rename_message)
    end

    return path, nil
end

--- Write `data` as JSON to the file `name`.
---
---@param root string The repository root.
---@param name string The file name, e.g. `"comments.json"`.
---@param data table The data to save.
---@return string? # The error message, or nil on success.
function M.write(root, name, data)
    local _, message = M.write_lines(root, name, { vim.json.encode(data) })

    return message
end

return M
