--- A small floating window for writing a comment, shown under the commented code.

local M = {}

local _COUNTER = 0

---@class sidecar._EditorOptions
---@field window integer The window that shows the commented code.
---@field row integer The 0-based buffer row to open the editor under.
---@field lines string[] The initial text.
---@field on_save fun(body: string): nil Called with the text when the user saves.

--- Remove empty lines from the end of `lines`.
---
---@param lines string[] The text.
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
--- Save with `:w` or `<C-s>`. Cancel with `q` or `<Esc>` in normal mode.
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

    local window = vim.api.nvim_open_win(bufnr, true, {
        relative = "win",
        win = options.window,
        bufpos = { options.row, 0 },
        row = 1,
        col = 0,
        width = M.get_width(options.window),
        height = settings.height,
        border = settings.border,
        style = "minimal",
        title = " Sidecar comment (:w save, q cancel) ",
        title_pos = "left",
    })
    vim.wo[window].wrap = true

    local function close()
        if vim.api.nvim_win_is_valid(window) then
            vim.api.nvim_win_close(window, true)
        end
    end

    local function save()
        local body = _join(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false))
        vim.bo[bufnr].modified = false
        vim.cmd.stopinsert()
        close()
        options.on_save(body)
    end

    vim.api.nvim_create_autocmd("BufWriteCmd", {
        buffer = bufnr,
        desc = "Sidecar: Save the comment.",
        callback = save,
    })

    vim.keymap.set({ "n", "i" }, "<C-s>", save, { buffer = bufnr, desc = "Sidecar: Save the comment." })
    vim.keymap.set("n", "q", close, { buffer = bufnr, desc = "Sidecar: Cancel the comment." })
    vim.keymap.set("n", "<Esc>", close, { buffer = bufnr, desc = "Sidecar: Cancel the comment." })

    return bufnr
end

return M
