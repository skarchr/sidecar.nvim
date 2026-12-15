--- Register the `:Sidecar` command, the `<Plug>` mappings, and the autocommand that draws saved comments.
---
--- Keep this file small: it runs on every Neovim startup. Everything else is lazy-loaded from `lua/`.

if vim.g.loaded_sidecar then
    return
end

vim.g.loaded_sidecar = true

-- Older versions lack APIs used below, e.g. `vim.uv`, and would fail on every file opened.
if vim.fn.has("nvim-0.11") == 0 then
    vim.notify("sidecar.nvim needs Neovim 0.11 or newer. It is turned off.", vim.log.levels.ERROR)

    return
end

--- Build a subcommand that takes no arguments.
---
---@param name string The subcommand name, used in error messages.
---@param callback fun(): nil The function to run.
---@return sidecar.Subcommand # The subcommand.
local function _without_arguments(name, callback)
    return {
        run = function(arguments)
            if #arguments > 0 then
                vim.notify(
                    string.format('Sidecar %s: Unexpected argument "%s".', name, arguments[1]),
                    vim.log.levels.ERROR
                )

                return
            end

            callback()
        end,
    }
end

--- Build a subcommand with one optional argument.
---
---@param name string The subcommand name, used in error messages.
---@param default fun(options: table): nil Runs when no argument is given.
---@param choices table<string, fun(options: table): nil> Runs the function named by the argument.
---@return sidecar.Subcommand # The subcommand.
local function _with_choices(name, default, choices)
    return {
        run = function(arguments, options)
            if #arguments == 0 then
                default(options)

                return
            end

            local choice = choices[arguments[1]]

            if not choice or #arguments > 1 then
                vim.notify(
                    string.format('Sidecar %s: Unknown argument "%s".', name, table.concat(arguments, " ")),
                    vim.log.levels.ERROR
                )

                return
            end

            choice(options)
        end,
        complete = function(prefix)
            return vim.tbl_filter(function(word)
                return vim.startswith(word, prefix)
            end, vim.tbl_keys(choices))
        end,
    }
end

--- Get the code that `:[range]Sidecar comment` points at.
---
---@param options table The `:command` options.
---@return sidecar.CommentRange? # The commented lines, or nil without a range.
local function _get_comment_range(options)
    if options.range == 0 then
        return nil
    end

    -- Only trust the column of '< when the command came from a visual selection.
    local from_visual = vim.fn.line("'<") == options.line1 and vim.fn.line("'>") == options.line2

    return {
        first_line = options.line1,
        last_line = options.line2,
        column = from_visual and vim.fn.col("'<") or 1,
    }
end

---@type table<string, sidecar.Subcommand>
local _SUBCOMMANDS = {
    review = {
        run = function(arguments)
            if #arguments > 1 then
                vim.notify(
                    string.format('Sidecar review: Unexpected argument "%s".', arguments[2]),
                    vim.log.levels.ERROR
                )

                return
            end

            if arguments[1] == "pick" then
                require("sidecar").review_pick()
            else
                require("sidecar").review(arguments[1])
            end
        end,
        complete = function(prefix)
            local candidates = { "pick" }
            -- Only ask git while completing. Outside a repository there are just no branches to offer.
            local result = vim.system(
                { "git", "for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes", "refs/tags" },
                { text = true }
            ):wait()

            if result.code == 0 then
                vim.list_extend(candidates, vim.split(result.stdout or "", "\n", { trimempty = true }))
            end

            return vim.tbl_filter(function(word)
                return vim.startswith(word, prefix)
            end, candidates)
        end,
    },
    next = _without_arguments("next", function()
        require("sidecar").next()
    end),
    skip = _without_arguments("skip", function()
        require("sidecar").skip()
    end),
    prev = _without_arguments("prev", function()
        require("sidecar").prev()
    end),
    done = _without_arguments("done", function()
        require("sidecar").done()
    end),
    checklist = _without_arguments("checklist", function()
        require("sidecar").checklist()
    end),
    toggle = _without_arguments("toggle", function()
        require("sidecar").toggle_reviewed()
    end),
    search = {
        run = function(arguments, options)
            local mode = arguments[1]

            if mode ~= nil and mode ~= "files" and mode ~= "grep" then
                vim.notify(
                    string.format('Sidecar search: Unknown mode "%s". Expected "files" or "grep".', mode),
                    vim.log.levels.ERROR
                )

                return
            end

            -- The text after the mode, exactly as typed: joining the arguments would squash repeated spaces.
            -- `:Sidecar` has no `-bar`, so `|` and `"` are part of the text too.
            local query = mode and options.args:match("^%s*%S+%s+%S+%s(.+)$") or nil
            require("sidecar").search(mode, query)
        end,
        complete = function(prefix)
            -- Only the mode is completed: the text after it is free.
            if prefix:find("%s") then
                return {}
            end

            return vim.tbl_filter(function(word)
                return vim.startswith(word, prefix)
            end, { "files", "grep" })
        end,
    },
    diff = _without_arguments("diff", function()
        require("sidecar").toggle_diff()
    end),
    hunk = _with_choices("hunk", function()
        vim.notify('Sidecar hunk: Expected "next" or "prev".', vim.log.levels.ERROR)
    end, {
        next = function()
            require("sidecar").next_hunk()
        end,
        prev = function()
            require("sidecar").prev_hunk()
        end,
    }),
    comment = _with_choices("comment", function(options)
        require("sidecar").comment(_get_comment_range(options))
    end, {
        major = function(options)
            require("sidecar").comment(_get_comment_range(options), "major")
        end,
        minor = function(options)
            require("sidecar").comment(_get_comment_range(options), "minor")
        end,
        nit = function(options)
            require("sidecar").comment(_get_comment_range(options), "nit")
        end,
        private = function(options)
            require("sidecar").comment(_get_comment_range(options), "private")
        end,
        delete = function()
            require("sidecar").delete_comment()
        end,
        summary = function()
            require("sidecar").summary()
        end,
    }),
    comments = _with_choices("comments", function()
        require("sidecar").list_comments()
    end, {
        toggle = function()
            require("sidecar").toggle_comments()
        end,
        clear = function()
            require("sidecar").clear_comments()
        end,
    }),
    export = _with_choices("export", function()
        require("sidecar").export()
    end, {
        review = function()
            require("sidecar").export("review")
        end,
        notes = function()
            require("sidecar").export("notes")
        end,
        open = function()
            require("sidecar").open_export()
        end,
    }),
}

vim.api.nvim_create_user_command("Sidecar", function(options)
    local name = options.fargs[1]
    local subcommand = _SUBCOMMANDS[name]

    if not subcommand then
        vim.notify(string.format('Sidecar: Unknown subcommand "%s".', name or ""), vim.log.levels.ERROR)

        return
    end

    subcommand.run(vim.list_slice(options.fargs, 2), options)
end, {
    nargs = "+",
    range = true,
    desc = "Run a sidecar subcommand.",
    complete = function(arg_lead, command_line, _)
        local name, subcommand_arg_lead = command_line:match("^[%s%d,'<>]*Sidecar[!]*%s+(%S+)%s+(.*)$")

        if name and subcommand_arg_lead and _SUBCOMMANDS[name] and _SUBCOMMANDS[name].complete then
            return _SUBCOMMANDS[name].complete(subcommand_arg_lead)
        end

        if command_line:match("^[%s%d,'<>]*Sidecar[!]*%s+%S*$") then
            return vim.tbl_filter(function(key)
                return vim.startswith(key, arg_lead)
            end, vim.tbl_keys(_SUBCOMMANDS))
        end

        return {}
    end,
})

vim.keymap.set("n", "<Plug>(SidecarNext)", function()
    require("sidecar").next()
end, { desc = "Sidecar: Mark the file reviewed and open the next unreviewed file." })

vim.keymap.set("n", "<Plug>(SidecarSkip)", function()
    require("sidecar").skip()
end, { desc = "Sidecar: Open the next unreviewed file without marking the file reviewed." })

vim.keymap.set("n", "<Plug>(SidecarPrev)", function()
    require("sidecar").prev()
end, { desc = "Sidecar: Open the previous file in the review checklist." })

vim.keymap.set("n", "<Plug>(SidecarChecklist)", function()
    require("sidecar").checklist()
end, { desc = "Sidecar: Show or hide the review checklist." })

vim.keymap.set("n", "<Plug>(SidecarToggleReviewed)", function()
    require("sidecar").toggle_reviewed()
end, { desc = "Sidecar: Toggle the reviewed mark of the file." })

vim.keymap.set("n", "<Plug>(SidecarToggleDiff)", function()
    require("sidecar").toggle_diff()
end, { desc = "Sidecar: Show or hide the inline diff." })

vim.keymap.set("n", "<Plug>(SidecarNextHunk)", function()
    require("sidecar").next_hunk()
end, { desc = "Sidecar: Go to the next change of the inline diff." })

vim.keymap.set("n", "<Plug>(SidecarPrevHunk)", function()
    require("sidecar").prev_hunk()
end, { desc = "Sidecar: Go to the previous change of the inline diff." })

vim.keymap.set("n", "<Plug>(SidecarSearchFiles)", function()
    require("sidecar").search("files")
end, { desc = "Sidecar: Search the paths of the changed files." })

vim.keymap.set("n", "<Plug>(SidecarSearchGrep)", function()
    require("sidecar").search("grep")
end, { desc = "Sidecar: Search the lines of the changed files, removed lines included." })

vim.keymap.set("n", "<Plug>(SidecarSearchWord)", function()
    local word = vim.fn.expand("<cword>")

    if word == "" then
        vim.notify("Sidecar search: There is no word under the cursor.", vim.log.levels.ERROR)

        return
    end

    require("sidecar").search("grep", word)
end, { desc = "Sidecar: Search the changed files for the word under the cursor." })

vim.keymap.set("x", "<Plug>(SidecarSearchWord)", function()
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

    -- Each searched line is matched on its own, so text across lines can never match.
    if #lines ~= 1 or lines[1] == "" then
        vim.notify("Sidecar search: Select text on one line to search for.", vim.log.levels.ERROR)

        return
    end

    require("sidecar").search("grep", lines[1])
end, { desc = "Sidecar: Search the changed files for the selected text." })

vim.keymap.set("n", "<Plug>(SidecarComment)", function()
    require("sidecar").comment()
end, { desc = "Sidecar: Comment on the cursor line." })

vim.keymap.set("x", "<Plug>(SidecarComment)", function()
    local start = vim.fn.getpos("v")
    local finish = vim.fn.getpos(".")

    if start[2] > finish[2] or (start[2] == finish[2] and start[3] > finish[3]) then
        start, finish = finish, start
    end

    local column = vim.fn.mode() == "V" and 1 or start[3]
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)

    require("sidecar").comment({ first_line = start[2], last_line = finish[2], column = column })
end, { desc = "Sidecar: Comment on the selected lines." })

vim.keymap.set("n", "<Plug>(SidecarCommentDelete)", function()
    require("sidecar").delete_comment()
end, { desc = "Sidecar: Delete the comment on the cursor line." })

vim.keymap.set("n", "<Plug>(SidecarSummary)", function()
    require("sidecar").summary()
end, { desc = "Sidecar: Write or edit the overall review summary." })

vim.keymap.set("n", "<Plug>(SidecarComments)", function()
    require("sidecar").list_comments()
end, { desc = "Sidecar: Show or hide every review comment." })

vim.keymap.set("n", "<Plug>(SidecarExport)", function()
    require("sidecar").export()
end, { desc = "Sidecar: Copy the summary and all comments for the agent." })

vim.keymap.set("n", "<Plug>(SidecarExportOpen)", function()
    require("sidecar").open_export()
end, { desc = "Sidecar: Open the last export to read or edit it." })

vim.keymap.set("n", "<Plug>(SidecarToggleComments)", function()
    require("sidecar").toggle_comments()
end, { desc = "Sidecar: Show or hide comment boxes while keeping the gutter signs." })

-- Draw saved comments when a file opens. Stay cheap: only load the plugin
-- when the repository actually has sidecar comments.
vim.api.nvim_create_autocmd("BufReadPost", {
    group = vim.api.nvim_create_augroup("sidecar_comments_restore", { clear = true }),
    desc = "Sidecar: Show saved review comments.",
    callback = function(arguments)
        local path = vim.api.nvim_buf_get_name(arguments.buf)

        if path == "" or vim.bo[arguments.buf].buftype ~= "" then
            return
        end

        local dot_git = vim.fs.find(".git", { upward = true, path = vim.fs.dirname(path) })[1]
        local stat = dot_git and vim.uv.fs_stat(dot_git)

        if not stat then
            return
        end

        local git_dir = dot_git

        -- Worktrees and submodules have a `.git` file that names their git directory instead.
        if stat.type == "file" then
            git_dir = (vim.fn.readfile(dot_git, "", 1)[1] or ""):match("^gitdir: (.+)$")

            if not git_dir then
                return
            end

            if not vim.startswith(git_dir, "/") and not git_dir:match("^%a:") then
                git_dir = vim.fs.joinpath(vim.fs.dirname(dot_git), git_dir)
            end
        end

        if vim.fn.filereadable(git_dir .. "/sidecar/comments.json") == 0 then
            return
        end

        require("sidecar").refresh_comments(arguments.buf)
    end,
})
