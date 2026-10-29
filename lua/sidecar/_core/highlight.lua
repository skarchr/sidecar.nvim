--- The highlight groups of `sidecar`. Users can override any of them.

local M = {}

local _DEFINED = false

--- Link every `sidecar` highlight group to its default.
local function _link_groups()
    vim.api.nvim_set_hl(0, "SidecarDiffAdd", { link = "DiffAdd", default = true })
    vim.api.nvim_set_hl(0, "SidecarDiffDelete", { link = "DiffDelete", default = true })
    vim.api.nvim_set_hl(0, "SidecarComment", { link = "DiagnosticInfo", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentStale", { link = "DiagnosticWarn", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentMajor", { link = "DiagnosticError", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentMinor", { link = "DiagnosticWarn", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentPrivate", { link = "DiagnosticHint", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentBorder", { link = "FloatBorder", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentTitle", { link = "FloatTitle", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommentText", { link = "NormalFloat", default = true })
    vim.api.nvim_set_hl(0, "SidecarChecklistReviewed", { link = "DiagnosticOk", default = true })
    vim.api.nvim_set_hl(0, "SidecarChecklistPending", { link = "Comment", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebar", { link = "NormalFloat", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarCursorLine", { link = "Visual", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarTitle", { link = "Title", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarDirectory", { link = "Directory", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarFold", { link = "NonText", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarTree", { link = "LineNr", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarStaged", { link = "Added", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarPartlyStaged", { link = "WarningMsg", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarUnstaged", { link = "Removed", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarModified", { link = "WarningMsg", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarAdded", { link = "Added", default = true })
    vim.api.nvim_set_hl(0, "SidecarSidebarDeleted", { link = "Removed", default = true })
    -- The search input of the sidebar links to the groups the folke/snacks.nvim picker links to.
    vim.api.nvim_set_hl(0, "SidecarSearchBorder", { link = "FloatBorder", default = true })
    vim.api.nvim_set_hl(0, "SidecarSearchTitle", { link = "FloatTitle", default = true })
    vim.api.nvim_set_hl(0, "SidecarSearchToggle", { link = "DiagnosticVirtualTextInfo", default = true })
    vim.api.nvim_set_hl(0, "SidecarSearchPrompt", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "SidecarSearchCounter", { link = "NonText", default = true })
    vim.api.nvim_set_hl(0, "SidecarSearchMatch", { link = "Special", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommitLocal", { link = "Removed", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommitPushed", { link = "WarningMsg", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommitOther", { link = "Function", default = true })
    vim.api.nvim_set_hl(0, "SidecarCommitMain", { link = "Added", default = true })

    -- A link cannot add italics, so copy the colors of `Comment` instead.
    local comment = vim.api.nvim_get_hl(0, { name = "Comment", link = false })
    vim.api.nvim_set_hl(
        0,
        "SidecarChecklistStatus",
        { fg = comment.fg, ctermfg = comment.ctermfg, italic = true, default = true }
    )
end

--- Define the highlight groups once, and again whenever the colorscheme changes.
function M.define()
    if _DEFINED then
        return
    end

    _DEFINED = true
    _link_groups()

    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("sidecar_highlight", { clear = true }),
        desc = "Sidecar: Restore the default highlight links.",
        callback = _link_groups,
    })
end

return M
