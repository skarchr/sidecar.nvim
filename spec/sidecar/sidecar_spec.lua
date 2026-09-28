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
        vim.cmd("Sidecar review now")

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

    it("completes subcommand names", function()
        local completions = vim.fn.getcompletion("Sidecar comm", "cmdline")
        table.sort(completions)

        assert.same({ "comment", "comments" }, completions)
    end)

    it("completes subcommand arguments", function()
        assert.same({ "delete" }, vim.fn.getcompletion("Sidecar comment d", "cmdline"))
        assert.same({ "summary" }, vim.fn.getcompletion("Sidecar comment s", "cmdline"))
        assert.same({ "clear" }, vim.fn.getcompletion("Sidecar comments ", "cmdline"))
        assert.same({ "notes" }, vim.fn.getcompletion("Sidecar export n", "cmdline"))
    end)

    it("defines every <Plug> mapping", function()
        for _, name in ipairs({
            "SidecarNext",
            "SidecarPrev",
            "SidecarToggleReviewed",
            "SidecarToggleDiff",
            "SidecarComment",
            "SidecarCommentDelete",
            "SidecarSummary",
            "SidecarExport",
        }) do
            assert.is_not.equal("", vim.fn.maparg(string.format("<Plug>(%s)", name), "n"), name)
        end

        assert.is_not.equal("", vim.fn.maparg("<Plug>(SidecarComment)", "x"))
    end)
end)
