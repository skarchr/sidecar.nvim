--- Turn comments into text: review feedback for an AI agent, or your own notes.

local comments_runner = require("sidecar._commands.comment.runner")
local store = require("sidecar._core.store")

local M = {}

local _FILE = "review.md"

---@class sidecar._ExportOptions
---@field header string The line above the numbered comments.
---@field include_snippet boolean Add the commented code to each comment.
---@field summary string? The overall review comment, placed first.

--- Describe where a comment points, e.g. `lua/foo.lua:10-14 (col 5)`.
---
---@param comment sidecar.Comment The comment.
---@return string # The location.
local function _format_location(comment)
    local location = string.format("%s:%d", comment.path, comment.start_line)

    if comment.end_line > comment.start_line then
        location = string.format("%s-%d", location, comment.end_line)
    end

    if comment.col > 1 then
        location = string.format("%s (col %d)", location, comment.col)
    end

    return location
end

--- Format the summary, followed by the comments as a numbered markdown list.
---
---@param comments sidecar.Comment[] The comments, already sorted.
---@param options sidecar._ExportOptions How to format them.
---@param read_lines fun(path: string): string[]? Returns the current lines of a file.
---@return string[] # The lines of the text.
function M.format(comments, options, read_lines)
    local output = {}

    if options.summary then
        vim.list_extend(output, vim.split(options.summary, "\n", { plain = true }))

        if not vim.tbl_isempty(comments) then
            table.insert(output, "")
        end
    end

    if not vim.tbl_isempty(comments) then
        vim.list_extend(output, { options.header, "" })
    end

    for number, comment in ipairs(comments) do
        local prefix = string.format("%d. ", number)
        local indent = string.rep(" ", #prefix)
        local lines = read_lines(comment.path)
        local heading = prefix .. _format_location(comment)
        local severity = comments_runner.get_severity(comment)

        -- Nits are the default, so only the severities above them are named.
        if severity ~= "nit" then
            heading = string.format("%s [%s]", heading, severity)
        end

        if comments_runner.is_stale(comment, lines) then
            heading = heading .. " [stale: code moved]"
        end

        table.insert(output, heading)

        for _, line in ipairs(vim.split(comment.body, "\n", { plain = true })) do
            table.insert(output, line == "" and "" or indent .. line)
        end

        if options.include_snippet and lines then
            local language = vim.filetype.match({ filename = comment.path }) or ""
            table.insert(output, indent .. "```" .. language)

            for index = comment.start_line, math.min(comment.end_line, #lines) do
                table.insert(output, lines[index] == "" and "" or indent .. lines[index])
            end

            table.insert(output, indent .. "```")
        end
    end

    return output
end

--- Copy the summary and the comments to the configured register and to `<git-dir>/sidecar/review.md`.
---
---@param lens sidecar.ExportLens Which header to use.
local function _export(lens)
    local root, all, summary = comments_runner.all()

    if not root then
        return
    end

    -- Private comments are the user's own reminders, not feedback for the agent.
    local comments = vim.tbl_filter(function(comment)
        return comments_runner.get_severity(comment) ~= "private"
    end, all)

    if vim.tbl_isempty(comments) and not summary then
        vim.notify("Sidecar: There are no comments to export.", vim.log.levels.WARN)

        return
    end

    local settings = require("sidecar._core.configuration").DATA.export
    local options = { header = settings.header[lens], include_snippet = settings.include_snippet, summary = summary }
    local lines = M.format(comments, options, function(path)
        return comments_runner.read_lines(root, path)
    end)

    local register = settings.register

    -- Without a clipboard provider, Neovim cannot set the selection registers.
    if (register == "+" or register == "*") and vim.fn.has("clipboard") == 0 then
        register = '"'
    end

    vim.fn.setreg(register, table.concat(lines, "\n") .. "\n", "l")

    local path, message = store.write_lines(root, _FILE, lines)

    if not path then
        vim.notify("Sidecar: " .. (message or "Could not write the review file."), vim.log.levels.ERROR)

        return
    end

    local files = {}

    for _, comment in ipairs(comments) do
        files[comment.path] = true
    end

    vim.notify(
        string.format(
            'Sidecar: Exported %d comments from %d files%s as %s to register %s and "%s".',
            #comments,
            vim.tbl_count(files),
            summary and " with a summary" or "",
            lens,
            register,
            path
        ),
        vim.log.levels.INFO
    )
end

--- Copy the summary and all comments except private ones to the configured register and to
--- `<git-dir>/sidecar/review.md`.
---
--- With `comment.summary_prompt = "export"`, a review export first opens the summary editor.
---
---@param lens sidecar.ExportLens? Which header to use. Defaults to `"review"` while a review
---    session is running or when a summary is saved, and `"notes"` otherwise.
function M.export(lens)
    if lens and lens ~= "review" and lens ~= "notes" then
        vim.notify(
            string.format('Sidecar export: Unknown lens "%s". Expected "review" or "notes".', tostring(lens)),
            vim.log.levels.ERROR
        )

        return
    end

    local root, _, summary = comments_runner.all()

    if not root then
        return
    end

    local resolved = lens
        or ((require("sidecar._commands.review.runner").is_active() or summary) and "review" or "notes")

    if resolved == "review" and require("sidecar._core.configuration").DATA.comment.summary_prompt == "export" then
        comments_runner.summary(function()
            _export(resolved)
        end)

        return
    end

    _export(resolved)
end

--- Open the last export, `<git-dir>/sidecar/review.md`, in the current window.
---
--- Editing the file changes only the file, not the register.
function M.open()
    local root, root_message = require("sidecar._core.git").root(vim.fn.getcwd())

    if not root then
        vim.notify("Sidecar: " .. (root_message or "Not inside a git repository."), vim.log.levels.ERROR)

        return
    end

    local path, path_message = store.path(root, _FILE)

    if not path then
        vim.notify("Sidecar: " .. (path_message or "Could not find the git directory."), vim.log.levels.ERROR)

        return
    end

    local stat = vim.uv.fs_lstat(path)

    if not stat then
        vim.notify(
            string.format('Sidecar: There is no export in "%s" yet. Run :Sidecar export first.', path),
            vim.log.levels.WARN
        )

        return
    end

    -- Saving the buffer would write to wherever a symlink points, e.g. outside the repository.
    if stat.type ~= "file" then
        vim.notify(
            string.format('Sidecar: Could not open "%s": it is a %s, not a file.', path, stat.type),
            vim.log.levels.ERROR
        )

        return
    end

    vim.cmd.edit(vim.fn.fnameescape(path))
end

return M
