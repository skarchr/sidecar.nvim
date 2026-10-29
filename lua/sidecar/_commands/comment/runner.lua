--- Review comments: notes attached to lines of code, drawn in boxes under the code and
--- saved in `<git-dir>/sidecar/comments.json`.

local buffer = require("sidecar._core.buffer")
local editor = require("sidecar._commands.comment.editor")
local git = require("sidecar._core.git")
local list = require("sidecar._core.list")
local sidebar = require("sidecar._core.sidebar")
local store = require("sidecar._core.store")

local M = {}

M.NAMESPACE = vim.api.nvim_create_namespace("sidecar_comment")

local _FILE = "comments.json"

--- The severities a comment can have, most important first. A comment without one is a nit.
--- Private comments are the user's own reminders: they are never exported.
---@type sidecar.CommentSeverity[]
M.SEVERITIES = { "major", "minor", "nit", "private" }

--- The highlight group of each severity that has its own color. Nits use the default colors.
---@type table<sidecar.CommentSeverity, string>
local _SEVERITY_HIGHLIGHTS =
    { major = "SidecarCommentMajor", minor = "SidecarCommentMinor", private = "SidecarCommentPrivate" }

--- The quickfix item type of each severity that has one, so Trouble and snacks show it as a diagnostic.
---@type table<sidecar.CommentSeverity, string>
local _SEVERITY_TYPES = { major = "E", minor = "W", private = "N" }

---@class sidecar._CommentData
---@field next_id integer The id of the next new comment.
---@field comments sidecar.Comment[] Every comment of the repository.
---@field summary string? The overall review comment, not tied to any code.

---@class sidecar._CommentMarks
---@field anchor integer The extmark that tracks the commented lines.
---@field display integer The extmark that draws the comment.

---@class sidecar._CommentBuffer
---@field root string The repository root.
---@field path string The file path relative to `root`.
---@field marks table<integer, sidecar._CommentMarks> The extmarks of each comment id.

---@type table<integer, sidecar._CommentBuffer>
local _BUFFERS = {}

--- Whether comment boxes are hidden in every buffer. Signs remain visible.
local _HIDDEN = false

--- The comment being edited in each buffer. Its box is hidden while the editor covers it.
---@type table<integer, integer>
local _EDITING = {}

---@type integer? The quickfix list that shows the comments.
local _LIST_ID = nil

--- Report an error to the user.
---
---@param message string The error.
local function _error(message)
    vim.notify("Sidecar: " .. message, vim.log.levels.ERROR)
end

--- Check that `value` is a whole number of at least 1.
---
---@param value any The value to check.
---@return boolean # True if `value` is valid.
local function _is_positive_integer(value)
    return type(value) == "number" and value == math.floor(value) and value >= 1
end

--- Check that `path` is relative and has no `..` segments.
---
--- Agents write the comments file, and exports read the commented files, so a path must not
--- reach files outside the repository. A symlink inside the repository still can: `read_lines`
--- checks where the file really is.
---
---@param path any The path of a saved comment.
---@return boolean # True if `path` is valid.
local function _is_inside_repository(path)
    return type(path) == "string"
        and path ~= ""
        and not vim.startswith(path, "/")
        and not vim.list_contains(vim.split(path, "/", { plain = true }), "..")
end

--- Find the first top-level key of the comments file that has the wrong type.
---
---@param data table The decoded comments file.
---@return string? # The key, or nil if every key is valid.
---@return any # The value of the key.
---@return string? # What the value should be.
local function _find_invalid_key(data)
    if data.next_id ~= nil and not _is_positive_integer(data.next_id) then
        return "next_id", data.next_id, "an integer >= 1"
    end

    if data.comments ~= nil and not vim.islist(data.comments) then
        return "comments", data.comments, "a list"
    end

    if data.summary ~= nil and type(data.summary) ~= "string" then
        return "summary", data.summary, "a string"
    end

    return nil
end

--- Find the first field of a saved comment that has the wrong type or value.
---
---@param comment any The comment, as read from the comments file.
---@return string? # The field, or nil if the comment is valid.
---@return any # The value of the field.
---@return string? # What the value should be.
local function _find_invalid_field(comment)
    if type(comment) ~= "table" then
        return "comment", comment, "an object"
    end

    for _, name in ipairs({ "id", "start_line", "end_line", "col" }) do
        if not _is_positive_integer(comment[name]) then
            return name, comment[name], "an integer >= 1"
        end
    end

    if comment.end_line < comment.start_line then
        return "end_line", comment.end_line, "at least start_line"
    end

    if not _is_inside_repository(comment.path) then
        return "path", comment.path, 'a relative path inside the repository, without ".." segments'
    end

    for _, name in ipairs({ "body", "anchor_text" }) do
        if type(comment[name]) ~= "string" then
            return name, comment[name], "a string"
        end
    end

    if comment.severity ~= nil and not vim.list_contains(M.SEVERITIES, comment.severity) then
        return "severity", comment.severity, '"major", "minor", "nit", or "private"'
    end

    return nil
end

--- Describe what is wrong with the comments file, or nothing if it is valid.
---
---@param data table The decoded comments file.
---@return string? # The problem, e.g. `comment 2 has "path" = "../x", expected ...`.
local function _find_problem(data)
    local name, value, expected = _find_invalid_key(data)

    if name then
        return string.format('"%s" = %s, expected %s.', name, vim.inspect(value), expected)
    end

    local ids = {}

    for index, comment in ipairs(data.comments or {}) do
        name, value, expected = _find_invalid_field(comment)

        -- Edits and deletes find a comment by its id, so a shared id would change the wrong comment.
        if not name and ids[comment.id] then
            name, value, expected = "id", comment.id, "an id that no other comment has"
        end

        if name then
            return string.format('comment %d has "%s" = %s, expected %s.', index, name, vim.inspect(value), expected)
        end

        ids[comment.id] = true
    end

    return nil
end

--- Read every comment of a repository.
---
--- The whole file is rejected when any comment is invalid, the same way as a file that is not JSON.
---
---@param root string The repository root.
---@return sidecar._CommentData? # The comments.
---@return string? # The error message.
local function _load(root)
    local data, message = store.read(root, _FILE)

    if not data then
        return nil, message
    end

    local problem = _find_problem(data)

    if problem then
        -- Finding the path runs git, so do it only for the message: loading runs every time a file of
        -- the repository is opened.
        local path = store.path(root, _FILE) or _FILE

        return nil, string.format('Could not read "%s": %s', path, problem)
    end

    local comments = data.comments or {}
    local next_id = data.next_id or 1

    -- Agents write `next_id` themselves. Never hand out an id that a comment already has.
    for _, comment in ipairs(comments) do
        next_id = math.max(next_id, comment.id + 1)
    end

    return { next_id = next_id, comments = comments, summary = data.summary }, nil
end

--- Copy the current extmark positions of loaded buffers into `data`, so edits
--- made since the comments were drawn are not lost.
---
---@param root string The repository root of `data`.
---@param data sidecar._CommentData The comments to update.
local function _sync(root, data)
    for bufnr, tracked in pairs(_BUFFERS) do
        if not vim.api.nvim_buf_is_valid(bufnr) then
            _BUFFERS[bufnr] = nil
        elseif tracked.root == root then
            local line_count = vim.api.nvim_buf_line_count(bufnr)

            for _, comment in ipairs(data.comments) do
                local marks = comment.path == tracked.path and tracked.marks[comment.id]

                if marks then
                    local position =
                        vim.api.nvim_buf_get_extmark_by_id(bufnr, M.NAMESPACE, marks.anchor, { details = true })

                    if position[1] then
                        -- Marks can end up past the last line when lines are deleted.
                        comment.start_line = math.min(position[1] + 1, line_count)
                        comment.end_line = math.max(math.min(position[3].end_row + 1, line_count), comment.start_line)
                    end
                end
            end
        end
    end
end

--- Save every comment of a repository.
---
---@param root string The repository root.
---@param data sidecar._CommentData The comments.
---@return boolean # True on success. Errors are reported to the user.
local function _save(root, data)
    local message = store.write(root, _FILE, data)

    if message then
        _error(message)

        return false
    end

    sidebar.update("comments")

    return true
end

--- Load comments with the latest positions from open buffers.
---
---@param root string The repository root.
---@return sidecar._CommentData? # The comments, or nil on error (already reported).
local function _load_synced(root)
    local data, message = _load(root)

    if not data then
        _error(message or "Could not read the comments.")

        return nil
    end

    _sync(root, data)

    return data
end

--- Save comment positions whenever a buffer is written, so they keep matching the file on disk.
---
---@param bufnr integer The buffer.
---@param root string The repository root of the buffer.
local function _track_writes(bufnr, root)
    local group = vim.api.nvim_create_augroup("sidecar_comment_" .. bufnr, { clear = true })

    vim.api.nvim_create_autocmd("BufWritePost", {
        group = group,
        buffer = bufnr,
        desc = "Sidecar: Save the positions of review comments.",
        callback = function()
            local tracked = _BUFFERS[bufnr]

            if not tracked or vim.tbl_isempty(tracked.marks) then
                return
            end

            local data = _load_synced(root)

            -- Draw again so the line numbers in the box titles match the file.
            if data and _save(root, data) then
                M.render(bufnr)
            end
        end,
    })

    vim.api.nvim_create_autocmd("BufWipeout", {
        group = group,
        buffer = bufnr,
        desc = "Sidecar: Forget the comments of a closed buffer.",
        callback = function()
            _BUFFERS[bufnr] = nil
        end,
    })
end

--- Read the current lines of a file, from its buffer if it is loaded.
---
---@param root string The repository root.
---@param path string The file path relative to `root`.
---@return string[]? # The lines, or nil if the file does not exist.
function M.read_lines(root, path)
    local absolute = vim.fs.joinpath(root, path)
    local real_path = vim.uv.fs_realpath(absolute)
    local real_root = vim.uv.fs_realpath(root) or root

    -- A symlink can point outside the repository, e.g. at a private key that an export would copy.
    if real_path and not vim.startswith(real_path, real_root .. "/") then
        return nil
    end

    local bufnr = buffer.find(absolute)

    if bufnr and vim.api.nvim_buf_is_loaded(bufnr) then
        return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    end

    if vim.fn.filereadable(absolute) == 0 then
        return nil
    end

    return vim.fn.readfile(absolute)
end

--- Get the severity of a comment.
---
---@param comment sidecar.Comment The comment.
---@return sidecar.CommentSeverity # The severity. `"nit"` when the comment has none.
function M.get_severity(comment)
    return comment.severity or "nit"
end

--- Get the highlight group of the severity of a comment.
---
---@param comment sidecar.Comment The comment.
---@return string? # The group, or nil for a nit, which uses the default colors.
function M.get_severity_highlight(comment)
    return _SEVERITY_HIGHLIGHTS[M.get_severity(comment)]
end

--- Check whether the code a comment points at has changed since it was written.
---
---@param comment sidecar.Comment The comment.
---@param lines string[]? The current lines of the file.
---@return boolean # True if the commented line no longer holds the text it had.
function M.is_stale(comment, lines)
    return not lines or lines[comment.start_line] ~= comment.anchor_text
end

---@class sidecar._BoxCharacters
---@field top_left string
---@field horizontal string
---@field top_right string
---@field vertical string
---@field bottom_right string
---@field bottom_left string
---@field pointer string Points up from the top border at the commented code.
---@field pointer_corner string The top-left corner when the pointer is in it.

--- The characters of each `comment.border` style that boxes can be drawn with.
---@type table<string, sidecar._BoxCharacters>
local _BORDERS = {
    rounded = {
        top_left = "╭",
        horizontal = "─",
        top_right = "╮",
        vertical = "│",
        bottom_right = "╯",
        bottom_left = "╰",
        pointer = "┴",
        pointer_corner = "├",
    },
    single = {
        top_left = "┌",
        horizontal = "─",
        top_right = "┐",
        vertical = "│",
        bottom_right = "┘",
        bottom_left = "└",
        pointer = "┴",
        pointer_corner = "├",
    },
    double = {
        top_left = "╔",
        horizontal = "═",
        top_right = "╗",
        vertical = "║",
        bottom_right = "╝",
        bottom_left = "╚",
        pointer = "╩",
        pointer_corner = "╠",
    },
    bold = {
        top_left = "┏",
        horizontal = "━",
        top_right = "┓",
        vertical = "┃",
        bottom_right = "┛",
        bottom_left = "┗",
        pointer = "┻",
        pointer_corner = "┣",
    },
}

--- Get the longest start of `text` that fits in `width` display cells.
---
---@param text string The text.
---@param width integer The display cells available.
---@return string # At least one character of `text`, even if it is wider than `width`.
local function _fit(text, width)
    local count = 1

    while count < vim.fn.strchars(text) and vim.fn.strdisplaywidth(vim.fn.strcharpart(text, 0, count + 1)) <= width do
        count = count + 1
    end

    return vim.fn.strcharpart(text, 0, count)
end

--- Split `text` into lines of at most `width` display cells, breaking at spaces.
---
--- Words wider than `width` are split. Empty lines are kept.
---
---@param text string The text, with lines separated by `\n`.
---@param width integer The display cells available on each line.
---@param tabstop integer How many spaces a tab is shown as.
---@return string[] # The wrapped lines.
local function _wrap(text, width, tabstop)
    local wrapped = {}

    for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
        local current = ""

        for piece in line:gsub("\t", string.rep(" ", tabstop)):gmatch("%s*%S+") do
            if current ~= "" and vim.fn.strdisplaywidth(current .. piece) > width then
                table.insert(wrapped, current)
                current = ""
                piece = piece:gsub("^%s+", "")
            end

            current = current .. piece

            while vim.fn.strdisplaywidth(current) > width do
                local head = _fit(current, width)
                table.insert(wrapped, head)
                current = current:sub(#head + 1)
            end
        end

        table.insert(wrapped, current)
    end

    return wrapped
end

--- Build the top border of a comment box: a pointer up at the code, and a title.
---
---@param characters sidecar._BoxCharacters The border style.
---@param width integer The inner width of the box.
---@param pointer integer The display column of the commented code, relative to the box.
---@param title string The title, e.g. `" L5 "`.
---@param border_highlight string The highlight group of the border.
---@param title_highlight string The highlight group of the title.
---@return table[] # The chunks of the virtual line.
local function _to_top_border(characters, width, pointer, title, border_highlight, title_highlight)
    ---@type string[] One character per display cell, including both corners.
    local cells = { characters.top_left }

    for _ = 1, width do
        table.insert(cells, characters.horizontal)
    end

    table.insert(cells, characters.top_right)

    ---@type integer?
    local pointer_cell = pointer <= width and pointer or nil
    title = _fit(title, width - 1)
    local title_width = vim.fn.strdisplaywidth(title)
    local start = math.max(2, (pointer_cell or 0) + 2)

    -- Put the title left of the pointer when there is no room right of it.
    if start + title_width - 1 > width then
        start = 2

        if pointer_cell and pointer_cell >= start and pointer_cell < start + title_width then
            pointer_cell = nil
        end
    end

    if pointer_cell == 0 then
        cells[1] = characters.pointer_corner
    elseif pointer_cell then
        cells[pointer_cell + 1] = characters.pointer
    end

    return {
        { table.concat(cells, "", 1, start), border_highlight },
        { title, title_highlight },
        { table.concat(cells, "", start + title_width + 1, width + 2), border_highlight },
    }
end

--- Build the box that shows a comment under its code.
---
---@param comment sidecar.Comment The comment.
---@param stale boolean True if the commented code changed.
---@param pointer integer The display column of the code the box points at.
---@param width integer The inner width of the box.
---@param tabstop integer How many spaces a tab in the comment is shown as.
---@return table[] # The value for the `virt_lines` extmark option.
local function _to_box(comment, stale, pointer, width, tabstop)
    local settings = require("sidecar._core.configuration").DATA.comment
    local characters = type(settings.border) == "string" and _BORDERS[settings.border] or _BORDERS.rounded
    local severity_highlight = M.get_severity_highlight(comment)
    -- The severity color wins over the stale color, which the title still shows.
    local border_highlight = severity_highlight or (stale and "SidecarCommentStale" or "SidecarCommentBorder")
    local title_highlight = stale and "SidecarCommentStale" or severity_highlight or "SidecarCommentTitle"
    local lines = comment.start_line == comment.end_line and tostring(comment.start_line)
        or string.format("%d-%d", comment.start_line, comment.end_line)
    local severity = severity_highlight and " · " .. M.get_severity(comment) or ""
    local title = string.format(" L%s%s%s ", lines, severity, stale and " · stale" or "")

    local box = {
        _to_top_border(characters, width, pointer, title, border_highlight, title_highlight),
    }

    for _, text in ipairs(_wrap(comment.body, width - 2, tabstop)) do
        local padding = string.rep(" ", width - 2 - vim.fn.strdisplaywidth(text))

        table.insert(box, {
            { characters.vertical, border_highlight },
            { " " .. text .. padding .. " ", "SidecarCommentText" },
            { characters.vertical, border_highlight },
        })
    end

    table.insert(box, {
        {
            characters.bottom_left .. string.rep(characters.horizontal, width) .. characters.bottom_right,
            border_highlight,
        },
    })

    return box
end

--- Draw comments in a buffer that holds `path`, replacing whatever was drawn before.
---
---@param bufnr integer The buffer. It may be a copy of the file, e.g. a picker preview.
---@param path string The file path relative to the repository root.
---@param comments sidecar.Comment[] Every comment of the repository. Only those on `path` are drawn.
---@param hidden boolean Whether to hide the comment boxes.
---@param editing integer? The id of a comment whose box is hidden because it is being edited.
---@return table<integer, sidecar._CommentMarks> # The extmarks of each drawn comment id.
local function _draw(bufnr, path, comments, hidden, editing)
    require("sidecar._core.highlight").define()
    vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)

    ---@type table<integer, sidecar._CommentMarks>
    local marks = {}
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local line_count = #lines
    local sign = require("sidecar._core.configuration").DATA.comment.sign
    local tabstop = vim.bo[bufnr].tabstop
    local window = vim.fn.bufwinid(bufnr)
    local width = editor.get_width(window ~= -1 and window or vim.api.nvim_get_current_win())

    for _, comment in ipairs(comments) do
        if comment.path == path then
            local start_row = math.min(comment.start_line, line_count) - 1
            local end_row = math.max(math.min(comment.end_line, line_count) - 1, start_row)
            local stale = M.is_stale(comment, lines)
            local highlight = M.get_severity_highlight(comment) or (stale and "SidecarCommentStale" or "SidecarComment")
            -- The box points at the first character of the line right above it.
            local indent = lines[end_row + 1]:match("^%s*"):gsub("\t", string.rep(" ", tabstop))
            local pointer = #indent
            local shown = not hidden and comment.id ~= editing

            marks[comment.id] = {
                anchor = vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, start_row, 0, {
                    end_row = end_row,
                    end_col = 0,
                    end_right_gravity = true,
                }),
                display = vim.api.nvim_buf_set_extmark(bufnr, M.NAMESPACE, end_row, 0, {
                    virt_lines = shown and _to_box(comment, stale, pointer, width, tabstop) or nil,
                    -- The sign sits on the line the comment is drawn under.
                    sign_text = sign or nil,
                    sign_hl_group = sign and highlight or nil,
                }),
            }
        end
    end

    return marks
end

--- Draw the saved comments of a buffer, replacing whatever was drawn before.
---
--- Does nothing for buffers outside a git repository.
---
---@param bufnr integer The buffer.
function M.render(bufnr)
    local name = vim.api.nvim_buf_get_name(bufnr)

    if name == "" or vim.bo[bufnr].buftype ~= "" then
        return
    end

    local root, path = git.locate(name)

    if not root or not path then
        return
    end

    local data, message = _load(root)

    if not data then
        _error(message or "Could not read the comments.")

        return
    end

    -- Draw from the saved positions. They match the file on disk, which is
    -- what the buffer holds after it is (re)loaded. Positions of edits are
    -- saved when the buffer is written.
    _BUFFERS[bufnr] = { root = root, path = path, marks = _draw(bufnr, path, data.comments, _HIDDEN, _EDITING[bufnr]) }
    _track_writes(bufnr, root)
end

--- Draw the comments of a tracked buffer again, keeping their unsaved positions.
---
---@param bufnr integer The buffer.
---@param data sidecar._CommentData The comments, with the latest positions from open buffers.
local function _redraw(bufnr, data)
    local tracked = _BUFFERS[bufnr]

    if tracked and vim.api.nvim_buf_is_loaded(bufnr) then
        tracked.marks = _draw(bufnr, tracked.path, data.comments, _HIDDEN, _EDITING[bufnr])
    end
end

--- Show or hide comment boxes in all buffers, keeping their signs and tracked positions.
function M.toggle()
    _HIDDEN = not _HIDDEN

    ---@type table<string, sidecar._CommentData>
    local repositories = {}

    -- Synchronize every repository before redrawing any of its buffers.
    for bufnr, tracked in pairs(_BUFFERS) do
        if vim.api.nvim_buf_is_valid(bufnr) and not repositories[tracked.root] then
            repositories[tracked.root] = _load_synced(tracked.root)
        end
    end

    for bufnr, tracked in pairs(_BUFFERS) do
        local data = repositories[tracked.root]

        if data then
            _redraw(bufnr, data)
        end
    end
end

--- Find the comment that covers a line.
---
---@param data sidecar._CommentData The comments.
---@param path string The file path relative to the repository root.
---@param line integer The 1-based line.
---@return integer? # The index of the comment in `data.comments`.
local function _find_at_line(data, path, line)
    for index, comment in ipairs(data.comments) do
        if comment.path == path and comment.start_line <= line and line <= comment.end_line then
            return index
        end
    end

    return nil
end

--- Get the current buffer, its repository root, and its path relative to the root.
---
--- Reports an error when the buffer is not a file inside a git repository.
---
---@return integer? # The buffer.
---@return string? # The repository root.
---@return string? # The file path relative to the root.
local function _get_current_file()
    local bufnr = vim.api.nvim_get_current_buf()
    local name = vim.api.nvim_buf_get_name(bufnr)

    if name == "" or vim.bo[bufnr].buftype ~= "" then
        _error(string.format('Only files can have comments. Buffer %d is "%s".', bufnr, name))

        return nil
    end

    local root, path = git.locate(name)

    if not root then
        _error(path or "Not inside a git repository.")

        return nil
    end

    return bufnr, root, path
end

--- Get the value to save as the severity of a comment. Nits are saved without one.
---
---@param severity sidecar.CommentSeverity? The severity.
---@return sidecar.CommentSeverity? # The severity, or nil for a nit.
local function _to_saved_severity(severity)
    return severity ~= "nit" and severity or nil
end

--- Write a comment about some code, or edit the comment on the cursor line.
---
---@param range sidecar.CommentRange? The code to comment on. Defaults to the
---    cursor position, and then edits the comment already on that line.
---@param severity sidecar.CommentSeverity? The severity of a new comment. Without a range,
---    changes the severity of the comment on the cursor line instead of editing it.
function M.comment(range, severity)
    if severity ~= nil and not vim.list_contains(M.SEVERITIES, severity) then
        _error(
            string.format(
                'Unknown comment severity "%s". Expected "major", "minor", "nit", or "private".',
                tostring(severity)
            )
        )

        return
    end

    local bufnr, root, path = _get_current_file()

    if not bufnr or not root or not path then
        return
    end

    local data = _load_synced(root)

    if not data then
        return
    end

    ---@type sidecar.Comment?
    local existing = nil

    if not range then
        local cursor = vim.api.nvim_win_get_cursor(0)
        local index = _find_at_line(data, path, cursor[1])
        existing = index and data.comments[index]
        range = { first_line = cursor[1], last_line = cursor[1], column = cursor[2] + 1 }
    end

    if existing and severity then
        existing.severity = _to_saved_severity(severity)

        if _save(root, data) then
            M.render(bufnr)
        end

        return
    end

    local line_count = vim.api.nvim_buf_line_count(bufnr)

    if range.first_line < 1 or range.last_line > line_count or range.first_line > range.last_line then
        _error(
            string.format(
                "Lines %d-%d are outside the buffer, which has %d lines.",
                range.first_line,
                range.last_line,
                line_count
            )
        )

        return
    end

    local anchor_text = vim.api.nvim_buf_get_lines(bufnr, range.first_line - 1, range.first_line, false)[1]
    local editor_row = (existing and existing.end_line or range.last_line) - 1
    local initial = existing and vim.split(existing.body, "\n", { plain = true }) or {}
    local shown_severity = _to_saved_severity(severity or (existing and existing.severity))

    if existing then
        -- The editor opens where the box is drawn. Hide the box so the comment is not shown twice.
        _EDITING[bufnr] = existing.id
        _redraw(bufnr, data)
    end

    editor.open({
        window = vim.api.nvim_get_current_win(),
        row = math.min(editor_row, line_count - 1),
        lines = initial,
        title = shown_severity and string.format(" Sidecar %s comment (:w save, q cancel) ", shown_severity) or nil,
        on_save = function(body)
            -- Read again: comments may have changed while the editor was open.
            local latest = _load_synced(root)

            if not latest then
                return
            end

            local index = nil

            for candidate, comment in ipairs(latest.comments) do
                if existing and comment.id == existing.id then
                    index = candidate
                end
            end

            if body == "" then
                if not index then
                    return
                end

                table.remove(latest.comments, index)
            elseif index then
                latest.comments[index].body = body
            else
                table.insert(latest.comments, {
                    id = latest.next_id,
                    path = path,
                    start_line = range.first_line,
                    end_line = range.last_line,
                    col = range.column,
                    body = body,
                    anchor_text = anchor_text,
                    severity = _to_saved_severity(severity),
                })
                latest.next_id = latest.next_id + 1
            end

            if _save(root, latest) then
                M.render(bufnr)
            end
        end,
        on_close = function()
            if not existing then
                return
            end

            _EDITING[bufnr] = nil
            local latest = _load_synced(root)

            if latest then
                _redraw(bufnr, latest)
            end
        end,
    })

    if not existing then
        vim.cmd.startinsert()
    end
end

--- Delete the comment on the cursor line.
function M.delete_at_cursor()
    local bufnr, root, path = _get_current_file()

    if not bufnr or not root or not path then
        return
    end

    local data = _load_synced(root)

    if not data then
        return
    end

    local line = vim.api.nvim_win_get_cursor(0)[1]
    local index = _find_at_line(data, path, line)

    if not index then
        vim.notify(string.format("Sidecar: There is no comment on line %d of %s.", line, path), vim.log.levels.WARN)

        return
    end

    table.remove(data.comments, index)

    if _save(root, data) then
        M.render(bufnr)
    end
end

--- Find a comment by its id.
---
---@param data sidecar._CommentData The comments.
---@param id integer The id of the comment.
---@return integer? # The index of the comment in `data.comments`.
local function _find_by_id(data, id)
    for index, comment in ipairs(data.comments) do
        if comment.id == id then
            return index
        end
    end

    return nil
end

--- Delete a comment and draw the comments of its file again.
---
---@param root string The repository root.
---@param data sidecar._CommentData The comments, with the latest positions from open buffers.
---@param index integer The index of the comment in `data.comments`.
local function _remove(root, data, index)
    local path = table.remove(data.comments, index).path

    if not _save(root, data) then
        return
    end

    for bufnr, tracked in pairs(_BUFFERS) do
        if tracked.root == root and tracked.path == path then
            _redraw(bufnr, data)
        end
    end
end

--- Delete a comment by its id, after asking when the code it points at is still there.
---
--- A comment whose file is gone or whose code changed is deleted without asking. Such a comment
--- cannot be reached from its file to delete it there.
---
---@param root string The repository root.
---@param id integer The id of the comment.
function M.delete(root, id)
    local data = _load_synced(root)

    if not data then
        return
    end

    local index = _find_by_id(data, id)

    if not index then
        _error(string.format("There is no comment with id %d.", id))

        return
    end

    local comment = data.comments[index]

    if M.is_stale(comment, M.read_lines(root, comment.path)) then
        _remove(root, data, index)

        return
    end

    local question = string.format("Delete the comment on line %d of %s?", comment.start_line, comment.path)

    -- "No" comes first: pickers preselect the first item, so a reflexive <CR> keeps the comment.
    vim.ui.select({ "No", "Yes" }, { prompt = question }, function(choice)
        if choice ~= "Yes" then
            return
        end

        -- Read again: comments may have changed while the question was open.
        local latest = _load_synced(root)
        local latest_index = latest and _find_by_id(latest, id)

        if latest and latest_index then
            _remove(root, latest, latest_index)
        end
    end)
end

--- Get every comment of the repository of the current directory, sorted by file and line.
---
---@return string? # The repository root, or nil on error (already reported).
---@return sidecar.Comment[] # The comments.
---@return string? # The overall review summary, if one is saved.
function M.all()
    local root, message = git.root(vim.fn.getcwd())

    if not root then
        _error(message or "Not inside a git repository.")

        return nil, {}
    end

    local data = _load_synced(root)

    if not data then
        return nil, {}
    end

    table.sort(data.comments, function(left, right)
        if left.path ~= right.path then
            return left.path < right.path
        end

        if left.start_line ~= right.start_line then
            return left.start_line < right.start_line
        end

        return left.col < right.col
    end)

    return root, data.comments, data.summary
end

--- Write the overall review summary of the repository of the current directory, or edit the
--- one already saved. Saving an empty summary deletes it.
---
---@param on_close fun(saved: boolean)? Called once when the editor closes, after saving if the user saved.
function M.summary(on_close)
    local root, _, summary = M.all()

    if not root then
        return
    end

    editor.open({
        lines = summary and vim.split(summary, "\n", { plain = true }) or {},
        title = " Sidecar review summary (:w save, q cancel) ",
        height = require("sidecar._core.configuration").DATA.comment.summary_height,
        on_save = function(body)
            -- Read again: comments may have changed while the editor was open.
            local latest = _load_synced(root)

            if not latest then
                return
            end

            latest.summary = body ~= "" and body or nil
            _save(root, latest)
        end,
        on_close = on_close,
    })

    if not summary then
        vim.cmd.startinsert()
    end
end

--- Preview a comment in the snacks picker, with the comments of its file drawn.
---
--- Snacks previews a file that is not loaded in its own scratch buffer, which has no comments.
--- Draw them there. A loaded buffer is shown as it is, with the comments it already has.
---
---@param ctx table The snacks preview context. `ctx.buf` is the buffer the preview shows.
---@return boolean? # False when snacks could not preview the file.
local function _preview_snacks_item(ctx)
    local result = require("snacks").picker.preview.file(ctx)
    local file = vim.tbl_get(ctx.item, "item", "user_data", "sidecar")

    if result == false or not file or ctx.buf == ctx.item.buf then
        return result
    end

    -- Skip previews that show a message instead of the file, e.g. for an empty file.
    local lines = M.read_lines(file.root, file.path)

    if not lines or vim.api.nvim_buf_line_count(ctx.buf) ~= #lines then
        return result
    end

    local data, message = _load(file.root)

    if not data then
        _error(message or "Could not read the comments.")

        return result
    end

    _draw(ctx.buf, file.path, data.comments, _HIDDEN)

    return result
end

--- Show every comment in the sidebar (or the quickfix list, Trouble, or the snacks picker).
---
--- When the sidebar shows the comments, close it instead.
function M.list()
    if sidebar.is_showing("comments") then
        sidebar.close()

        return
    end

    local root, comments = M.all()

    if not root then
        return
    end

    if vim.tbl_isempty(comments) then
        vim.notify("Sidecar: There are no comments.", vim.log.levels.WARN)

        return
    end

    local items = {}

    for _, comment in ipairs(comments) do
        table.insert(items, {
            filename = vim.fs.joinpath(root, comment.path),
            lnum = comment.start_line,
            end_lnum = comment.end_line,
            col = comment.col,
            text = vim.split(comment.body, "\n", { plain = true })[1],
            type = _SEVERITY_TYPES[M.get_severity(comment)],
            user_data = { sidecar = { root = root, path = comment.path } },
        })
    end

    _LIST_ID = list.set(_LIST_ID, "Sidecar comments", items, 1)
    list.open(_LIST_ID, {
        snacks = { preview = _preview_snacks_item },
        sidebar = require("sidecar._commands.comment.sidebar").VIEW,
    })
end

--- Delete every comment and the summary of the repository of the current directory, after asking.
function M.clear()
    local root, comments, summary = M.all()

    if not root then
        return
    end

    if vim.tbl_isempty(comments) and not summary then
        vim.notify("Sidecar: There are no comments.", vim.log.levels.WARN)

        return
    end

    local question = string.format("Delete all %d sidecar comments%s?", #comments, summary and " and the summary" or "")

    -- "No" comes first: pickers preselect the first item, so a reflexive <CR> keeps the comments.
    vim.ui.select({ "No", "Yes" }, { prompt = question }, function(choice)
        if choice ~= "Yes" then
            return
        end

        local data = _load_synced(root)

        if not data then
            return
        end

        local count = #data.comments
        local had_summary = data.summary ~= nil
        data.comments = {}
        data.summary = nil

        if not _save(root, data) then
            return
        end

        for bufnr, tracked in pairs(_BUFFERS) do
            if tracked.root == root and vim.api.nvim_buf_is_valid(bufnr) then
                vim.api.nvim_buf_clear_namespace(bufnr, M.NAMESPACE, 0, -1)
                tracked.marks = {}
            end
        end

        vim.notify(
            string.format("Sidecar: Deleted %d comments%s.", count, had_summary and " and the summary" or ""),
            vim.log.levels.INFO
        )
    end)
end

return M
