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

    if vim.fn.filereadable(path) == 0 then
        return {}, nil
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

--- Write `lines` to the file `name`, creating the storage directory if needed.
---
---@param root string The repository root.
---@param name string The file name.
---@param lines string[] The file contents.
---@return string? # The absolute path that was written.
---@return string? # The error message.
function M.write_lines(root, name, lines)
    local path, message = M.path(root, name)

    if not path then
        return nil, message
    end

    vim.fn.mkdir(vim.fs.dirname(path), "p")

    if vim.fn.writefile(lines, path) ~= 0 then
        return nil, string.format('Could not write "%s".', path)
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
