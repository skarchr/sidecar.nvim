--- Show the review comments in the sidebar: the commented files as a tree, each with its comments.

local comment = require("sidecar._commands.comment.runner")
local sidebar = require("sidecar._core.sidebar")

local M = {}

---@class sidecar._CommentedFile
---    One file in the comments view.
---@field root string The repository root.
---@field path string The file path relative to `root`.
---@field comments sidecar.Comment[] The comments of the file, in line order.

---@class sidecar._CommentTarget
---    What a comment line in the sidebar opens.
---@field root string The repository root.
---@field comment sidecar.Comment The comment.

---@type string? The repository root of the last build.
local _ROOT = nil

---@type sidecar.SidebarView
M.VIEW = {
    name = "comments",

    build = function()
        local root, comments = comment.all()
        _ROOT = root

        ---@type sidecar._CommentedFile[]
        local files = {}

        ---@type table<string, sidecar._CommentedFile>
        local by_path = {}

        for _, item in ipairs(root and comments or {}) do
            local file = by_path[item.path]

            if not file then
                file = { root = assert(root), path = item.path, comments = {} }
                by_path[item.path] = file
                table.insert(files, file)
            end

            table.insert(file.comments, item)
        end

        local title = {
            { "Sidecar comments", "SidecarSidebarTitle" },
            { string.format("  %d", #comments), "SidecarChecklistStatus" },
        }

        return title, files, root
    end,

    format_file = function(file, name)
        local chunks = {}
        local icon = sidebar.icon(name, false)

        if icon then
            table.insert(chunks, icon)
        end

        table.insert(chunks, { name })
        table.insert(chunks, { string.format(" %d", #file.comments), "SidecarChecklistStatus" })

        return chunks
    end,

    children = function(file)
        local lines = comment.read_lines(file.root, file.path)
        local children = {}

        for _, item in ipairs(file.comments) do
            local stale = comment.is_stale(item, lines)
            local range = item.start_line == item.end_line and string.format("L%d", item.start_line)
                or string.format("L%d-%d", item.start_line, item.end_line)

            table.insert(children, {
                chunks = {
                    { range, stale and "SidecarCommentStale" or "SidecarComment" },
                    { " " .. vim.split(item.body, "\n", { plain = true })[1], stale and "SidecarCommentStale" or nil },
                },
                target = { root = file.root, comment = item },
            })
        end

        return children
    end,

    open = function(target)
        -- A file line opens its first comment.
        local item = target.comment or target.comments[1]

        vim.api.nvim_set_current_win(sidebar.target_window())
        vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(target.root, item.path)))

        local line = math.min(item.start_line, vim.api.nvim_buf_line_count(0))
        vim.api.nvim_win_set_cursor(0, { line, item.col - 1 })
    end,

    find = function(bufnr)
        local name = vim.api.nvim_buf_get_name(bufnr)

        if not _ROOT or name == "" then
            return nil
        end

        local path = vim.uv.fs_realpath(name) or name
        local prefix = _ROOT .. "/"

        return vim.startswith(path, prefix) and path:sub(#prefix + 1) or nil
    end,
}

return M
