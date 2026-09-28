--- Run before the unit tests so `plugin/` and `lua/` resolve from this repository.
---
--- Use absolute paths: some tests change the current directory.

local root = vim.fn.getcwd()

vim.opt.rtp:append(root)
package.path = table.concat({
    root .. "/lua/?.lua",
    root .. "/lua/?/init.lua",
    root .. "/spec/?.lua",
    package.path,
}, ";")

vim.cmd("runtime plugin/sidecar.lua")

-- The default vim.ui.select waits for typed input, which blocks headless tests. Cancel every
-- question, as if the user pressed `q`. Specs that test a question replace this and restore it.
---@diagnostic disable-next-line: duplicate-set-field
vim.ui.select = function(_, _, on_choice)
    on_choice(nil, nil)
end
