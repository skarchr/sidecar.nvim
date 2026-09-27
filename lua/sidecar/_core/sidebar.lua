--- A window at the side of the editor that shows files as a tree, like neotest's summary.
---
--- What it lists comes from a view (`sidecar.SidebarView`): the review checklist or the comments.

local configuration = require("sidecar._core.configuration")
local tree = require("sidecar._core.tree")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_sidebar")
M.BUFFER_NAME = "sidecar://sidebar"

local _INDENT = "  "

--- The window options of the sidebar.
---@type table<string, any>
local _WINDOW_OPTIONS = {
    cursorline = true,
    foldcolumn = "0",
    foldenable = false,
    list = false,
    number = false,
    relativenumber = false,
    signcolumn = "no",
    spell = false,
    statuscolumn = "",
    winfixbuf = true,
    winfixwidth = true,
    wrap = false,
}

---@class sidecar._SidebarLine
---    What one line of the sidebar shows.
---@field key string Identifies the line across redraws.
---@field kind "directory" | "file" | "child"
---@field path string The path of the directory or file, relative to the repository root.
---@field target any The file item or child target passed to the view.

--- Give a window that no longer shows the sidebar the global values of the sidebar's window options.
---
---@param window integer The window.
local function _reset_window_options(window)
    for name in pairs(_WINDOW_OPTIONS) do
        vim.api.nvim_set_option_value(name, vim.api.nvim_get_option_value(name, { scope = "global" }), {
            win = window,
            scope = "local",
        })
    end
end

---@type integer? The buffer of the sidebar.
local _BUFNR = nil

---@type sidecar.SidebarView? The view the sidebar shows.
local _VIEW = nil

---@type table<string, table<string, boolean>> View name to the paths of its collapsed directories.
local _COLLAPSED = {}

---@type table<integer, sidecar._SidebarLine> Line number to what it shows. The title line has no entry.
local _LINES = {}

--- Get the collapsed directories of a view.
---
---@param name string The view name.
---@return table<string, boolean> # The paths of the collapsed directories.
local function _get_collapsed(name)
    _COLLAPSED[name] = _COLLAPSED[name] or {}

    return _COLLAPSED[name]
end

--- Get the icon of a file or directory from echasnovski/mini.icons or nvim-web-devicons.
---
---@param name string The file or directory name.
---@param is_directory boolean True for a directory.
---@return sidecar.Chunk? # The icon and a space, or nil when no icon plugin is installed.
function M.icon(name, is_directory)
    local mini_icons = rawget(_G, "MiniIcons")

    if mini_icons then
        local icon, highlight = mini_icons.get(is_directory and "directory" or "file", name)

        return { icon .. " ", highlight }
    end

    local ok, devicons = pcall(require, "nvim-web-devicons")

    if not ok then
        return nil
    end

    if is_directory then
        return { " ", "SidecarSidebarDirectory" }
    end

    local icon, highlight = devicons.get_icon(name, vim.fn.fnamemodify(name, ":e"), { default = true })

    return icon and { icon .. " ", highlight } or nil
end

--- Find the sidebar window in the current tabpage.
---
---@return integer? # The window, or nil if the sidebar is not shown.
local function _find_window()
    if not _BUFNR or not vim.api.nvim_buf_is_valid(_BUFNR) then
        return nil
    end

    local window = vim.fn.bufwinid(_BUFNR)

    return window ~= -1 and window or nil
end

--- Check whether the sidebar is shown in any tabpage.
---
---@return boolean # True if a window shows the sidebar.
local function _is_visible()
    return _BUFNR ~= nil and vim.api.nvim_buf_is_valid(_BUFNR) and not vim.tbl_isempty(vim.fn.win_findbuf(_BUFNR))
end

--- Add text chunks to the end of a line and remember where their highlights go.
---
---@param line string The line so far.
---@param chunks sidecar.Chunk[] The chunks to add.
---@param row integer The 0-based line number, for the highlights.
---@param highlights table[] Filled with `{ row, start_col, end_col, group }`.
---@return string # The line with the chunks added.
local function _append(line, chunks, row, highlights)
    for _, chunk in ipairs(chunks) do
        local start = #line
        line = line .. chunk[1]

        if chunk[2] then
            table.insert(highlights, { row, start, #line, chunk[2] })
        end
    end

    return line
end

--- Find the line that shows `key`.
---
---@param key string The key of a `sidecar._SidebarLine`.
---@return integer? # The 1-based line number.
local function _find_line(key)
    for line, entry in pairs(_LINES) do
        if entry.key == key then
            return line
        end
    end

    return nil
end

--- Draw the view in the sidebar buffer, keeping each window's cursor on the same entry.
local function _render()
    local bufnr = _BUFNR
    local view = _VIEW

    if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not view then
        return
    end

    require("sidecar._core.highlight").define()

    local title, items = view.build()
    local collapsed = _get_collapsed(view.name)
    local highlights = {}
    local lines = { _append("", title, 0, highlights) }

    ---@type table<integer, sidecar._SidebarLine>
    local entries = {}

    --- Add a line to the sidebar.
    ---
    ---@param chunks sidecar.Chunk[] The text of the line.
    ---@param entry sidecar._SidebarLine What the line shows.
    local function add(chunks, entry)
        table.insert(lines, _append("", chunks, #lines, highlights))
        entries[#lines] = entry
    end

    for _, row in ipairs(tree.flatten(tree.build(items), collapsed)) do
        local node = row.node
        local indent = string.rep(_INDENT, row.depth)

        if node.kind == "directory" then
            local chunks = { { indent }, { collapsed[node.path] and "▶ " or "▼ ", "SidecarSidebarFold" } }
            local icon = M.icon(node.name, true)

            if icon then
                table.insert(chunks, icon)
            end

            table.insert(chunks, { node.name, "SidecarSidebarDirectory" })
            add(chunks, { key = "directory:" .. node.path, kind = "directory", path = node.path })
        else
            add(
                vim.list_extend({ { indent } }, view.format_file(node.item, node.name)),
                { key = "file:" .. node.path, kind = "file", path = node.path, target = node.item }
            )

            for index, child in ipairs(view.children and view.children(node.item) or {}) do
                add(vim.list_extend({ { indent .. _INDENT } }, child.chunks), {
                    key = string.format("child:%s:%d", node.path, index),
                    kind = "child",
                    path = node.path,
                    target = child.target,
                })
            end
        end
    end

    -- Remember which entry each window's cursor is on, to put it back after the redraw.
    local cursors = {}

    for _, window in ipairs(vim.fn.win_findbuf(bufnr)) do
        local line = vim.api.nvim_win_get_cursor(window)[1]
        cursors[window] = { line = line, key = _LINES[line] and _LINES[line].key }
    end

    _LINES = entries

    vim.bo[bufnr].modifiable = true
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
    vim.bo[bufnr].modifiable = false
    vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)

    for _, highlight in ipairs(highlights) do
        vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, highlight[1], highlight[2], {
            end_col = highlight[3],
            hl_group = highlight[4],
        })
    end

    for window, cursor in pairs(cursors) do
        local line = cursor.key and _find_line(cursor.key) or math.min(cursor.line, #lines)
        vim.api.nvim_win_set_cursor(window, { line, 0 })
    end
end

--- Get the entry on the cursor line, when the current window is the sidebar.
---
---@return sidecar._SidebarLine? # The entry, or nil on the title line or outside the sidebar.
local function _get_cursor_entry()
    if vim.api.nvim_get_current_buf() ~= _BUFNR then
        return nil
    end

    return _LINES[vim.api.nvim_win_get_cursor(0)[1]]
end

--- Check whether a window can show a file opened from the sidebar.
---
---@param window integer The window.
---@return boolean # True for a normal editing window.
local function _is_normal_window(window)
    local bufnr = vim.api.nvim_win_get_buf(window)

    return vim.api.nvim_win_get_config(window).relative == ""
        and bufnr ~= _BUFNR
        and vim.bo[bufnr].buftype ~= "quickfix"
        and not vim.wo[window].winfixbuf
end

--- Get the window to open files from the sidebar in.
---
--- That is the previous window, or else the first normal window of the tabpage. When there is
--- none, a new window is split off beside the sidebar.
---
---@return integer # The window.
function M.target_window()
    local previous = vim.fn.win_getid(vim.fn.winnr("#"))

    if previous ~= 0 and _is_normal_window(previous) then
        return previous
    end

    for _, window in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if _is_normal_window(window) then
            return window
        end
    end

    local settings = configuration.DATA.checklist.sidebar
    local sidebar = _find_window() or vim.api.nvim_get_current_win()
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.bo[bufnr].bufhidden = "wipe"

    local window = vim.api.nvim_open_win(bufnr, false, {
        split = settings.position == "left" and "right" or "left",
        win = sidebar,
    })

    -- The new window copies the options of the sidebar.
    _reset_window_options(window)

    vim.api.nvim_win_set_width(sidebar, settings.width)

    return window
end

--- Draw the view again, after asking it to reload its data if it can.
function M.refresh()
    if _VIEW and _VIEW.refresh then
        _VIEW.refresh()

        return
    end

    _render()
end

--- The actions the sidebar keys run. The names match `checklist.sidebar.keys`.
---@type table<string, { desc: string, callback: fun(): nil }>
local _ACTIONS = {
    open = {
        desc = "Open the file under the cursor, or fold the directory.",
        callback = function()
            local entry = _get_cursor_entry()

            if not entry or not _VIEW then
                return
            end

            if entry.kind == "directory" then
                local collapsed = _get_collapsed(_VIEW.name)
                collapsed[entry.path] = not collapsed[entry.path] or nil
                _render()

                return
            end

            _VIEW.open(entry.target)
        end,
    },
    toggle_reviewed = {
        desc = "Toggle the reviewed mark of the file under the cursor.",
        callback = function()
            local entry = _get_cursor_entry()

            if entry and entry.kind == "file" and _VIEW and _VIEW.toggle then
                _VIEW.toggle(entry.target)
            end
        end,
    },
    refresh = {
        desc = "Reload the sidebar.",
        callback = function()
            M.refresh()
        end,
    },
    close = {
        desc = "Close the sidebar.",
        callback = function()
            M.close()
        end,
    },
}

--- Get the sidebar buffer, creating it if needed.
---
---@return integer # The buffer.
local function _get_buffer()
    if _BUFNR and vim.api.nvim_buf_is_valid(_BUFNR) then
        return _BUFNR
    end

    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(bufnr, M.BUFFER_NAME)
    vim.bo[bufnr].modifiable = false
    vim.bo[bufnr].filetype = "sidecar"

    for name, lhs in pairs(configuration.DATA.checklist.sidebar.keys) do
        local action = _ACTIONS[name]

        if lhs and action then
            vim.keymap.set(
                "n",
                lhs,
                action.callback,
                { buffer = bufnr, nowait = true, desc = "Sidecar: " .. action.desc }
            )
        end
    end

    -- Neovim keeps a window that shows a wiped buffer when it is the last one. Don't leave it stuck.
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = bufnr,
        desc = "Sidecar: Restore the window options of the sidebar windows.",
        callback = function()
            for _, window in ipairs(vim.fn.win_findbuf(bufnr)) do
                _reset_window_options(window)
            end
        end,
    })

    _BUFNR = bufnr
    _LINES = {}

    return bufnr
end

--- Move the sidebar cursor to the file of a buffer, unfolding its directories.
---
---@param bufnr integer The buffer that was entered.
local function _follow(bufnr)
    local window = _find_window()

    if bufnr == _BUFNR or not window or not _VIEW or not _VIEW.find then
        return
    end

    local path = _VIEW.find(bufnr)

    if not path then
        return
    end

    local collapsed = _get_collapsed(_VIEW.name)
    local unfolded = false

    for directory in pairs(collapsed) do
        if vim.startswith(path, directory .. "/") then
            collapsed[directory] = nil
            unfolded = true
        end
    end

    if unfolded then
        _render()
    end

    local line = _find_line("file:" .. path)

    if line then
        vim.api.nvim_win_set_cursor(window, { line, 0 })
    end
end

--- Follow the current file and reload the view when files may have changed.
local function _create_autocmds()
    local group = vim.api.nvim_create_augroup("sidecar_sidebar", { clear = true })

    vim.api.nvim_create_autocmd("BufEnter", {
        group = group,
        desc = "Sidecar: Move the sidebar cursor to the current file.",
        callback = function(arguments)
            _follow(arguments.buf)
        end,
    })

    vim.api.nvim_create_autocmd({ "BufWritePost", "FocusGained" }, {
        group = group,
        desc = "Sidecar: Reload the sidebar when files may have changed.",
        callback = function()
            if _is_visible() then
                M.refresh()
            end
        end,
    })
end

--- Show a view in the sidebar.
---
--- Opens the sidebar window when the current tabpage has none. The cursor stays in the current window,
--- and the sidebar cursor starts on the file of the current buffer.
---
---@param view sidecar.SidebarView The view to show.
function M.show(view)
    local switched = not _VIEW or _VIEW.name ~= view.name
    _VIEW = view

    local bufnr = _get_buffer()
    local window = _find_window()

    if not window then
        local settings = configuration.DATA.checklist.sidebar
        window = vim.api.nvim_open_win(bufnr, false, { split = settings.position, win = -1, width = settings.width })

        for name, value in pairs(_WINDOW_OPTIONS) do
            vim.api.nvim_set_option_value(name, value, { win = window, scope = "local" })
        end

        _create_autocmds()
        switched = true
    end

    _render()

    -- Start on the file of the current buffer, or below the title line when it is not listed.
    if switched and vim.api.nvim_buf_line_count(bufnr) > 1 then
        vim.api.nvim_win_set_cursor(window, { 2, 0 })
        _follow(vim.api.nvim_get_current_buf())
    end
end

--- Close the sidebar window of the current tabpage.
function M.close()
    local window = _find_window()

    if not window then
        return
    end

    local others = vim.tbl_filter(function(other)
        return other ~= window and vim.api.nvim_win_get_config(other).relative == ""
    end, vim.api.nvim_tabpage_list_wins(0))

    if vim.tbl_isempty(others) then
        -- Neovim cannot close its last window. Show an empty buffer there instead.
        _reset_window_options(window)
        vim.api.nvim_win_set_buf(window, vim.api.nvim_create_buf(true, false))

        return
    end

    vim.api.nvim_win_close(window, false)
end

--- Check whether the sidebar is open in the current tabpage and shows a view.
---
---@param name string The view name, e.g. `"checklist"`.
---@return boolean # True if the view is shown.
function M.is_showing(name)
    return _VIEW ~= nil and _VIEW.name == name and _find_window() ~= nil
end

--- Draw a view again if the sidebar shows it, e.g. after its data changed.
---
---@param name string The view name.
function M.update(name)
    if _VIEW and _VIEW.name == name and _is_visible() then
        _render()
    end
end

--- Check whether a buffer is the sidebar.
---
---@param bufnr integer The buffer.
---@return boolean # True for the sidebar buffer.
function M.is_sidebar(bufnr)
    return bufnr == _BUFNR
end

--- Get the file item on the cursor line, when the current window is the sidebar and shows a view.
---
---@param name string The view name.
---@return any # The item that the view listed, or nil.
function M.get_cursor_item(name)
    local entry = _get_cursor_entry()

    if not entry or entry.kind ~= "file" or not _VIEW or _VIEW.name ~= name then
        return nil
    end

    return entry.target
end

--- Forget the view and the folded directories. Used by unit tests.
function M.reset()
    _VIEW = nil
    _COLLAPSED = {}
    _LINES = {}
end

return M
