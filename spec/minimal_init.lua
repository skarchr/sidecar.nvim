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
