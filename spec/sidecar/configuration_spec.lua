--- Make sure user settings merge correctly with the defaults and are validated.

local configuration = require("sidecar._core.configuration")

describe("configuration", function()
    before_each(function()
        configuration.reset()
        vim.g.sidecar_configuration = nil
    end)

    it("uses the defaults when the user sets nothing", function()
        configuration.initialize_data_if_needed()

        assert.same(configuration.DEFAULTS, configuration.DATA)
    end)

    it("reads vim.g.sidecar_configuration", function()
        vim.g.sidecar_configuration = { export = { register = "a" } }

        configuration.initialize_data_if_needed()

        assert.equal("a", configuration.DATA.export.register)
        assert.equal("Please address these review comments:", configuration.DATA.export.header.review)
    end)

    it("keeps the default of the header the user did not override", function()
        require("sidecar").setup({ export = { header = { notes = "TODO:" } } })

        assert.same(
            { review = "Please address these review comments:", notes = "TODO:" },
            configuration.DATA.export.header
        )
    end)

    it("prefers setup() over vim.g.sidecar_configuration", function()
        vim.g.sidecar_configuration = { export = { register = "a" } }

        require("sidecar").setup({ export = { register = "b" } })
        configuration.initialize_data_if_needed()

        assert.equal("b", configuration.DATA.export.register)
    end)

    describe("warnings", function()
        local original_notify = vim.notify
        local messages

        before_each(function()
            messages = require("helpers.repo").capture_notifications()
        end)

        after_each(function()
            vim.notify = original_notify
        end)

        it("warns about invalid settings passed to setup()", function()
            require("sidecar").setup({ checklist = { provider = "fzf" } })

            assert.same({
                {
                    message = "Sidecar: Invalid configuration. See :checkhealth sidecar.\n"
                        .. 'checklist.provider: expected "sidebar", "quickfix", "trouble", or "snacks", got "fzf".',
                    level = vim.log.levels.WARN,
                },
            }, messages)
        end)

        it("warns about invalid settings in vim.g.sidecar_configuration when they are first read", function()
            vim.g.sidecar_configuration = { export = { register = "ab" }, diff = { debounce_ms = -1 } }

            configuration.initialize_data_if_needed()

            assert.same({
                {
                    message = "Sidecar: Invalid configuration. See :checkhealth sidecar.\n"
                        .. "diff.debounce_ms: expected an integer >= 0, got -1.\n"
                        .. 'export.register: expected a register name, like "+" or "a", got "ab".',
                    level = vim.log.levels.WARN,
                },
            }, messages)
        end)

        it("stays quiet about valid settings", function()
            require("sidecar").setup({ checklist = { provider = "quickfix" } })
            configuration.reset()
            configuration.initialize_data_if_needed()

            assert.same({}, messages)
        end)
    end)
end)

describe("health", function()
    local health = require("sidecar.health")

    --- Validate the defaults with `overrides` merged over them.
    ---
    ---@param overrides table Partial settings.
    ---@return string[] # The issues found.
    local function get_issues(overrides)
        return health.get_issues(configuration.resolve_data(overrides))
    end

    it("accepts the defaults", function()
        assert.same({}, get_issues({}))
    end)

    it("accepts the trouble provider", function()
        assert.same({}, get_issues({ checklist = { provider = "trouble" } }))
    end)

    it("accepts the snacks provider with picker options", function()
        assert.same({}, get_issues({ checklist = { provider = "snacks", snacks = { layout = "ivy" } } }))
    end)

    it("reports snacks options that are not a table", function()
        assert.same(
            { 'checklist.snacks: expected a table of snacks picker options, got "ivy".' },
            get_issues({ checklist = { snacks = "ivy" } })
        )
    end)

    it("reports sections that are not tables, without checking inside them", function()
        assert.same(
            { 'checklist: expected a table, got "sidebar".', "export: expected a table, got false." },
            get_issues({ checklist = "sidebar", export = false })
        )
    end)

    it("reports an unknown provider", function()
        assert.same(
            { 'checklist.provider: expected "sidebar", "quickfix", "trouble", or "snacks", got "fzf".' },
            get_issues({ checklist = { provider = "fzf" } })
        )
    end)

    it("uses the sidebar by default", function()
        assert.equal("sidebar", configuration.resolve_data({}).checklist.provider)
    end)

    it("accepts the quickfix provider and sidebar keys that are turned off", function()
        assert.same({}, get_issues({ checklist = { provider = "quickfix", sidebar = { keys = { refresh = false } } } }))
    end)

    it("replaces a default list of sidebar keys instead of merging into it", function()
        local data = configuration.resolve_data({ checklist = { sidebar = { keys = { open = { "o" } } } } })
        local keys = data.checklist.sidebar.keys

        assert.same({ "o" }, keys.open)
        assert.same({ "h", "<Left>" }, keys.collapse)
    end)

    it("accepts a list of sidebar keys", function()
        assert.same({}, get_issues({ checklist = { sidebar = { keys = { collapse = { "h", "-" } } } } }))
    end)

    it("reports a list of sidebar keys that is empty or holds something other than keys", function()
        assert.same(
            { "checklist.sidebar.keys.open: expected a key, a list of keys, or false, got {}." },
            get_issues({ checklist = { sidebar = { keys = { open = {} } } } })
        )
        assert.same(
            { 'checklist.sidebar.keys.open: expected a key, a list of keys, or false, got { "l", 1 }.' },
            get_issues({ checklist = { sidebar = { keys = { open = { "l", 1 } } } } })
        )
    end)

    it("accepts the sidebar, quickfix, and snacks search providers and a function", function()
        assert.same({}, get_issues({ search = { provider = "sidebar" } }))
        assert.same({}, get_issues({ search = { provider = "quickfix" } }))
        assert.same({}, get_issues({ search = { provider = "snacks", snacks = { layout = "ivy" } } }))
        assert.same({}, get_issues({ search = { provider = function() end } }))
    end)

    it("reports an unknown search provider", function()
        assert.same(
            { 'search.provider: expected nil, "sidebar", "quickfix", "snacks", or a function, got "telescope".' },
            get_issues({ search = { provider = "telescope" } })
        )
    end)

    it("reports search.snacks options that are not a table", function()
        assert.same(
            { 'search.snacks: expected a table of snacks picker options, got "ivy".' },
            get_issues({ search = { snacks = "ivy" } })
        )
    end)

    it("replaces a default list of search input keys and keeps the others", function()
        local keys =
            configuration.resolve_data({ search = { sidebar = { keys = { next = { "<C-j>" } } } } }).search.sidebar.keys

        assert.same({ "<C-j>" }, keys.next)
        assert.same({ "<C-p>", "<Up>" }, keys.prev)
    end)

    it("accepts search input keys that are turned off", function()
        assert.same(
            {},
            get_issues({ search = { sidebar = { keys = { close = false, next = { "<C-j>", "<Tab>" } } } } })
        )
    end)

    it("reports search.sidebar that is not a table, and unknown or bad search input keys", function()
        assert.same({ 'search.sidebar: expected a table, got "left".' }, get_issues({ search = { sidebar = "left" } }))
        assert.same({
            "search.sidebar.keys: expected one of open, next, prev, toggle_mode, toggle_added, toggle_removed, "
                .. 'toggle_unchanged, focus_list, close, got "toggle_regex".',
        }, get_issues({ search = { sidebar = { keys = { toggle_regex = "<A-x>" } } } }))
        assert.same(
            { "search.sidebar.keys.open: expected a key, a list of keys, or false, got true." },
            get_issues({ search = { sidebar = { keys = { open = true } } } })
        )
    end)

    it("reports an unknown search mode and case", function()
        assert.same({
            'search.mode: expected "files" or "grep", got "lines".',
            'search.case: expected "smart", "ignore", or "match", got "upper".',
        }, get_issues({ search = { mode = "lines", case = "upper" } }))
    end)

    it("keeps the default search.include keys that are not set", function()
        assert.same(
            { added = true, removed = false, unchanged = true },
            configuration.resolve_data({ search = { include = { removed = false } } }).search.include
        )
    end)

    it("reports search.include keys that are unknown or not booleans", function()
        assert.same(
            { 'search.include: expected one of added, removed, unchanged, got "context".' },
            get_issues({ search = { include = { context = true } } })
        )
        assert.same(
            { 'search.include.added: expected a boolean, got "yes".' },
            get_issues({ search = { include = { added = "yes" } } })
        )
    end)

    it("reports search.include without any kind of line", function()
        assert.same(
            { "search.include: expected at least one of added, removed, and unchanged to be true." },
            get_issues({ search = { include = { added = false, removed = false, unchanged = false } } })
        )
    end)

    it("reports stage_reviewed that is not a boolean", function()
        assert.same(
            { 'checklist.stage_reviewed: expected a boolean, got "yes".' },
            get_issues({ checklist = { stage_reviewed = "yes" } })
        )
    end)

    it("accepts a rename threshold from 1 to 100", function()
        assert.same({}, get_issues({ checklist = { rename_threshold = 1 } }))
        assert.same({}, get_issues({ checklist = { rename_threshold = 100 } }))
    end)

    it("reports a rename threshold out of range or not a number", function()
        local expected = "checklist.rename_threshold: expected an integer from 1 to 100, got %s."

        assert.same({ expected:format("0") }, get_issues({ checklist = { rename_threshold = 0 } }))
        assert.same({ expected:format("101") }, get_issues({ checklist = { rename_threshold = 101 } }))
        assert.same({ expected:format("50.5") }, get_issues({ checklist = { rename_threshold = 50.5 } }))
        assert.same({ expected:format('"50%"') }, get_issues({ checklist = { rename_threshold = "50%" } }))
    end)

    it("reports a sidebar position other than left or right", function()
        assert.same(
            { 'checklist.sidebar.position: expected "left" or "right", got "top".' },
            get_issues({ checklist = { sidebar = { position = "top" } } })
        )
    end)

    it("reports a mark position other than left or right", function()
        assert.same(
            { 'checklist.sidebar.mark_position: expected "left" or "right", got "end".' },
            get_issues({ checklist = { sidebar = { mark_position = "end" } } })
        )
    end)

    it("accepts every pending mark", function()
        for _, mark in ipairs({ "dash", "hunks", "progress" }) do
            assert.same({}, get_issues({ checklist = { sidebar = { pending_mark = mark } } }))
        end
    end)

    it("reports an unknown pending mark", function()
        assert.same(
            { 'checklist.sidebar.pending_mark: expected "dash", "hunks", or "progress", got "count".' },
            get_issues({ checklist = { sidebar = { pending_mark = "count" } } })
        )
    end)

    it("reports a sidebar that is too narrow", function()
        assert.same(
            { "checklist.sidebar.width: expected an integer >= 10, got 5." },
            get_issues({ checklist = { sidebar = { width = 5 } } })
        )
    end)

    it("reports unknown sidebar keys and keys that are not strings", function()
        assert.same({
            "checklist.sidebar.keys: expected one of down, up, open, collapse, toggle_collapse_all, toggle_reviewed, "
                .. 'delete, sort, refresh, search, close, got "fold".',
        }, get_issues({ checklist = { sidebar = { keys = { fold = "z" } } } }))
        assert.same(
            { "checklist.sidebar.keys.open: expected a key, a list of keys, or false, got true." },
            get_issues({ checklist = { sidebar = { keys = { open = true } } } })
        )
    end)

    it("reports a negative debounce", function()
        assert.same(
            { "diff.debounce_ms: expected an integer >= 0, got -1." },
            get_issues({ diff = { debounce_ms = -1 } })
        )
    end)

    it("reports a border with the wrong type", function()
        assert.same(
            { "comment.border: expected a string or a list of strings, got 3." },
            get_issues({ comment = { border = 3 } })
        )
    end)

    it("reports a width that is too small", function()
        assert.same({ "comment.width: expected an integer >= 20, got 5." }, get_issues({ comment = { width = 5 } }))
    end)

    it("reports a height that is not a whole number", function()
        assert.same(
            { "comment.height: expected an integer >= 1, got 1.5." },
            get_issues({ comment = { height = 1.5 } })
        )
    end)

    it("reports a summary height below 1", function()
        assert.same(
            { "comment.summary_height: expected an integer >= 1, got 0." },
            get_issues({ comment = { summary_height = 0 } })
        )
    end)

    it("accepts every summary prompt", function()
        for _, prompt in ipairs({ "done", "export", "never" }) do
            assert.same({}, get_issues({ comment = { summary_prompt = prompt } }))
        end
    end)

    it("reports an unknown summary prompt", function()
        assert.same(
            { 'comment.summary_prompt: expected "done", "export", or "never", got "always".' },
            get_issues({ comment = { summary_prompt = "always" } })
        )
    end)

    it("accepts a two-cell sign and a disabled sign", function()
        assert.same({}, get_issues({ comment = { sign = "C>" } }))
        assert.same({}, get_issues({ comment = { sign = false } }))
    end)

    it("reports a sign that is too wide or empty", function()
        assert.same(
            { 'comment.sign: expected false or a string 1 or 2 cells wide, got "abc".' },
            get_issues({ comment = { sign = "abc" } })
        )
        assert.same(
            { 'comment.sign: expected false or a string 1 or 2 cells wide, got "".' },
            get_issues({ comment = { sign = "" } })
        )
    end)

    it("reports a header that is not a table", function()
        assert.same(
            { 'export.header: expected a table with review and notes strings, got "Fix:".' },
            get_issues({ export = { header = "Fix:" } })
        )
    end)

    it("reports a lens header that is not a string", function()
        assert.same(
            { "export.header.notes: expected a string, got false." },
            get_issues({ export = { header = { notes = false } } })
        )
    end)

    it("reports include_snippet that is not a boolean", function()
        assert.same(
            { 'export.include_snippet: expected a boolean, got "yes".' },
            get_issues({ export = { include_snippet = "yes" } })
        )
    end)

    it("reports a register name longer than one character", function()
        assert.same(
            { 'export.register: expected a register name, like "+" or "a", got "ab".' },
            get_issues({ export = { register = "ab" } })
        )
    end)
end)
