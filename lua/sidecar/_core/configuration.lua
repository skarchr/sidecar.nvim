--- Load, merge, and store the settings of `sidecar`.

local M = {}

---@type sidecar.ResolvedConfiguration
M.DEFAULTS = {
    checklist = {
        provider = "sidebar",
        stage_reviewed = false,
        rename_threshold = 50,
        sidebar = {
            position = "right",
            width = 40,
            mark_position = "right",
            pending_mark = "dash",
            keys = {
                down = { "j", "<Down>" },
                up = { "k", "<Up>" },
                open = { "<CR>", "l", "<Right>" },
                collapse = { "h", "<Left>" },
                toggle_collapse_all = "Z",
                toggle_reviewed = "<Space>",
                delete = "d",
                sort = "s",
                refresh = "R",
                search = "/",
                close = "q",
            },
        },
        snacks = {},
    },
    diff = {
        debounce_ms = 150,
    },
    search = {
        -- Unset: search where `checklist.provider` shows lists. Or a function that gets a `sidecar.SearchRequest`.
        provider = nil,
        mode = "files",
        include = { added = true, removed = true, unchanged = true },
        case = "smart",
        snacks = {},
        sidebar = {
            keys = {
                open = "<CR>",
                next = { "<C-n>", "<Down>" },
                prev = { "<C-p>", "<Up>" },
                toggle_mode = "<C-g>",
                toggle_added = "<A-a>",
                toggle_removed = "<A-r>",
                toggle_unchanged = "<A-u>",
                focus_list = "<Esc>",
                close = "<C-c>",
            },
        },
    },
    comment = {
        border = "rounded",
        width = 80,
        height = 6,
        summary_height = 20,
        sign = "c",
        summary_prompt = "done",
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
--- Warns about invalid settings, so a typo is not silently ignored. `:checkhealth sidecar` reports the same.
---
---@param data sidecar.Configuration? Partial settings from the user.
function M.set_data(data)
    M.DATA = M.resolve_data(data)
    _INITIALIZED = true

    local issues = require("sidecar.health").get_issues(M.DATA)

    if not vim.tbl_isempty(issues) then
        vim.notify(
            "Sidecar: Invalid configuration. See :checkhealth sidecar.\n" .. table.concat(issues, "\n"),
            vim.log.levels.WARN
        )
    end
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
    local resolved = vim.tbl_deep_extend("force", M.DEFAULTS, data or {})

    -- A list of keys replaces the default list. vim.tbl_deep_extend can merge the two lists by index.
    for _, section in ipairs({ "checklist", "search" }) do
        local keys = vim.tbl_get(data or {}, section, "sidebar", "keys")
        local resolved_keys = vim.tbl_get(resolved, section, "sidebar", "keys")

        if type(keys) == "table" and type(resolved_keys) == "table" then
            for name, lhs in pairs(keys) do
                resolved_keys[name] = lhs
            end
        end
    end

    return resolved
end

--- Forget the current settings. Used by unit tests.
function M.reset()
    ---@diagnostic disable-next-line: missing-fields
    M.DATA = {}
    _INITIALIZED = false
end

return M
