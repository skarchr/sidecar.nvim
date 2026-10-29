--- Show search results in a quickfix list, or in folke/trouble.nvim when the checklist is shown there.
---
--- A quickfix list cannot filter as you type, so each search is one query: given with the command, or
--- asked for. Each line starts with what happened to it: `+` added, `-` removed, `=` unchanged.

local configuration = require("sidecar._core.configuration")
local list = require("sidecar._core.list")

local M = {}

--- The mark in front of the text of each line.
---@type table<sidecar.SearchChange, string>
M.MARKS = { added = "+", removed = "-", unchanged = "=" }

---@type integer? The quickfix list of the last search. The next search replaces it.
local _LIST_ID = nil

--- Build the quickfix items of the files whose path fuzzy-matches `query`.
---
---@param request sidecar.SearchRequest The search.
---@param query string The text to match.
---@return table[] # The quickfix items, in checklist order.
local function _get_file_items(request, query)
    local files = request.files()
    local matched = {}

    for _, path in
        ipairs(vim.fn.matchfuzzy(
            vim.tbl_map(function(file)
                return file.path
            end, files),
            query
        ))
    do
        matched[path] = true
    end

    local items = {}

    for _, file in ipairs(files) do
        if matched[file.path] then
            table.insert(items, {
                filename = file.filename,
                bufnr = file.bufnr,
                lnum = file.lnum,
                col = 1,
                text = file.status,
            })
        end
    end

    return items
end

--- Build the quickfix items of the lines that contain `query`.
---
---@param request sidecar.SearchRequest The search.
---@param query string The text to find, as plain text.
---@return table[] # The quickfix items, in checklist and line order.
local function _get_line_items(request, query)
    local items = {}

    for _, line in ipairs(request.lines()) do
        local column = request.find(line.text, query)

        if column then
            table.insert(items, {
                filename = line.filename,
                bufnr = line.bufnr,
                lnum = line.lnum,
                -- A removed line is a virtual line: the cursor can only go to the line it is drawn next to.
                col = line.change == "removed" and line.filename and 1 or column,
                text = M.MARKS[line.change] .. " " .. line.text,
            })
        end
    end

    return items
end

--- Show the quickfix list, the way the checklist is shown.
local function _open_list()
    if configuration.DATA.checklist.provider == "trouble" then
        local ok, trouble = pcall(require, "trouble")

        if not ok then
            vim.notify(
                'Sidecar search: checklist.provider is "trouble" but folke/trouble.nvim is not installed.',
                vim.log.levels.ERROR
            )

            return
        end

        trouble.open({ mode = "qflist" })

        return
    end

    vim.cmd.copen({ mods = { split = "botright" } })
end

--- Fill the search list with the matches of `query` and show it.
---
---@param request sidecar.SearchRequest The search.
---@param query string The text to find.
local function _show(request, query)
    local is_files = request.mode == "files"
    local items = is_files and _get_file_items(request, query) or _get_line_items(request, query)

    if vim.tbl_isempty(items) then
        vim.notify(
            string.format('Sidecar search: No changed %s match "%s".', is_files and "files" or "lines", query),
            vim.log.levels.INFO
        )

        return
    end

    _LIST_ID = list.set(_LIST_ID, string.format('Sidecar search: "%s"', query), items, 1)
    list.make_current(_LIST_ID)
    _open_list()
end

--- Search with the request's query, or ask for one.
---
---@param request sidecar.SearchRequest The search.
function M.open(request)
    if request.query and request.query ~= "" then
        _show(request, request.query)

        return
    end

    vim.ui.input({ prompt = request.mode == "files" and "Find changed files: " or "Grep changes: " }, function(query)
        -- Nil means cancelled. An empty query would match every line.
        if query and query ~= "" then
            _show(request, query)
        end
    end)
end

--- Forget the search list. Used by unit tests.
function M.reset()
    _LIST_ID = nil
end

return M
