--- Make sure the agent skill describes a comments file the plugin can read.

local comment_runner = require("sidecar._commands.comment.runner")
local configuration = require("sidecar._core.configuration")
local repo = require("helpers.repo")

local _ORIGINAL_NOTIFY = vim.notify

-- Busted runs from the repository root. Resolve the path now: some tests change the current directory.
local _SKILL_DIRECTORY = vim.fs.joinpath(vim.fn.getcwd(), "agents", "skills", "sidecar-comments")
local _SKILL_PATH = vim.fs.joinpath(_SKILL_DIRECTORY, "SKILL.md")

--- Read the YAML frontmatter of the skill as `key: value` pairs.
---
---@param lines string[] The lines of `SKILL.md`.
---@return table<string, string> # The value of each top-level key.
local function _get_frontmatter(lines)
    assert.equal("---", lines[1])
    local fields = {}

    for index = 2, #lines do
        if lines[index] == "---" then
            return fields
        end

        local key, value = lines[index]:match("^([%w-]+):%s*(.*)$")

        if key then
            fields[key] = value
        end
    end

    error("The frontmatter of " .. _SKILL_PATH .. " is not closed with ---.")
end

--- Get the lines of the only ```json block of the skill: the example comments file.
---
---@param lines string[] The lines of `SKILL.md`.
---@return string[] # The lines inside the block.
local function _get_json_example(lines)
    local blocks = {}
    local start = nil

    for index, line in ipairs(lines) do
        if line == "```json" then
            start = index
        elseif start and line == "```" then
            table.insert(blocks, vim.list_slice(lines, start + 1, index - 1))
            start = nil
        end
    end

    assert(#blocks == 1, string.format("%s must have one ```json block, found %d.", _SKILL_PATH, #blocks))

    return blocks[1]
end

--- Build files where each commented line holds the `anchor_text` of its comment.
---
---@param comments sidecar.Comment[] The comments.
---@return table<string, string[]> # The lines of each file.
local function _to_files(comments)
    local files = {}

    for _, comment in ipairs(comments) do
        local lines = files[comment.path] or {}

        for index = #lines + 1, comment.end_line do
            lines[index] = ""
        end

        lines[comment.start_line] = comment.anchor_text
        files[comment.path] = lines
    end

    return files
end

describe("sidecar-comments skill", function()
    local lines

    before_each(function()
        lines = vim.fn.readfile(_SKILL_PATH)
    end)

    it("has frontmatter that follows the Agent Skills specification", function()
        local frontmatter = _get_frontmatter(lines)

        assert.equal(vim.fs.basename(_SKILL_DIRECTORY), frontmatter.name)
        assert.is_truthy(frontmatter.name:match("^[a-z0-9][a-z0-9%-]*$"))
        assert.is_falsy(frontmatter.name:match("%-%-"))
        assert.is_falsy(frontmatter.name:match("%-$"))
        assert.is_true(#frontmatter.description > 0)
        assert.is_true(#frontmatter.description <= 1024)
        assert.is_true(#lines < 500)
    end)

    it("rates every comment of the example with a severity sidecar knows", function()
        local example = vim.json.decode(table.concat(_get_json_example(lines), "\n"))

        for _, comment in ipairs(example.comments) do
            assert(
                vim.list_contains(comment_runner.SEVERITIES, comment.severity),
                string.format("Comment %d has the severity %s.", comment.id, vim.inspect(comment.severity))
            )
        end
    end)

    describe("example", function()
        local root
        local messages
        local example

        before_each(function()
            configuration.reset()
            vim.g.sidecar_configuration = { export = { register = "a" } }
            messages = repo.capture_notifications()
            example = vim.json.decode(table.concat(_get_json_example(lines), "\n"))
            root = repo.create(_to_files(example.comments))
            vim.fn.setreg("a", "")

            local git_dir = vim.trim(repo.git(root, { "rev-parse", "--absolute-git-dir" }))
            local path = vim.fs.joinpath(git_dir, "sidecar", "comments.json")
            vim.fn.mkdir(vim.fs.dirname(path), "p")
            assert(vim.fn.writefile(_get_json_example(lines), path) == 0, "Could not write " .. path)
        end)

        after_each(function()
            vim.notify = _ORIGINAL_NOTIFY
            vim.g.sidecar_configuration = nil
            repo.remove(root)
        end)

        it("is exported with the summary first and no stale comments", function()
            require("sidecar").export("review")

            local exported = vim.fn.getreg("a")
            local summary = vim.split(example.summary, "\n", { plain = true })

            assert.equal(1, #messages)
            assert.equal(vim.log.levels.INFO, messages[1].level)
            assert.same(summary, vim.list_slice(vim.split(exported, "\n", { plain = true }), 1, #summary))
            assert.is_nil(exported:find("stale", 1, true))

            for _, comment in ipairs(example.comments) do
                local location = string.format("%s:%d", comment.path, comment.start_line)

                assert(exported:find(location, 1, true), location .. " is missing from the export.")

                for _, line in ipairs(vim.split(comment.body, "\n", { plain = true })) do
                    assert(exported:find(line, 1, true), line .. " is missing from the export.")
                end
            end
        end)

        it("draws the comments when their file is opened", function()
            for _, comment in ipairs(example.comments) do
                vim.cmd.edit(vim.fs.joinpath(root, comment.path))

                local text = {}

                for _, mark in
                    ipairs(vim.api.nvim_buf_get_extmarks(0, comment_runner.NAMESPACE, 0, -1, { details = true }))
                do
                    for _, virtual_line in ipairs(mark[4].virt_lines or {}) do
                        for _, chunk in ipairs(virtual_line) do
                            table.insert(text, chunk[1])
                        end
                    end
                end

                local drawn = table.concat(text)
                local first_word = comment.body:match("^%S+")

                assert(drawn:find(first_word, 1, true), "No comment box in " .. comment.path)
                assert(not drawn:find("stale", 1, true), "Stale comment in " .. comment.path)
            end
        end)
    end)
end)
