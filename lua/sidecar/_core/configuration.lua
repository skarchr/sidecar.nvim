--- Load, merge, and store the settings of `sidecar`.

local M = {}

---@type sidecar.ResolvedConfiguration
M.DEFAULTS = {
    checklist = {
        provider = "sidebar",
        stage_reviewed = false,
        sidebar = {
            position = "right",
            width = 40,
            keys = {
                open = "<CR>",
                toggle_reviewed = "<Space>",
                refresh = "R",
                close = "q",
            },
        },
        snacks = {},
    },
    diff = {
        debounce_ms = 150,
    },
    comment = {
        border = "rounded",
        width = 80,
        height = 6,
        sign = "c",
    },
    export = {
        header = {
            review = "Please address these review comments:",
            notes = "Notes on things to improve:",
        },
        include_snippet = false,
        register = "+",
    },
}

---@type sidecar.ResolvedConfiguration
---@diagnostic disable-next-line: missing-fields Filled by `initialize_data_if_needed()`.
M.DATA = {}

local _INITIALIZED = false

--- Merge `data` over the defaults and store the result.
---
---@param data sidecar.Configuration? Partial settings from the user.
function M.set_data(data)
    M.DATA = M.resolve_data(data)
    _INITIALIZED = true
end

--- Load `vim.g.sidecar_configuration` the first time the plugin is used.
function M.initialize_data_if_needed()
    if _INITIALIZED then
        return
    end

    M.set_data(vim.g.sidecar_configuration)
end

--- Combine `data` with the default settings.
---
---@param data sidecar.Configuration? Partial settings. Missing keys use defaults.
---@return sidecar.ResolvedConfiguration # The complete settings.
function M.resolve_data(data)
    return vim.tbl_deep_extend("force", M.DEFAULTS, data or {})
end

--- Forget the current settings. Used by unit tests.
function M.reset()
    ---@diagnostic disable-next-line: missing-fields
    M.DATA = {}
    _INITIALIZED = false
end

return M
