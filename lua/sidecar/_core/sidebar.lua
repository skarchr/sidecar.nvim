--- A window at the side of the editor that shows files as a tree, like neotest's summary.
---
--- What it lists comes from a view (`sidecar.SidebarView`): the review checklist or the comments.

local configuration = require("sidecar._core.configuration")
local tree = require("sidecar._core.tree")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_sidebar")
M.BUFFER_NAME = "sidecar://sidebar"

--- The space kept between the text and the left and right edges of the sidebar.
M.PADDING = " "

--- The icon of an open directory, as the folke/snacks.nvim explorer draws it.
M.OPEN_DIRECTORY_ICON = "󰝰 "

--- The window options of the sidebar.
---@type table<string, any>
local _WINDOW_OPTIONS = {
    cursorline = true,
    foldcolumn = "0",
    foldenable = false,
    list = false,
    number = false,
    relativenumber = false,
    -- Each window uses the global value, unless a view keeps lines at the top (see `_render`).
    scrolloff = -1,
    signcolumn = "no",
    spell = false,
    statuscolumn = "",
    winfixbuf = true,
    winhighlight = "Normal:SidecarSidebar,NormalNC:SidecarSidebar,CursorLine:SidecarSidebarCursorLine",
    winfixwidth = true,
    wrap = false,
}

---@class sidecar._SidebarLine
---    What one line of the sidebar shows.
---@field key string Identifies the line across redraws.
---@field kind "directory" | "file" | "child"
---@field path string The path of the directory or file, relative to the repository root.
---@field parent string? The path of the directory line that holds this line, or nil at the top level.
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

---@type string[] The paths of every directory of the view, folded or not, as of the last redraw.
local _DIRECTORIES = {}

---@type table<integer, sidecar._SidebarLine> Line number to what it shows. The title and root lines have none.
local _LINES = {}

---@type integer? The first line the cursor can reach: the root line, or else the first entry.
local _FIRST_LINE = nil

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

--- List the paths of every directory in a tree, including the ones inside folded directories.
---
---@param nodes sidecar.TreeNode[] The tree from `tree.build()`.
---@param paths string[]? Filled and returned. Used by recursion.
---@return string[] # The directory paths.
local function _list_directories(nodes, paths)
    paths = paths or {}

    for _, node in ipairs(nodes) do
        if node.kind == "directory" then
            table.insert(paths, node.path)
            _list_directories(assert(node.children), paths)
        end
    end

    return paths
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

--- Find the first line that shows a directory or file, below the title and root lines.
---
---@return integer? # The 1-based line number, or nil when the view lists nothing.
local function _find_first_entry_line()
    local first = nil

    for line in pairs(_LINES) do
        first = math.min(first or line, line)
    end

    return first
end

--- Draw the view in the sidebar buffer, keeping each window's cursor on the same entry.
local function _render()
    local bufnr = _BUFNR
    local view = _VIEW

    if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) or not view then
        return
    end

    require("sidecar._core.highlight").define()

    local title, items, root, summary = view.build()
    local collapsed = _get_collapsed(view.name)
    local highlights = {}
    local lines = {}

    -- A view with a header puts a window over the top lines, so they stay blank.
    if view.header then
        for _ = 1, view.header do
            table.insert(lines, "")
        end
    else
        table.insert(lines, _append(M.PADDING, title, #lines, highlights))
    end

    ---@type integer? The line of the repository folder.
    local root_line = nil

    -- The repository folder is the root of the tree, like the working directory in the snacks explorer.
    -- The summary, or a blank line, keeps the title apart from the tree.
    if root then
        if not view.header then
            table.insert(lines, summary and _append(M.PADDING, summary, #lines, highlights) or "")
        end

        local name = vim.fs.basename(root)
        local icon = M.icon(name, true)
        local chunks = icon and { { M.OPEN_DIRECTORY_ICON, icon[2] } } or {}
        table.insert(chunks, { name, "SidecarSidebarDirectory" })
        table.insert(lines, _append(M.PADDING, chunks, #lines, highlights))
        root_line = #lines
    end

    ---@type table<integer, sidecar.Chunk[]> 0-based row to the chunks drawn at the right edge.
    local right = {}

    ---@type table<integer, sidecar._SidebarLine>
    local entries = {}

    --- Add a line to the sidebar.
    ---
    ---@param guide string The guide lines of the tree.
    ---@param chunks sidecar.Chunk[] The text of the line.
    ---@param entry sidecar._SidebarLine What the line shows.
    ---@param right_chunks sidecar.Chunk[]? Text drawn at the right edge of the window.
    local function add(guide, chunks, entry, right_chunks)
        table.insert(
            lines,
            _append(M.PADDING, vim.list_extend({ { guide, "SidecarSidebarTree" } }, chunks), #lines, highlights)
        )
        entries[#lines] = entry
        right[#lines - 1] = right_chunks
    end

    ---@type table<integer, string> Depth to the path of the last directory drawn at that depth.
    local directories = {}

    local nodes = tree.build(items)
    _DIRECTORIES = _list_directories(nodes)

    for _, row in ipairs(tree.flatten(nodes, collapsed)) do
        local node = row.node
        local parent = directories[row.depth - 1]

        if node.kind == "directory" then
            directories[row.depth] = node.path

            local folded = collapsed[node.path]
            local icon = M.icon(node.name, true)
            local chunks = {}

            -- The icon shows whether the directory is folded, like the snacks explorer. Without an
            -- icon plugin there is no icon, so an arrow shows it instead.
            if not icon then
                table.insert(chunks, { folded and "▶ " or "▼ ", "SidecarSidebarFold" })
            elseif folded then
                table.insert(chunks, icon)
            else
                table.insert(chunks, { M.OPEN_DIRECTORY_ICON, icon[2] })
            end

            table.insert(chunks, { node.name, "SidecarSidebarDirectory" })
            add(
                row.guide,
                chunks,
                { key = "directory:" .. node.path, kind = "directory", path = node.path, parent = parent }
            )
        else
            local chunks, right_chunks = view.format_file(node.item, node.name)

            add(
                row.guide,
                chunks,
                { key = "file:" .. node.path, kind = "file", path = node.path, parent = parent, target = node.item },
                right_chunks
            )

            local children = view.children and view.children(node.item) or {}

            for index, child in ipairs(children) do
                add(tree.guide(row.children_indent, index == #children), child.chunks, {
                    key = string.format("child:%s:%d", node.path, index),
                    kind = "child",
                    path = node.path,
                    parent = parent,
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
    _FIRST_LINE = root_line or _find_first_entry_line()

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

    -- "combine" keeps the cursor line highlight under the text, like the rest of the line. The
    -- padding in front keeps the text apart from a long file name that runs under it.
    for row, chunks in pairs(right) do
        vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, row, 0, {
            virt_text = vim.list_extend({ { M.PADDING } }, chunks),
            virt_text_pos = "right_align",
            hl_mode = "combine",
        })
    end

    for window, cursor in pairs(cursors) do
        -- Scrolling keeps the cursor line below the header, out from under the window over it.
        local scrolloff = view.header and math.max(view.header, vim.go.scrolloff) or -1
        vim.api.nvim_set_option_value("scrolloff", scrolloff, { win = window, scope = "local" })

        local line = cursor.key and _find_line(cursor.key) or math.min(cursor.line, #lines)
        vim.api.nvim_win_set_cursor(window, { math.max(line, _FIRST_LINE or 1), 0 })
    end
end

--- Move the cursor of a sidebar window down `count` lines, wrapping between the first and the last line.
---
--- The title and summary lines are skipped: the cursor stays between the root line and the last line.
---
---@param window integer The sidebar window.
---@param count integer The number of lines to move. Negative moves up.
local function _move_cursor(window, count)
    if not _FIRST_LINE or not _BUFNR then
        return
    end

    local last = vim.api.nvim_buf_line_count(_BUFNR)
    local size = last - _FIRST_LINE + 1
    local line = vim.api.nvim_win_get_cursor(window)[1]

    -- Moved from the window over the sidebar, Neovim 0.10 scrolls with that window's 'scrolloff'.
    -- Inside the sidebar window it uses the sidebar's, which keeps the cursor below the header.
    vim.api.nvim_win_call(window, function()
        vim.api.nvim_win_set_cursor(window, { _FIRST_LINE + (line - _FIRST_LINE + count) % size, 0 })
    end)
end

--- Get the entry on the cursor line of a window that shows the sidebar.
---
---@param window integer? The window. Defaults to the current window.
---@return sidecar._SidebarLine? # The entry, or nil on the title or root line or outside the sidebar.
local function _get_cursor_entry(window)
    window = window or vim.api.nvim_get_current_win()

    if vim.api.nvim_win_get_buf(window) ~= _BUFNR then
        return nil
    end

    return _LINES[vim.api.nvim_win_get_cursor(window)[1]]
end

--- Open the file or child line of an entry, or fold or unfold its directory.
---
---@param entry sidecar._SidebarLine? The entry. Nothing happens without one.
local function _open_entry(entry)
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
    down = {
        desc = "Move down, or to the first line from the last one.",
        callback = function()
            _move_cursor(0, vim.v.count1)
        end,
    },
    up = {
        desc = "Move up, or to the last line from the first one.",
        callback = function()
            _move_cursor(0, -vim.v.count1)
        end,
    },
    open = {
        desc = "Open the file under the cursor, or fold the directory.",
        callback = function()
            _open_entry(_get_cursor_entry())
        end,
    },
    collapse = {
        desc = "Fold the directory under the cursor, or the directory that holds the line.",
        callback = function()
            local entry = _get_cursor_entry()

            if not entry or not _VIEW then
                return
            end

            local collapsed = _get_collapsed(_VIEW.name)
            local directory = entry.parent

            if entry.kind == "directory" and not collapsed[entry.path] then
                directory = entry.path
            end

            if not directory then
                return
            end

            collapsed[directory] = true
            _render()
            vim.api.nvim_win_set_cursor(0, { assert(_find_line("directory:" .. directory)), 0 })
        end,
    },
    toggle_collapse_all = {
        desc = "Fold every directory, or unfold them all when they are all folded.",
        callback = function()
            if not _VIEW then
                return
            end

            local entry = _get_cursor_entry()
            local collapsed = _get_collapsed(_VIEW.name)
            local all_folded = vim.iter(_DIRECTORIES):all(function(path)
                return collapsed[path] == true
            end)

            if all_folded then
                _COLLAPSED[_VIEW.name] = {}
            else
                for _, path in ipairs(_DIRECTORIES) do
                    collapsed[path] = true
                end
            end

            _render()

            if not entry or _find_line(entry.key) then
                return
            end

            -- The line under the cursor is now hidden. Move to the top-level directory that holds it.
            for line, other in pairs(_LINES) do
                if other.kind == "directory" and vim.startswith(entry.path, other.path .. "/") then
                    vim.api.nvim_win_set_cursor(0, { line, 0 })

                    return
                end
            end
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
    delete = {
        desc = "Delete the comment under the cursor.",
        callback = function()
            local entry = _get_cursor_entry()

            if entry and entry.kind == "child" and _VIEW and _VIEW.delete then
                _VIEW.delete(entry.target)
            end
        end,
    },
    sort = {
        desc = "Switch the comment list between file order and severity order.",
        callback = function()
            if _VIEW and _VIEW.sort then
                _VIEW.sort()
            end
        end,
    },
    refresh = {
        desc = "Reload the sidebar.",
        callback = function()
            M.refresh()
        end,
    },
    search = {
        desc = "Search the changes, or go back to the search input.",
        callback = function()
            if _VIEW and _VIEW.search then
                _VIEW.search()
            else
                require("sidecar").search()
            end
        end,
    },
    close = {
        desc = "Close the sidebar, or leave the search.",
        callback = function()
            if _VIEW and _VIEW.close then
                _VIEW.close()
            else
                M.close()
            end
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

    for name, keys in pairs(configuration.DATA.checklist.sidebar.keys) do
        local action = _ACTIONS[name]

        if keys and action then
            if type(keys) == "string" then
                keys = { keys }
            end

            for _, lhs in ipairs(keys) do
                vim.keymap.set(
                    "n",
                    lhs,
                    action.callback,
                    { buffer = bufnr, nowait = true, desc = "Sidecar: " .. action.desc }
                )
            end
        end
    end

    vim.api.nvim_create_autocmd("CursorMoved", {
        buffer = bufnr,
        desc = "Sidecar: Keep the sidebar cursor off the title lines.",
        callback = function()
            local line = vim.api.nvim_win_get_cursor(0)[1]

            if _FIRST_LINE and line < _FIRST_LINE then
                vim.api.nvim_win_set_cursor(0, { _FIRST_LINE, 0 })
            end
        end,
    })

    -- When the sidebar is the last window, wiping its buffer leaves the window open with another buffer.
    -- Restore its options, or `winfixbuf` would keep that window from opening files.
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

    if switched and _VIEW and _VIEW.leave then
        _VIEW.leave()
    end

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

    -- Start on the file of the current buffer, or on the first entry when it is not listed.
    local first = _find_first_entry_line()

    if switched and first then
        vim.api.nvim_win_set_cursor(window, { first, 0 })
        _follow(vim.api.nvim_get_current_buf())
    end
end

--- Close the sidebar window of the current tabpage.
function M.close()
    local window = _find_window()

    if not window then
        return
    end

    if _VIEW and _VIEW.leave then
        _VIEW.leave()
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

--- Get the sidebar window of the current tabpage.
---
---@return integer? # The window, or nil when the sidebar is not shown.
function M.window()
    return _find_window()
end

--- Get the view the sidebar shows in the current tabpage.
---
---@return sidecar.SidebarView? # The view, or nil when the sidebar is not shown.
function M.view()
    return _find_window() and _VIEW or nil
end

--- Move the cursor of the sidebar window, e.g. from a window over it. Like the `down` and `up` keys.
---
---@param count integer The number of lines to move. Negative moves up.
function M.move_cursor(count)
    local window = _find_window()

    if window then
        _move_cursor(window, count)
    end
end

--- Put the cursor of the sidebar window on the first line of a kind, e.g. the first file.
---
---@param kind "directory" | "file" | "child" The kind of line.
function M.move_cursor_to_first(kind)
    local window = _find_window()
    local first = nil

    for line, entry in pairs(_LINES) do
        if entry.kind == kind then
            first = math.min(first or line, line)
        end
    end

    if window and first then
        vim.api.nvim_win_set_cursor(window, { first, 0 })
    end
end

--- Open what the cursor of the sidebar window is on, e.g. from a window over it. Like the `open` key.
function M.open_cursor()
    local window = _find_window()

    if window then
        _open_entry(_get_cursor_entry(window))
    end
end

--- Forget the view and the folded directories. Used by unit tests.
function M.reset()
    _VIEW = nil
    _COLLAPSED = {}
    _DIRECTORIES = {}
    _LINES = {}
end

return M
