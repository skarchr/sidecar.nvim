--- Search the changes in the sidebar, like the folke/snacks.nvim explorer: an input box over the top of
--- the sidebar, titled with the mode and a badge for each kind of line, with a `>` prompt and a counter.
--- The sidebar lists what matches below it, as a tree:
---
---   files  The changed files whose path fuzzily matches the typed text, the matched letters highlighted.
---   grep   The files that have lines with the typed text, as plain text, each line under its file.

local checklist_view = require("sidecar._commands.checklist.sidebar")
local configuration = require("sidecar._core.configuration")
local sidebar = require("sidecar._core.sidebar")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_search")

--- The lines the input box covers at the top of the sidebar: its two borders and the input line.
local _HEADER = 3

---@class sidecar._SidebarSearch
---    The search the sidebar shows.
---@field request sidecar.SearchRequest
---@field mode sidecar.SearchMode
---@field include sidecar.SearchInclude Which lines grep mode shows. A copy that the toggles change.
---@field query string The typed text.
---@field previous sidecar.SidebarView? The view shown before the search, shown again when it ends.
---@field files sidecar.SearchFile[]? The changed files, read on first use.
---@field positions table<string, integer[]> Files mode: each matched path to its matched characters (0-based).
---@field matches table<string, sidecar._SidebarMatch[]> Grep mode: each path to its matching lines.
---@field shown integer The files or lines that match, for the counter.
---@field total integer The files or lines searched, for the counter.
---@field group integer The autocommand group of the input.
---@field window integer? The input window.
---@field bufnr integer? The input buffer.

---@class sidecar._SidebarMatch
---    A line that has the typed text.
---@field line sidecar.SearchLine
---@field first integer The 1-based byte where the match starts.

---@type sidecar._SidebarSearch?
local _STATE = nil

--- The mark in front of each line in grep mode.
---@type table<sidecar.SearchChange, sidecar.Chunk>
local _MARKS = {
    added = { "+ ", "SidecarSidebarAdded" },
    removed = { "- ", "SidecarSidebarDeleted" },
    unchanged = { "= ", "SidecarChecklistPending" },
}

--- The badge of each kind of line in the title, in order.
---@type { [1]: sidecar.SearchChange, [2]: string }[]
local _BADGES = { { "added", "+" }, { "removed", "-" }, { "unchanged", "=" } }

--- Get the changed files of the search, reading them on first use.
---
---@param state sidecar._SidebarSearch The search.
---@return sidecar.SearchFile[] # The files.
local function _get_files(state)
    state.files = state.files or state.request.files()

    return state.files
end

--- Keep the files whose path fuzzily matches the typed text, like the snacks picker.
---
---@param state sidecar._SidebarSearch The search. Its counts and matched characters are updated.
---@return sidecar.SearchFile[] # The matching files.
local function _find_files(state)
    local files = _get_files(state)
    state.total = #files
    state.positions = {}

    if state.query == "" then
        state.shown = #files

        return files
    end

    local paths = vim.tbl_map(function(file)
        return file.path
    end, files)
    local found = vim.fn.matchfuzzypos(paths, state.query)

    for index, path in ipairs(found[1]) do
        state.positions[path] = found[2][index]
    end

    -- The tree sorts the files by path, so the order of the matches does not matter.
    local matching = vim.tbl_filter(function(file)
        return state.positions[file.path] ~= nil
    end, files)
    state.shown = #matching

    return matching
end

--- Find the lines that have the typed text, and keep the files they are in.
---
---@param state sidecar._SidebarSearch The search. Its counts and matches are updated.
---@return sidecar.SearchFile[] # The files with matching lines.
local function _find_lines(state)
    local lines = state.request.lines(state.include)
    state.total = #lines
    state.shown = 0
    state.matches = {}

    -- Like the snacks grep, nothing matches before something is typed.
    if state.query ~= "" then
        for _, line in ipairs(lines) do
            local first = state.request.find(line.text, state.query)

            if first then
                state.matches[line.path] = state.matches[line.path] or {}
                table.insert(state.matches[line.path], { line = line, first = first })
                state.shown = state.shown + 1
            end
        end
    end

    return vim.tbl_filter(function(file)
        return state.matches[file.path] ~= nil
    end, _get_files(state))
end

--- Split text into chunks, with the characters that matched highlighted.
---
---@param text string The text.
---@param positions integer[] The matched characters, 0-based, counted from `offset` characters before `text`.
---@param offset integer The characters before `text` in the matched string, e.g. the directory of a file.
---@return sidecar.Chunk[] # The chunks.
local function _highlight_characters(text, positions, offset)
    local matched = {}

    for _, position in ipairs(positions) do
        matched[position - offset] = true
    end

    local chunks = {}

    for index = 0, vim.fn.strchars(text) - 1 do
        local character = vim.fn.strcharpart(text, index, 1)
        local highlight = matched[index] and "SidecarSearchMatch" or nil
        local last = chunks[#chunks]

        if last and last[2] == highlight then
            last[1] = last[1] .. character
        else
            table.insert(chunks, { character, highlight })
        end
    end

    return chunks
end

--- Draw a matching line: its mark, its line number, and its text with the match highlighted.
---
---@param match sidecar._SidebarMatch The line.
---@param query string The typed text.
---@return sidecar.Chunk[] # The chunks.
local function _format_match(match, query)
    local line = match.line
    -- Drop the indent so the match shows in a narrow sidebar, but keep spaces that are part of the match.
    local indent = math.min(#line.text:match("^%s*"), match.first - 1)
    local text = line.text:sub(indent + 1)
    local first = match.first - indent
    local last = first + #query - 1

    return {
        _MARKS[line.change],
        { string.format("%d ", line.lnum), "SidecarSidebarTree" },
        { text:sub(1, first - 1) },
        { text:sub(first, last), "SidecarSearchMatch" },
        { text:sub(last + 1) },
    }
end

--- Build the title of the input box: the mode, then in grep mode a badge for each kind of line shown.
---
---@param state sidecar._SidebarSearch The search.
---@return sidecar.Chunk[] # The title.
local function _get_title(state)
    local title = { { state.mode == "grep" and " Grep " or " Files ", "SidecarSearchTitle" } }

    if state.mode == "grep" then
        for _, badge in ipairs(_BADGES) do
            if state.include[badge[1]] then
                table.insert(title, { " " .. badge[2] .. " ", "SidecarSearchToggle" })
                table.insert(title, { " ", "SidecarSearchTitle" })
            end
        end
    end

    return title
end

--- Draw the title and the `shown/total` counter of the input box again.
---
---@param state sidecar._SidebarSearch The search.
local function _update_input(state)
    if not state.window or not vim.api.nvim_win_is_valid(state.window) then
        return
    end

    vim.api.nvim_win_set_config(state.window, { title = _get_title(state), title_pos = "center" })
    vim.api.nvim_buf_set_extmark(assert(state.bufnr), M.NAMESPACE, 0, 0, {
        id = 1,
        virt_text = { { string.format("%d/%d", state.shown, state.total), "SidecarSearchCounter" }, { " " } },
        virt_text_pos = "right_align",
    })
end

--- Draw the results and the input box again, after the text, the mode, or the files changed.
---
---@param state sidecar._SidebarSearch The search.
local function _redraw(state)
    sidebar.update(M.VIEW.name)
    _update_input(state)
end

--- Draw the results of a new search and put the sidebar cursor on the first one, like snacks.
---
---@param state sidecar._SidebarSearch The search.
local function _show_results(state)
    _redraw(state)
    sidebar.move_cursor_to_first(state.mode == "grep" and "child" or "file")
end

--- Show or hide one kind of line in grep mode. The last kind shown stays, or nothing could match.
---
---@param state sidecar._SidebarSearch The search.
---@param change sidecar.SearchChange The kind of line.
local function _toggle(state, change)
    local shown = #vim.tbl_filter(function(value)
        return value
    end, vim.tbl_values(state.include))

    if state.mode ~= "grep" or (state.include[change] and shown == 1) then
        return
    end

    state.include[change] = not state.include[change]
    _show_results(state)
end

--- Close the input box and forget the search, without changing what the sidebar shows.
local function _leave()
    local state = _STATE

    if not state then
        return
    end

    _STATE = nil
    vim.api.nvim_del_augroup_by_id(state.group)

    if state.window and vim.api.nvim_win_is_valid(state.window) then
        -- Typing must not go on in the window that gets the focus.
        if vim.api.nvim_get_current_win() == state.window then
            vim.cmd.stopinsert()
        end

        vim.api.nvim_win_close(state.window, true)
    end
end

--- The actions the keys of the input run. The names match `search.sidebar.keys`.
---@type table<string, { desc: string, callback: fun(state: sidecar._SidebarSearch) }>
local _ACTIONS = {
    open = {
        desc = "Open the file or line under the sidebar cursor.",
        callback = function()
            sidebar.open_cursor()
        end,
    },
    next = {
        desc = "Move the sidebar cursor down.",
        callback = function()
            sidebar.move_cursor(1)
        end,
    },
    prev = {
        desc = "Move the sidebar cursor up.",
        callback = function()
            sidebar.move_cursor(-1)
        end,
    },
    toggle_mode = {
        desc = "Switch between files and grep.",
        callback = function(state)
            state.mode = state.mode == "grep" and "files" or "grep"
            _show_results(state)
        end,
    },
    toggle_added = {
        desc = "Show or hide added lines.",
        callback = function(state)
            _toggle(state, "added")
        end,
    },
    toggle_removed = {
        desc = "Show or hide removed lines.",
        callback = function(state)
            _toggle(state, "removed")
        end,
    },
    toggle_unchanged = {
        desc = "Show or hide unchanged lines.",
        callback = function(state)
            _toggle(state, "unchanged")
        end,
    },
    focus_list = {
        desc = "Move to the sidebar.",
        callback = function()
            local window = sidebar.window()

            if window then
                vim.cmd.stopinsert()
                vim.api.nvim_set_current_win(window)
            end
        end,
    },
    close = {
        desc = "Leave the search.",
        callback = function()
            M.close()
        end,
    },
}

--- Get where the input box goes: over the top of the sidebar window, as wide as it.
---
---@param anchor integer The sidebar window.
---@return vim.api.keyset.win_config # The position and size.
local function _get_input_position(anchor)
    return {
        relative = "win",
        win = anchor,
        row = 0,
        col = 0,
        -- The border takes a column on each side.
        width = math.max(vim.api.nvim_win_get_width(anchor) - 2, 1),
        height = 1,
    }
end

--- Open the input box over the top of the sidebar and start typing in it.
---
---@param state sidecar._SidebarSearch The search.
local function _open_input(state)
    local anchor = assert(sidebar.window(), "The sidebar is not shown.")
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.bo[bufnr].bufhidden = "wipe"
    -- Like snacks: completion plugins leave prompt buffers alone.
    vim.bo[bufnr].buftype = "prompt"
    vim.fn.prompt_setprompt(bufnr, "")
    vim.api.nvim_buf_set_var(bufnr, "completion", false)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { state.query })

    local window = vim.api.nvim_open_win(
        bufnr,
        true,
        vim.tbl_extend("force", _get_input_position(anchor), {
            border = "rounded",
            style = "minimal",
            title = _get_title(state),
            title_pos = "center",
        })
    )
    vim.wo[window].winhighlight = "NormalFloat:SidecarSidebar,FloatBorder:SidecarSearchBorder"
    -- Like snacks, the prompt is the status column, so the typed text always starts after it.
    vim.wo[window].statuscolumn = "%#SidecarSearchPrompt#> "
    state.window = window
    state.bufnr = bufnr

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        group = state.group,
        buffer = bufnr,
        desc = "Sidecar: Search as you type.",
        callback = function()
            -- The prompt line is the last line of a prompt buffer.
            local query = vim.api.nvim_buf_get_lines(bufnr, -2, -1, false)[1] or ""

            if query ~= state.query then
                state.query = query
                _show_results(state)
            end
        end,
    })

    vim.api.nvim_create_autocmd("WinClosed", {
        group = state.group,
        pattern = tostring(window),
        desc = "Sidecar: Leave the search when its input is closed.",
        -- Windows cannot be closed or opened while one closes.
        callback = vim.schedule_wrap(function()
            if _STATE == state then
                M.close()
            end
        end),
    })

    vim.api.nvim_create_autocmd("WinClosed", {
        group = state.group,
        pattern = tostring(anchor),
        desc = "Sidecar: Close the search input with the sidebar.",
        callback = vim.schedule_wrap(function()
            if _STATE == state then
                _leave()
            end
        end),
    })

    vim.api.nvim_create_autocmd("WinResized", {
        group = state.group,
        desc = "Sidecar: Keep the search input as wide as the sidebar.",
        callback = function()
            if vim.api.nvim_win_is_valid(anchor) and vim.api.nvim_win_is_valid(window) then
                vim.api.nvim_win_set_config(window, _get_input_position(anchor))
            end
        end,
    })

    for name, keys in pairs(configuration.DATA.search.sidebar.keys) do
        local action = _ACTIONS[name]

        if keys and action then
            if type(keys) == "string" then
                keys = { keys }
            end

            for _, lhs in ipairs(keys) do
                vim.keymap.set({ "i", "n" }, lhs, function()
                    action.callback(state)
                end, { buffer = bufnr, nowait = true, desc = "Sidecar search: " .. action.desc })
            end
        end
    end

    vim.cmd.startinsert({ bang = true })
end

---@type sidecar.SidebarView
M.VIEW = {
    name = "search",
    header = _HEADER,

    build = function()
        local state = assert(_STATE, "No search is shown.")
        local files = state.mode == "grep" and _find_lines(state) or _find_files(state)

        -- The input box shows the title, so the view has none.
        return {}, files, state.request.root, nil
    end,

    format_file = function(file, name)
        local state = assert(_STATE, "No search is shown.")
        local mark = file.reviewed and { "✓", "SidecarChecklistReviewed" } or { "—", "SidecarChecklistPending" }
        local on_right = configuration.DATA.checklist.sidebar.mark_position == "right"
        local chunks = on_right and {} or { mark, { " " } }

        -- The status is colored by the kind of change, as in a review against a base commit.
        vim.list_extend(chunks, {
            { checklist_view.STATUS_LETTERS[file.status] or " ", checklist_view.STATUS_HIGHLIGHTS[file.status] },
            { " " },
        })

        local icon = sidebar.icon(name, false)

        if icon then
            table.insert(chunks, icon)
        end

        local positions = state.mode == "files" and state.positions[file.path]

        if positions then
            local offset = vim.fn.strchars(file.path) - vim.fn.strchars(name)
            vim.list_extend(chunks, _highlight_characters(name, positions, offset))
        else
            table.insert(chunks, { name })
        end

        return chunks, on_right and { mark, { sidebar.PADDING } } or nil
    end,

    children = function(file)
        local state = assert(_STATE, "No search is shown.")

        if state.mode ~= "grep" then
            return {}
        end

        return vim.tbl_map(function(match)
            return { chunks = _format_match(match, state.query), target = match.line }
        end, state.matches[file.path] or {})
    end,

    open = function(target)
        local state = assert(_STATE, "No search is shown.")

        -- The input may have the focus, typing.
        vim.cmd.stopinsert()
        vim.api.nvim_set_current_win(sidebar.target_window())
        state.request.open(target)
    end,

    refresh = function()
        local state = assert(_STATE, "No search is shown.")
        local request = require("sidecar._commands.search.runner").request(state.mode, state.query)

        -- On error (already reported), keep showing what was found before.
        if request then
            state.request = request
            state.files = nil
        end

        _redraw(state)
    end,

    search = function()
        local state = _STATE

        if not state then
            require("sidecar").search()

            return
        end

        if state.window and vim.api.nvim_win_is_valid(state.window) then
            vim.api.nvim_set_current_win(state.window)
            vim.cmd.startinsert({ bang = true })
        else
            _open_input(state)
        end
    end,

    close = function()
        M.close()
    end,

    leave = _leave,
}

--- Search in the sidebar: open it with the input box over its top, and start typing.
---
---@param request sidecar.SearchRequest The search.
function M.open(request)
    -- Searching again keeps the view to go back to.
    local previous = _STATE and _STATE.previous or sidebar.view()

    if previous == M.VIEW then
        previous = nil
    end

    _leave()

    ---@type sidecar._SidebarSearch
    local state = {
        request = request,
        mode = request.mode,
        include = vim.deepcopy(request.include),
        query = request.query or "",
        previous = previous,
        positions = {},
        matches = {},
        shown = 0,
        total = 0,
        group = vim.api.nvim_create_augroup("sidecar_search_sidebar", { clear = true }),
    }
    _STATE = state

    sidebar.show(M.VIEW)
    _open_input(state)
    _show_results(state)
end

--- Leave the search: close the input box and show the view from before, or close the sidebar.
function M.close()
    local state = _STATE

    if not state then
        return
    end

    _leave()

    if state.previous then
        sidebar.show(state.previous)
    else
        sidebar.close()
    end
end

--- Get the input window of the search. Used by unit tests.
---
---@return integer? # The window, or nil when no search is shown.
function M.input_window()
    return _STATE and _STATE.window
end

--- Leave the search without changing the sidebar. Used by unit tests.
function M.reset()
    _leave()
end

return M
