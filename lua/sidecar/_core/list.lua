--- Show `sidecar` lists in the sidebar, the quickfix list, folke/trouble.nvim, or the folke/snacks.nvim picker.

local M = {}

--- Create or replace a quickfix list.
---
--- If `id` still refers to a quickfix list, that list is updated in place.
--- Otherwise a new list is pushed onto the quickfix stack.
---
---@param id integer? The list to replace.
---@param title string The list title.
---@param items table[] The quickfix items. See `:help setqflist-what`.
---@param index integer? The item to select (1-based).
---@return integer # The id of the list.
function M.set(id, title, items, index)
    local what = { title = title, items = items, idx = index }

    if id and vim.fn.getqflist({ id = id }).id == id then
        what.id = id
        vim.fn.setqflist({}, "r", what)

        return id
    end

    vim.fn.setqflist({}, " ", what)

    return vim.fn.getqflist({ id = 0 }).id
end

--- Make the list `id` the current quickfix list.
---
---@param id integer The quickfix list id.
function M.make_current(id)
    local number = vim.fn.getqflist({ id = id, nr = 0 }).nr
    local current = vim.fn.getqflist({ nr = 0 }).nr

    if number == 0 or number == current then
        return
    end

    vim.cmd.chistory({ count = number, mods = { silent = true } })
end

--- Open the list `id` with the configured provider.
---
---@param id integer The quickfix list id.
---@param options sidecar.ListOptions How the providers show the list.
function M.open(id, options)
    M.make_current(id)

    local configuration = require("sidecar._core.configuration")
    local provider = configuration.DATA.checklist.provider

    if provider == "sidebar" then
        require("sidecar._core.sidebar").show(options.sidebar)

        return
    end

    local snacks_options = options.snacks

    if provider == "snacks" then
        local ok, snacks = pcall(require, "snacks")

        if not ok then
            vim.notify(
                'Sidecar: checklist.provider is "snacks" but folke/snacks.nvim is not installed.',
                vim.log.levels.ERROR
            )

            return
        end

        -- The picker reads the current quickfix list, which `make_current` selected above.
        local defaults = { title = vim.fn.getqflist({ id = id, title = 0 }).title, actions = {} }
        local user_options = configuration.DATA.checklist.snacks
        local merged = vim.tbl_deep_extend("force", defaults, snacks_options or {}, user_options)

        -- Run both `on_show` callbacks: ours first, then the user's, instead of letting the user's replace ours.
        local own_on_show = snacks_options and snacks_options.on_show
        local user_on_show = user_options.on_show

        if own_on_show and user_on_show then
            merged.on_show = function(picker)
                own_on_show(picker)
                user_on_show(picker)
            end
        end

        snacks.picker.qflist(merged)

        return
    end

    if provider == "trouble" then
        local ok, trouble = pcall(require, "trouble")

        if not ok then
            vim.notify(
                'Sidecar: checklist.provider is "trouble" but folke/trouble.nvim is not installed.',
                vim.log.levels.ERROR
            )

            return
        end

        trouble.open({ mode = "qflist" })

        return
    end

    vim.cmd.copen({ mods = { split = "botright" } })
end

return M
