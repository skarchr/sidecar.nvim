--- Show the review comments in the sidebar: the commented files as a tree, each with its comments,
--- or the comments grouped by severity.

local comment = require("sidecar._commands.comment.runner")
local sidebar = require("sidecar._core.sidebar")

local M = {}

---@class sidecar._CommentedFile
---    One file in the comments view.
---@field root string The repository root.
---@field path string The file path relative to `root`.
---@field comments sidecar.Comment[] The comments of the file, in line order.

---@class sidecar._SeverityGroup
---    The comments of one severity, in the comments view ordered by severity.
---@field root string The repository root.
---@field path string Orders the groups in the tree, most important first. Not a file.
---@field severity sidecar.CommentSeverity The severity of the comments.
---@field comments sidecar.Comment[] The comments, in file and line order.

---@class sidecar._CommentTarget
---    What a comment line in the sidebar opens.
---@field root string The repository root.
---@field comment sidecar.Comment The comment.

---@alias sidecar._CommentOrder
---| "file" # The commented files as a tree, each with its comments.
---| "severity" # The comments grouped by severity, most important first.

---@type string? The repository root of the last build.
local _ROOT = nil

---@type sidecar._CommentOrder How the comments are listed.
local _ORDER = "file"

--- Group comments by file.
---
---@param root string The repository root.
---@param comments sidecar.Comment[] The comments, in file and line order.
---@return sidecar._CommentedFile[] # One entry per commented file.
local function _group_by_file(root, comments)
    ---@type sidecar._CommentedFile[]
    local files = {}

    ---@type table<string, sidecar._CommentedFile>
    local by_path = {}

    for _, item in ipairs(comments) do
        local file = by_path[item.path]

        if not file then
            file = { root = root, path = item.path, comments = {} }
            by_path[item.path] = file
            table.insert(files, file)
        end

        table.insert(file.comments, item)
    end

    return files
end

--- Group comments by severity, leaving out severities without comments.
---
---@param root string The repository root.
---@param comments sidecar.Comment[] The comments, in file and line order.
---@return sidecar._SeverityGroup[] # One entry per severity that has comments.
local function _group_by_severity(root, comments)
    local groups = {}

    for index, severity in ipairs(comment.SEVERITIES) do
        local matching = vim.tbl_filter(function(item)
            return comment.get_severity(item) == severity
        end, comments)

        if not vim.tbl_isempty(matching) then
            -- The tree sorts entries by path, so the index keeps the most important group first.
            table.insert(groups, { root = root, path = tostring(index), severity = severity, comments = matching })
        end
    end

    return groups
end

--- Get the lines of a comment range, e.g. `L5` or `L2-3`.
---
---@param item sidecar.Comment The comment.
---@return string # The range.
local function _format_range(item)
    return item.start_line == item.end_line and string.format("L%d", item.start_line)
        or string.format("L%d-%d", item.start_line, item.end_line)
end

---@type sidecar.SidebarView
M.VIEW = {
    name = "comments",

    build = function()
        local root, comments = comment.all()
        _ROOT = root

        local items = {}

        if root then
            items = _ORDER == "severity" and _group_by_severity(root, comments) or _group_by_file(root, comments)
        end

        local title = {
            { "Sidecar comments", "SidecarSidebarTitle" },
            { string.format("  %d", #comments), "SidecarChecklistStatus" },
        }

        if _ORDER == "severity" then
            table.insert(title, { " by severity", "SidecarChecklistStatus" })
        end

        return title, items, root
    end,

    format_file = function(item, name)
        local chunks = {}

        if item.severity then
            local label = item.severity:sub(1, 1):upper() .. item.severity:sub(2)
            table.insert(chunks, { label, comment.get_severity_highlight(item.comments[1]) or "SidecarComment" })
        else
            local icon = sidebar.icon(name, false)

            if icon then
                table.insert(chunks, icon)
            end

            table.insert(chunks, { name })
        end

        table.insert(chunks, { string.format(" %d", #item.comments), "SidecarChecklistStatus" })

        return chunks
    end,

    children = function(item)
        ---@type table<string, string[]|false> File path to its lines, or false when it does not exist.
        local lines_by_path = {}
        local children = {}

        for _, child in ipairs(item.comments) do
            if lines_by_path[child.path] == nil then
                lines_by_path[child.path] = comment.read_lines(item.root, child.path) or false
            end

            local stale = comment.is_stale(child, lines_by_path[child.path] or nil)
            local range = _format_range(child)

            -- Grouped by severity, the comments of several files are mixed, so name the file.
            if item.severity then
                range = vim.fs.basename(child.path) .. ":" .. range
            end

            table.insert(children, {
                chunks = {
                    {
                        range,
                        comment.get_severity_highlight(child) or (stale and "SidecarCommentStale" or "SidecarComment"),
                    },
                    { " " .. vim.split(child.body, "\n", { plain = true })[1], stale and "SidecarCommentStale" or nil },
                },
                target = { root = item.root, comment = child },
            })
        end

        return children
    end,

    open = function(target)
        -- A file or severity line opens its first comment.
        local item = target.comment or target.comments[1]

        vim.api.nvim_set_current_win(sidebar.target_window())
        vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(target.root, item.path)))

        local line = math.min(item.start_line, vim.api.nvim_buf_line_count(0))
        vim.api.nvim_win_set_cursor(0, { line, item.col - 1 })
    end,

    delete = function(target)
        -- A file or severity line holds several comments. Only a comment line deletes one.
        if target.comment then
            comment.delete(target.root, target.comment.id)
        end
    end,

    sort = function()
        _ORDER = _ORDER == "file" and "severity" or "file"
        sidebar.update("comments")
    end,

    find = function(bufnr)
        local name = vim.api.nvim_buf_get_name(bufnr)

        -- Grouped by severity, files have no line of their own to move to.
        if not _ROOT or name == "" or _ORDER ~= "file" then
            return nil
        end

        local path = vim.uv.fs_realpath(name) or name
        local prefix = _ROOT .. "/"

        return vim.startswith(path, prefix) and path:sub(#prefix + 1) or nil
    end,
}

--- List the comments by file again. Used by unit tests.
function M.reset()
    _ORDER = "file"
end

return M
