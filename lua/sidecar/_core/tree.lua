--- Arrange files with repository-relative paths into a directory tree, like lazygit's file list.

local M = {}

--- Sort the children of a directory: directories first, then files, each by name.
---
---@param nodes sidecar.TreeNode[] The children to sort in place.
local function _sort(nodes)
    table.sort(nodes, function(left, right)
        if left.kind ~= right.kind then
            return left.kind == "directory"
        end

        return left.name < right.name
    end)
end

--- Sort a directory and merge chains of directories that only hold one directory,
--- e.g. `a` > `b` > `c` becomes `a/b/c`.
---
---@param nodes sidecar.TreeNode[] The children of a directory. Changed in place.
local function _finish(nodes)
    for _, node in ipairs(nodes) do
        if node.kind == "directory" then
            while #node.children == 1 and node.children[1].kind == "directory" do
                local child = node.children[1]
                node.name = node.name .. "/" .. child.name
                node.path = child.path
                node.children = child.children
            end

            _finish(node.children)
        end
    end

    _sort(nodes)
end

--- Build a directory tree from files.
---
---@param items { path: string }[] The files. `path` is relative to the repository root.
---@return sidecar.TreeNode[] # The top-level directories and files.
function M.build(items)
    ---@type sidecar.TreeNode[]
    local nodes = {}

    ---@type table<string, sidecar.TreeNode> Directory path to its node.
    local directories = {}

    for _, item in ipairs(items) do
        local parts = vim.split(item.path, "/", { plain = true })
        local children = nodes

        for index = 1, #parts - 1 do
            local path = table.concat(parts, "/", 1, index)
            local directory = directories[path]

            if not directory then
                directory = { kind = "directory", name = parts[index], path = path, children = {} }
                directories[path] = directory
                table.insert(children, directory)
            end

            children = assert(directory.children)
        end

        table.insert(children, { kind = "file", name = parts[#parts], path = item.path, item = item })
    end

    _finish(nodes)

    return nodes
end

--- The guide lines drawn before each node, like the folke/snacks.nvim explorer.
M.GUIDES = { vertical = "│ ", middle = "├╴", last = "└╴", blank = "  " }

--- Get the guide of a node: `├╴`, or `└╴` for the last node of its directory.
---
---@param indent string The guides of the directories above the node.
---@param last boolean True for the last node of its directory.
---@return string # The guide to draw before the node.
function M.guide(indent, last)
    return indent .. (last and M.GUIDES.last or M.GUIDES.middle)
end

--- List the visible nodes of a tree from top to bottom.
---
---@param nodes sidecar.TreeNode[] The tree from `build()`.
---@param collapsed table<string, boolean> The paths of directories whose children are hidden.
---@param depth integer? The depth of `nodes`. Defaults to 0.
---@param indent string? The guides of the directories above `nodes`. Defaults to none.
---@param rows sidecar.TreeRow[]? Filled and returned. Used by recursion.
---@return sidecar.TreeRow[] # Each visible node with its depth and guides.
function M.flatten(nodes, collapsed, depth, indent, rows)
    depth = depth or 0
    indent = indent or ""
    rows = rows or {}

    for index, node in ipairs(nodes) do
        local last = index == #nodes
        local children_indent = indent .. (last and M.GUIDES.blank or M.GUIDES.vertical)

        table.insert(rows, {
            node = node,
            depth = depth,
            guide = M.guide(indent, last),
            children_indent = children_indent,
        })

        if node.kind == "directory" and not collapsed[node.path] then
            M.flatten(assert(node.children), collapsed, depth + 1, children_indent, rows)
        end
    end

    return rows
end

return M
