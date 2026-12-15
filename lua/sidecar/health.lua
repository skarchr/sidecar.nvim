--- The checks of `:checkhealth sidecar`: the user's configuration and environment.

local M = {}

local _PROVIDERS = { sidebar = true, quickfix = true, trouble = true, snacks = true }
local _SUMMARY_PROMPTS = { done = true, export = true, never = true }
local _SEARCH_CHANGES = { "added", "removed", "unchanged" }
local _SIDEBAR_KEYS = {
    "down",
    "up",
    "open",
    "collapse",
    "toggle_collapse_all",
    "toggle_reviewed",
    "delete",
    "sort",
    "refresh",
    "search",
    "close",
}
local _SEARCH_KEYS = {
    "open",
    "next",
    "prev",
    "toggle_mode",
    "toggle_added",
    "toggle_removed",
    "toggle_unchanged",
    "focus_list",
    "close",
}

--- Check that `value` is a whole number of at least `minimum`.
---
---@param value any The value to check.
---@param minimum integer The smallest allowed value.
---@return boolean # True if `value` is valid.
local function _is_integer_at_least(value, minimum)
    return type(value) == "number" and value == math.floor(value) and value >= minimum
end

--- Check that `value` is a key: a non-empty string.
---
---@param value any The value to check.
---@return boolean # True if `value` is a key.
local function _is_key(value)
    return type(value) == "string" and value ~= ""
end

--- Check that `value` is a sidebar key setting: a key, a non-empty list of keys, or false.
---
---@param value any The value to check.
---@return boolean # True if `value` is valid.
local function _is_key_setting(value)
    if value == false or _is_key(value) then
        return true
    end

    return type(value) == "table" and vim.islist(value) and not vim.tbl_isempty(value) and vim.iter(value):all(_is_key)
end

--- Check `data` for mistakes.
---
---@param data table The resolved configuration to inspect.
---@return string[] # Every issue found. Empty means the configuration is valid.
function M.get_issues(data)
    local issues = {}

    local function add(name, value, expected)
        table.insert(issues, string.format("%s: expected %s, got %s.", name, expected, vim.inspect(value)))
    end

    --- Check a table of keys: known action names, each with a key setting.
    ---
    ---@param name string The option, e.g. `"checklist.sidebar.keys"`.
    ---@param keys any The value of the option.
    ---@param actions string[] The action names it accepts.
    local function check_keys(name, keys, actions)
        if type(keys) ~= "table" then
            add(name, keys, "a table of keys")

            return
        end

        for action, lhs in pairs(keys) do
            if not vim.list_contains(actions, action) then
                add(name, action, "one of " .. table.concat(actions, ", "))
            elseif not _is_key_setting(lhs) then
                add(name .. "." .. action, lhs, "a key, a list of keys, or false")
            end
        end
    end

    -- The checks below read into every section, so stop at a section that is not a table.
    for _, section in ipairs({ "checklist", "diff", "search", "comment", "export" }) do
        if type(data[section]) ~= "table" then
            add(section, data[section], "a table")
        end
    end

    if not vim.tbl_isempty(issues) then
        return issues
    end

    local provider = data.checklist.provider

    if not _PROVIDERS[provider] then
        add("checklist.provider", provider, '"sidebar", "quickfix", "trouble", or "snacks"')
    end

    if type(data.checklist.stage_reviewed) ~= "boolean" then
        add("checklist.stage_reviewed", data.checklist.stage_reviewed, "a boolean")
    end

    local threshold = data.checklist.rename_threshold

    if not (_is_integer_at_least(threshold, 1) and threshold <= 100) then
        add("checklist.rename_threshold", threshold, "an integer from 1 to 100")
    end

    local sidebar = data.checklist.sidebar

    if type(sidebar) ~= "table" then
        add("checklist.sidebar", sidebar, "a table")
    else
        if sidebar.position ~= "left" and sidebar.position ~= "right" then
            add("checklist.sidebar.position", sidebar.position, '"left" or "right"')
        end

        if not _is_integer_at_least(sidebar.width, 10) then
            add("checklist.sidebar.width", sidebar.width, "an integer >= 10")
        end

        if sidebar.mark_position ~= "left" and sidebar.mark_position ~= "right" then
            add("checklist.sidebar.mark_position", sidebar.mark_position, '"left" or "right"')
        end

        if not vim.list_contains({ "dash", "hunks", "progress" }, sidebar.pending_mark) then
            add("checklist.sidebar.pending_mark", sidebar.pending_mark, '"dash", "hunks", or "progress"')
        end

        check_keys("checklist.sidebar.keys", sidebar.keys, _SIDEBAR_KEYS)
    end

    if type(data.checklist.snacks) ~= "table" then
        add("checklist.snacks", data.checklist.snacks, "a table of snacks picker options")
    end

    if not _is_integer_at_least(data.diff.debounce_ms, 0) then
        add("diff.debounce_ms", data.diff.debounce_ms, "an integer >= 0")
    end

    local search = data.search
    local search_provider = search.provider

    if
        search_provider ~= nil
        and search_provider ~= "sidebar"
        and search_provider ~= "quickfix"
        and search_provider ~= "snacks"
        and type(search_provider) ~= "function"
    then
        add("search.provider", search_provider, 'nil, "sidebar", "quickfix", "snacks", or a function')
    end

    if search.mode ~= "files" and search.mode ~= "grep" then
        add("search.mode", search.mode, '"files" or "grep"')
    end

    local include = search.include

    if type(include) ~= "table" then
        add("search.include", include, "a table with added, removed, and unchanged booleans")
    else
        for name, value in pairs(include) do
            if not vim.list_contains(_SEARCH_CHANGES, name) then
                add("search.include", name, "one of " .. table.concat(_SEARCH_CHANGES, ", "))
            elseif type(value) ~= "boolean" then
                add("search.include." .. name, value, "a boolean")
            end
        end

        if include.added ~= true and include.removed ~= true and include.unchanged ~= true then
            table.insert(
                issues,
                "search.include: expected at least one of added, removed, and unchanged to be true."
            )
        end
    end

    if not vim.list_contains({ "smart", "ignore", "match" }, search.case) then
        add("search.case", search.case, '"smart", "ignore", or "match"')
    end

    if type(search.snacks) ~= "table" then
        add("search.snacks", search.snacks, "a table of snacks picker options")
    end

    if type(search.sidebar) ~= "table" then
        add("search.sidebar", search.sidebar, "a table")
    else
        check_keys("search.sidebar.keys", search.sidebar.keys, _SEARCH_KEYS)
    end

    local border = data.comment.border

    if type(border) ~= "string" and type(border) ~= "table" then
        add("comment.border", border, "a string or a list of strings")
    end

    if not _is_integer_at_least(data.comment.width, 20) then
        add("comment.width", data.comment.width, "an integer >= 20")
    end

    if not _is_integer_at_least(data.comment.height, 1) then
        add("comment.height", data.comment.height, "an integer >= 1")
    end

    if not _is_integer_at_least(data.comment.summary_height, 1) then
        add("comment.summary_height", data.comment.summary_height, "an integer >= 1")
    end

    local sign = data.comment.sign

    if sign ~= false and (type(sign) ~= "string" or not vim.list_contains({ 1, 2 }, vim.fn.strdisplaywidth(sign))) then
        add("comment.sign", sign, "false or a string 1 or 2 cells wide")
    end

    if not _SUMMARY_PROMPTS[data.comment.summary_prompt] then
        add("comment.summary_prompt", data.comment.summary_prompt, '"done", "export", or "never"')
    end

    local header = data.export.header

    if type(header) ~= "table" then
        add("export.header", header, "a table with review and notes strings")
    else
        for _, lens in ipairs({ "review", "notes" }) do
            if type(header[lens]) ~= "string" then
                add("export.header." .. lens, header[lens], "a string")
            end
        end
    end

    if type(data.export.include_snippet) ~= "boolean" then
        add("export.include_snippet", data.export.include_snippet, "a boolean")
    end

    local register = data.export.register

    if type(register) ~= "string" or vim.fn.strchars(register) ~= 1 then
        add("export.register", register, 'a register name, like "+" or "a"')
    end

    return issues
end

--- Report the health of `sidecar` to `:checkhealth`.
function M.check()
    vim.health.start("sidecar environment")

    if vim.fn.has("nvim-0.10") == 1 then
        vim.health.ok("Neovim 0.10 or newer.")
    else
        vim.health.error("sidecar needs Neovim 0.10 or newer.")
    end

    if vim.fn.executable("git") == 1 then
        vim.health.ok('"git" is installed.')
    else
        vim.health.error('"git" is not on your PATH. sidecar cannot find changed files without it.')
    end

    vim.health.start("sidecar configuration")

    local configuration = require("sidecar._core.configuration")
    configuration.initialize_data_if_needed()

    if configuration.DATA.checklist.provider == "sidebar" then
        if
            rawget(_G, "MiniIcons")
            or not vim.tbl_isempty(vim.api.nvim_get_runtime_file("lua/nvim-web-devicons.lua", false))
        then
            vim.health.ok("The sidebar shows file icons.")
        else
            vim.health.info("Install echasnovski/mini.icons or nvim-web-devicons to show file icons in the sidebar.")
        end
    end

    if configuration.DATA.checklist.provider == "trouble" then
        if not vim.tbl_isempty(vim.api.nvim_get_runtime_file("lua/trouble/init.lua", false)) then
            vim.health.ok("folke/trouble.nvim is installed.")
        else
            vim.health.error('checklist.provider is "trouble" but folke/trouble.nvim is not installed.')
        end
    end

    local has_snacks = not vim.tbl_isempty(vim.api.nvim_get_runtime_file("lua/snacks/picker/init.lua", false))

    if configuration.DATA.checklist.provider == "snacks" then
        if has_snacks then
            vim.health.ok("folke/snacks.nvim is installed.")
        else
            vim.health.error('checklist.provider is "snacks" but folke/snacks.nvim is not installed.')
        end
    elseif configuration.DATA.search.provider == "snacks" and not has_snacks then
        vim.health.error('search.provider is "snacks" but folke/snacks.nvim is not installed.')
    end

    local issues = M.get_issues(configuration.DATA)

    if vim.tbl_isempty(issues) then
        vim.health.ok("Your configuration is valid.")

        return
    end

    for _, issue in ipairs(issues) do
        vim.health.error(issue)
    end
end

return M
