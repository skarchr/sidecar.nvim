--- Pick the commit a review compares with, from the newest commits of HEAD.
---
--- Each commit is marked: `○` not pushed, `●` pushed, `◆` in another branch that HEAD branches off from,
--- and `✓` in the main branch.

local git = require("sidecar._core.git")

local M = {}

--- How many commits of HEAD the selector lists.
M.LIMIT = 50

--- The mark in front of each commit.
---@type table<sidecar.CommitState, string>
local _MARKS = { ["local"] = "○", pushed = "●", other = "◆", main = "✓" }

--- The highlight group of the mark and hash of each commit.
---@type table<sidecar.CommitState, string>
local _HIGHLIGHTS = {
    ["local"] = "SidecarCommitLocal",
    pushed = "SidecarCommitPushed",
    other = "SidecarCommitOther",
    main = "SidecarCommitMain",
}

---@class sidecar._SelectorItem: sidecar.Commit
---@field label string? Shown before the subject, e.g. `merge-base with origin/main`.

--- List the commits to choose from: the newest commits of HEAD, newest first, like `git log`.
---
--- The merge-base with the main branch is labelled where it is in the list, or added last when it is
--- older than the listed commits. It is not labelled when it is HEAD itself, e.g. on the main branch.
--- The label names `origin/main` only while `origin/main` is at the merge-base, and `main` otherwise.
---
---@param root string The repository root.
---@return sidecar._SelectorItem[]? # The commits.
---@return string? # The error message.
function M.items(root)
    local main = git.main_branch(root)
    local commits, message = git.commits(root, "HEAD", M.LIMIT, main)

    if not commits then
        return nil, message
    end

    ---@type sidecar._SelectorItem[]
    local items = commits

    if not main then
        return items, nil
    end

    local merge_base
    merge_base, message = git.merge_base(root, "HEAD", main)

    if message then
        return nil, message
    end

    if not merge_base or merge_base == vim.tbl_get(items, 1, "hash") then
        return items, nil
    end

    -- Name the remote only when its branch is at the merge-base, so the label does not read as if
    -- origin/main were still at this commit.
    local branch = main

    if merge_base ~= git.resolve(root, main) then
        branch = main:gsub("^origin/", "")
    end

    local label = "merge-base with " .. branch

    for _, item in ipairs(items) do
        if item.hash == merge_base then
            item.label = label

            return items, nil
        end
    end

    local found
    found, message = git.commits(root, merge_base, 1, main)

    if not found then
        return nil, message
    end

    table.insert(items, vim.tbl_extend("force", found[1], { label = label }))

    return items, nil
end

--- Draw a commit as `<mark> <hash> <label> <subject>`.
---
--- Pickers that pass `supports_chunks` (e.g. snacks) get highlight chunks. Others get plain text.
---
---@param item sidecar._SelectorItem The commit.
---@param supports_chunks boolean? True when the picker can show highlight chunks.
---@return string|table[] # The text, or the highlight chunks.
function M.format_item(item, supports_chunks)
    local label = item.label and string.format("(%s) ", item.label) or ""

    if not supports_chunks then
        return string.format("%s %s %s%s", _MARKS[item.state], item.short, label, item.subject)
    end

    require("sidecar._core.highlight").define()

    local highlight = _HIGHLIGHTS[item.state]

    return {
        { _MARKS[item.state] .. " ", highlight },
        { item.short .. " ", highlight },
        { label, "SidecarChecklistStatus" },
        { item.subject },
    }
end

--- Ask the user to choose a commit.
---
---@param root string The repository root.
---@param on_choice fun(hash: string): nil Runs with the full hash of the chosen commit. Not run when cancelled.
function M.pick(root, on_choice)
    local items, message = M.items(root)

    if not items then
        vim.notify(
            "Sidecar: Cannot list the commits to review against: " .. (message or "git failed."),
            vim.log.levels.ERROR
        )

        return
    end

    vim.ui.select(items, { prompt = "Review changes since", format_item = M.format_item }, function(item)
        if item then
            on_choice(item.hash)
        end
    end)
end

return M
