--- A small floating window for writing a comment, shown under the commented code.

local M = {}

local _COUNTER = 0

local _TITLE = " Sidecar comment (:w save, q cancel) "

---@class sidecar._EditorOptions
---@field window integer? The window that shows the commented code. Without it, the editor opens
---    in the middle of the screen.
---@field row integer? The 0-based buffer row to open the editor under. Required with `window`.
---@field lines string[] The initial text.
---@field title string? The title of the editor window.
---@field height integer? The height of the editor window. Defaults to `comment.height`.
---@field on_save fun(body: string): nil Called with the text when the user saves.
---@field on_close fun(saved: boolean)? Called once when the editor closes, after `on_save` if the user saved.

--- Join `lines` with newlines, dropping blank lines at the end.
---
---@param lines string[] The text. Trailing blank lines are removed in place.
---@return string # The trimmed text, joined with newlines.
local function _join(lines)
    while #lines > 0 and vim.trim(lines[#lines]) == "" do
        table.remove(lines)
    end

    return table.concat(lines, "\n")
end

--- Get the inner width of the comment editor, and of the boxes that draw saved comments.
---
--- Fits the box, borders included, into the text area of `window`.
---
---@param window integer The window that shows the commented code.
---@return integer # The width in display cells, without the borders.
function M.get_width(window)
    local settings = require("sidecar._core.configuration").DATA.comment
    local text_width = vim.api.nvim_win_get_width(window) - vim.fn.getwininfo(window)[1].textoff

    return math.max(math.min(settings.width, text_width - 2), 20)
end

--- Open the comment editor.
---
--- Save with `:w` or `<C-s>`. Cancel with `q` or `<Esc>` in normal mode, which asks before discarding
--- unsaved changes.
---
---@param options sidecar._EditorOptions How to open the editor.
---@return integer # The editor buffer.
function M.open(options)
    local settings = require("sidecar._core.configuration").DATA.comment

    _COUNTER = _COUNTER + 1

    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(bufnr, "sidecar://comment/" .. _COUNTER)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, options.lines)
    vim.bo[bufnr].buftype = "acwrite"
    vim.bo[bufnr].bufhidden = "wipe"
    vim.bo[bufnr].filetype = "markdown"
    vim.bo[bufnr].modified = false

    local height = options.height or settings.height

    ---@type vim.api.keyset.win_config
    local config = {
        height = height,
        border = settings.border,
        style = "minimal",
        title = options.title or _TITLE,
        title_pos = "left",
    }

    if options.window then
        config.relative = "win"
        config.win = options.window
        config.bufpos = { assert(options.row, "row is required with window"), 0 }
        config.row = 1
        config.col = 0
        config.width = M.get_width(options.window)
    else
        -- The border takes one cell on each side.
        config.relative = "editor"
        config.width = math.max(math.min(settings.width, vim.o.columns - 4), 20)
        config.height = math.max(math.min(height, vim.o.lines - 4), 1)
        config.row = math.max(math.floor((vim.o.lines - config.height - 2) / 2), 0)
        config.col = math.max(math.floor((vim.o.columns - config.width - 2) / 2), 0)
    end

    local window = vim.api.nvim_open_win(bufnr, true, config)
    vim.wo[window].wrap = true

    local saving = false
    local closed = false

    --- Call `on_close` the first time the editor closes. Saving and wiping the buffer both report it.
    ---
    ---@param saved boolean True if the user saved.
    local function report_closed(saved)
        if closed then
            return
        end

        closed = true

        if options.on_close then
            options.on_close(saved)
        end
    end

    local function close()
        if vim.api.nvim_win_is_valid(window) then
            vim.api.nvim_win_close(window, true)
        end
    end

    --- Close the editor, after asking for confirmation if there are unsaved changes.
    local function cancel()
        if not vim.bo[bufnr].modified then
            close()

            return
        end

        -- "No" comes first: pickers preselect the first item, so a reflexive <CR> keeps the text.
        vim.ui.select({ "No", "Yes" }, { prompt = "Discard the unsaved comment?" }, function(choice)
            if choice == "Yes" then
                close()
            end
        end)
    end

    local function save()
        local body = _join(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
        vim.bo[bufnr].modified = false
        vim.cmd.stopinsert()
        saving = true
        close()
        options.on_save(body)
        report_closed(true)
    end

    -- `save` wipes the buffer. Without `nested`, its BufWipeout autocommands would not run, and plugins
    -- that track buffers (e.g. vim.diagnostic) would keep the wiped buffer number around.
    vim.api.nvim_create_autocmd("BufWriteCmd", {
        buffer = bufnr,
        nested = true,
        desc = "Sidecar: Save the comment.",
        callback = save,
    })

    -- Closing the window in any way wipes the buffer (bufhidden=wipe).
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = bufnr,
        once = true,
        desc = "Sidecar: Report that the comment editor closed.",
        callback = function()
            if not saving then
                report_closed(false)
            end
        end,
    })

    vim.keymap.set({ "n", "i" }, "<C-s>", save, { buffer = bufnr, desc = "Sidecar: Save the comment." })
    vim.keymap.set("n", "q", cancel, { buffer = bufnr, desc = "Sidecar: Cancel the comment." })
    vim.keymap.set("n", "<Esc>", cancel, { buffer = bufnr, desc = "Sidecar: Cancel the comment." })

    return bufnr
end

return M
