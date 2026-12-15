--- Make sure `:Sidecar` parses its subcommands and arguments as documented.

local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

describe(":Sidecar", function()
    local messages

    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = nil
        messages = repo.capture_notifications()
    end)

    after_each(function()
        vim.notify = _ORIGINAL_NOTIFY
    end)

    it("reports unknown subcommands", function()
        vim.cmd("Sidecar nope")

        assert.same({ { message = 'Sidecar: Unknown subcommand "nope".', level = vim.log.levels.ERROR } }, messages)
    end)

    it("reports arguments given to a subcommand that takes none", function()
        vim.cmd("Sidecar next now")

        assert.same(
            { { message = 'Sidecar next: Unexpected argument "now".', level = vim.log.levels.ERROR } },
            messages
        )
    end)

    it("reports more than one argument given to review", function()
        vim.cmd("Sidecar review main now")

        assert.same(
            { { message = 'Sidecar review: Unexpected argument "now".', level = vim.log.levels.ERROR } },
            messages
        )
    end)

    it("reports unknown arguments of comment", function()
        vim.cmd("Sidecar comment remove")

        assert.same(
            { { message = 'Sidecar comment: Unknown argument "remove".', level = vim.log.levels.ERROR } },
            messages
        )
    end)

    it("reports hunk without a direction", function()
        vim.cmd("Sidecar hunk")

        assert.same(
            { { message = 'Sidecar hunk: Expected "next" or "prev".', level = vim.log.levels.ERROR } },
            messages
        )
    end)

    it("reports unknown arguments of hunk", function()
        vim.cmd("Sidecar hunk up")

        assert.same({ { message = 'Sidecar hunk: Unknown argument "up".', level = vim.log.levels.ERROR } }, messages)
    end)

    it("completes subcommand names", function()
        local completions = vim.fn.getcompletion("Sidecar comm", "cmdline")
        table.sort(completions)

        assert.same({ "comment", "comments" }, completions)
    end)

    it("completes subcommand arguments", function()
        assert.same({ "delete" }, vim.fn.getcompletion("Sidecar comment d", "cmdline"))
        assert.same({ "summary" }, vim.fn.getcompletion("Sidecar comment s", "cmdline"))
        local comments = vim.fn.getcompletion("Sidecar comments ", "cmdline")
        table.sort(comments)
        assert.same({ "clear", "toggle" }, comments)
        assert.same({ "notes" }, vim.fn.getcompletion("Sidecar export n", "cmdline"))
        assert.same({ "open" }, vim.fn.getcompletion("Sidecar export o", "cmdline"))
    end)

    it("completes pick and the branches of the repository after review", function()
        local root = repo.create({ ["a.lua"] = { "a" } })
        repo.git(root, { "branch", "-M", "main" })
        repo.git(root, { "branch", "feature" })
        repo.git(root, { "tag", "v1" })

        local completions = vim.fn.getcompletion("Sidecar review ", "cmdline")
        local picks = vim.fn.getcompletion("Sidecar review p", "cmdline")
        repo.remove(root)

        table.sort(completions)
        assert.same({ "feature", "main", "pick", "v1" }, completions)
        assert.same({ "pick" }, picks)
    end)

    it("defines every <Plug> mapping", function()
        for _, name in ipairs({
            "SidecarNext",
            "SidecarSkip",
            "SidecarPrev",
            "SidecarToggleReviewed",
            "SidecarToggleDiff",
            "SidecarNextHunk",
            "SidecarPrevHunk",
            "SidecarComment",
            "SidecarCommentDelete",
            "SidecarToggleComments",
            "SidecarSummary",
            "SidecarExport",
            "SidecarExportOpen",
        }) do
            assert.is_not.equal("", vim.fn.maparg(string.format("<Plug>(%s)", name), "n"), name)
        end

        assert.is_not.equal("", vim.fn.maparg("<Plug>(SidecarComment)", "x"))
    end)
end)

describe("plugin/sidecar.lua", function()
    local original_has = vim.fn.has
    local messages

    before_each(function()
        messages = repo.capture_notifications()
    end)

    after_each(function()
        vim.fn.has = original_has
        vim.notify = _ORIGINAL_NOTIFY

        -- Load the plugin again, as it was before the spec.
        vim.g.loaded_sidecar = nil
        vim.cmd.runtime("plugin/sidecar.lua")
    end)

    it("turns itself off with an error on Neovim older than 0.10", function()
        ---@diagnostic disable-next-line: duplicate-set-field Restored in after_each.
        vim.fn.has = function(feature)
            if feature == "nvim-0.10" then
                return 0
            end

            return original_has(feature)
        end
        vim.api.nvim_del_user_command("Sidecar")
        vim.g.loaded_sidecar = nil

        vim.cmd.runtime("plugin/sidecar.lua")

        assert.same({
            { message = "sidecar.nvim needs Neovim 0.10 or newer. It is turned off.", level = vim.log.levels.ERROR },
        }, messages)
        assert.equal(0, vim.fn.exists(":Sidecar"))
    end)
end)
