--- Look up buffers by name.

local M = {}

--- Find the buffer whose name is exactly `name`.
---
--- `bufnr()` takes a file pattern and accepts partial matches, so `a.lua` can find `a.lua.bak`
--- and `a[1].lua` can find `a1.lua`.
---
---@param name string The buffer name, e.g. an absolute file path.
---@return integer? # The buffer, or nil if there is none.
function M.find(name)
    if vim.fn.bufexists(name) == 0 then
        return nil
    end

    -- bufadd() returns the existing buffer and matches names the same way as bufexists().
    return vim.fn.bufadd(name)
end

return M
