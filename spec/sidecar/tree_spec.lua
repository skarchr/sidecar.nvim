--- Make sure files are arranged into a directory tree like lazygit's file list.

local tree = require("sidecar._core.tree")

--- Describe the visible rows of a tree as `<indent><name>`, with a `/` after directories.
---
---@param paths string[] The file paths.
---@param collapsed table<string, boolean>? The collapsed directories.
---@return string[] # One string per row.
local function _draw(paths, collapsed)
    local items = vim.tbl_map(function(path)
        return { path = path }
    end, paths)

    return vim.tbl_map(function(row)
        return string.rep("  ", row.depth) .. row.node.name .. (row.node.kind == "directory" and "/" or "")
    end, tree.flatten(tree.build(items), collapsed or {}))
end

describe("tree", function()
    it("lists directories before files, each sorted by name", function()
        assert.same(
            { "b/", "  z.lua", "c/", "  y.lua", "a.lua", "d.lua" },
            _draw({ "d.lua", "c/y.lua", "a.lua", "b/z.lua" })
        )
    end)

    it("merges directories that only hold one directory", function()
        assert.same(
            { "lazyvim/.config/nvim/lua/", "  config/", "    keymaps.lua", "  plugins/", "    roslyn.lua" },
            _draw({ "lazyvim/.config/nvim/lua/config/keymaps.lua", "lazyvim/.config/nvim/lua/plugins/roslyn.lua" })
        )
    end)

    it("keeps the full path of merged directories", function()
        local nodes = tree.build({ { path = "a/b/c.lua" } })

        assert.equal("a/b", nodes[1].path)
        assert.equal("a/b/c.lua", nodes[1].children[1].path)
    end)

    it("does not merge a directory that also holds files", function()
        assert.same({ "a/", "  b/", "    c.lua", "  d.lua" }, _draw({ "a/b/c.lua", "a/d.lua" }))
    end)

    it("hides the contents of collapsed directories", function()
        assert.same(
            { "a/", "  b/", "  d.lua", "e.lua" },
            _draw({ "a/b/c.lua", "a/d.lua", "e.lua" }, { ["a/b"] = true })
        )
    end)
end)
