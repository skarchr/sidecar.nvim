--- Search the changes in the folke/snacks.nvim picker, as you type.
---
--- Files mode is the picker's own fuzzy filter over the changed paths. Grep mode is a "live" picker:
--- the finder matches the typed text as plain text, so snacks' search syntax does not apply there.
--- `<C-g>` switches the mode and keeps the typed text. `<A-a>`, `<A-r>`, and `<A-u>` show or hide
--- added, removed, and unchanged lines, and the title has a badge for each kind that is shown.

local checklist = require("sidecar._commands.checklist.runner")
local configuration = require("sidecar._core.configuration")

local M = {}

--- The snacks source name. Searching again while the picker is open closes it, like other snacks pickers.
M.SOURCE = "sidecar_search"

--- The kinds of lines, in the order of their badges.
---@type sidecar.SearchChange[]
local _CHANGES = { "added", "removed", "unchanged" }

--- The mark in front of each line.
---@type table<sidecar.SearchChange, sidecar.Chunk>
local _MARKS = {
    added = { "+ ", "SidecarSidebarAdded" },
    removed = { "- ", "SidecarSidebarDeleted" },
    unchanged = { "= ", "SidecarChecklistPending" },
}

--- Convert a search item into a snacks item.
---
---@param item sidecar.SearchItem The file or line.
---@param root string The repository root.
---@return table # The snacks item. The search item is kept as `sidecar`.
local function _to_snacks_item(item, root)
    return {
        text = item.kind == "file" and item.path or item.text,
        file = item.path,
        cwd = root,
        -- A deleted file only exists in its scratch buffer.
        buf = item.bufnr,
        pos = { item.lnum, 0 },
        sidecar = item,
    }
end

--- Draw a file as `<mark> <icon><path> <status>`, like the checklist picker, and a line as
--- `<+|-|=> <icon><path>:<line> <text>` with the match highlighted.
---
---@param item table The snacks item.
---@param picker table The snacks picker.
---@return table[] # The snacks highlight chunks.
local function _format(item, picker)
    local snacks = require("snacks")
    local search_item = item.sidecar

    require("sidecar._core.highlight").define()

    if search_item.kind == "file" then
        -- Drop the position so snacks does not show the first changed line after the path.
        local file = vim.tbl_extend("force", {}, item)
        file.pos = nil

        local chunks = search_item.reviewed and { { "✓ ", "SidecarChecklistReviewed" } }
            or { { "— ", "SidecarChecklistPending" } }
        vim.list_extend(chunks, snacks.picker.format.filename(file, picker))
        table.insert(chunks, { search_item.status, "SidecarChecklistStatus" })

        return chunks
    end

    local chunks = { _MARKS[search_item.change] }
    vim.list_extend(chunks, snacks.picker.format.filename(item, picker))

    local text = search_item.text
    local first, last = item.match[1], item.match[2]
    table.insert(chunks, { text:sub(1, first - 1) })
    table.insert(chunks, { text:sub(first, last), "SnacksPickerMatch" })
    table.insert(chunks, { text:sub(last + 1) })

    return chunks
end

--- Show a badge in the title for each kind of line grep mode shows, and none in files mode.
---
---@param opts table The picker options. Snacks draws a badge for each `toggles` option that is true.
---@param include sidecar.SearchInclude The lines grep mode shows.
local function _set_badges(opts, include)
    for _, change in ipairs(_CHANGES) do
        opts[change] = opts.live and include[change] or false
    end
end

--- Show or hide one kind of line in grep mode, but never the last one shown: grep would then match nothing.
---
---@param picker table The snacks picker.
---@param include sidecar.SearchInclude The lines grep mode shows. Changed in place.
---@param change sidecar.SearchChange The kind of line.
local function _toggle_change(picker, include, change)
    local shown = #vim.tbl_filter(function(name)
        return include[name]
    end, _CHANGES)

    if not picker.opts.live or (include[change] and shown == 1) then
        return
    end

    include[change] = not include[change]
    _set_badges(picker.opts, include)
    picker:find()
end

--- Build the picker options of a search.
---
---@param request sidecar.SearchRequest The search.
---@return table # The `snacks.picker.Config`.
function M.options(request)
    local include = vim.deepcopy(request.include)
    local grep = request.mode == "grep"

    --- The keys of the input and list windows.
    local keys = {
        ["<c-g>"] = { "sidecar_toggle_mode", mode = { "i", "n" } },
        ["<a-a>"] = { "sidecar_toggle_added", mode = { "i", "n" } },
        -- Replaces `toggle_regex`: grep mode always matches plain text.
        ["<a-r>"] = { "sidecar_toggle_removed", mode = { "i", "n" } },
        ["<a-u>"] = { "sidecar_toggle_unchanged", mode = { "i", "n" } },
    }

    local options = {
        source = M.SOURCE,
        title = request.title,
        cwd = request.root,
        live = grep,
        supports_live = true,
        search = grep and request.query or nil,
        pattern = not grep and request.query or nil,
        toggles = { added = "+", removed = "-", unchanged = "=" },
        finder = function(opts, ctx)
            if not opts.live then
                return vim.tbl_map(function(file)
                    return _to_snacks_item(file, request.root)
                end, request.files())
            end

            local query = ctx.filter.search

            -- An empty query would match every line, like snacks' own grep.
            if query == "" then
                return {}
            end

            local items = {}

            for _, line in ipairs(request.lines(include)) do
                local column = request.find(line.text, query)

                if column then
                    local item = _to_snacks_item(line, request.root)
                    item.match = { column, column + #query - 1 }
                    table.insert(items, item)
                end
            end

            return items
        end,
        format = _format,
        preview = function(ctx)
            local item = ctx.item.sidecar

            if item.bufnr then
                return require("snacks").picker.preview.file(ctx)
            end

            return checklist.preview_snacks_file(ctx, request.root, request.base, item.path)
        end,
        confirm = function(picker, item)
            picker:close()

            if item then
                request.open(item.sidecar)
            end
        end,
        actions = {
            --- Switch between files and grep, keeping the typed text.
            ---
            ---@param picker table The snacks picker.
            sidecar_toggle_mode = function(picker)
                local text = picker.input:get()
                picker.opts.live = not picker.opts.live
                _set_badges(picker.opts, include)

                if picker.opts.live then
                    picker.input:set("", text)
                else
                    picker.input:set(text, "")
                end

                picker:find()
            end,
            sidecar_toggle_added = function(picker)
                _toggle_change(picker, include, "added")
            end,
            sidecar_toggle_removed = function(picker)
                _toggle_change(picker, include, "removed")
            end,
            sidecar_toggle_unchanged = function(picker)
                _toggle_change(picker, include, "unchanged")
            end,
        },
        win = { input = { keys = keys }, list = { keys = keys } },
    }

    _set_badges(options, include)

    return vim.tbl_deep_extend("force", options, configuration.DATA.search.snacks)
end

--- Search in the snacks picker.
---
---@param request sidecar.SearchRequest The search.
function M.open(request)
    local ok, snacks = pcall(require, "snacks")

    if not ok then
        vim.notify(
            "Sidecar search: The snacks search needs folke/snacks.nvim, which is not installed.",
            vim.log.levels.ERROR
        )

        return
    end

    snacks.picker.pick(M.options(request))
end

return M
