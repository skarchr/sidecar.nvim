---
name: sidecar-comments
description: Write code review comments into sidecar.nvim so the user can read them later in Neovim, drawn under the code they refer to. Use when the user asks you to review code and leave comments, notes, or feedback for them to read afterwards, or mentions Sidecar comments. Writes the JSON file sidecar.nvim reads directly and never runs Neovim.
license: MIT
---

# Sidecar comments

[sidecar.nvim](https://github.com/skarchr/sidecar.nvim) shows review comments in Neovim as boxes under the code they
point at, lists them with `:Sidecar comments`, and exports them as text for an agent. It keeps every comment of a
repository in one JSON file. To leave comments for the user, you write that file.

## Rules

- Never run `nvim` (headless or not) to add comments. Write the JSON file with your own file tools.
- Never change or delete comments or a summary that are already there. They belong to the user.
- Do the review first. Write the file once, at the end, with every comment.

## 1. Find the file

Run these in the repository you are reviewing:

```sh
git rev-parse --show-toplevel     # the repository root
git rev-parse --absolute-git-dir  # the git directory
```

The file is `<git-dir>/sidecar/comments.json`. Always ask git for the git directory instead of assuming
`<root>/.git`: in a worktree or a submodule it is somewhere else.

## 2. Make sure it is empty

Read the file if it exists.

- The file does not exist, or its `comments` array is empty and it has no `summary`: go on. Remember its `next_id`
  (use `1` if the file or the key is missing).
- Otherwise stop before writing anything. Tell the user how many comments are saved and whether there is a summary,
  and ask them to run `:Sidecar comments clear` in Neovim (after `:Sidecar export` if they want to keep a copy).
  Don't ask them to delete the file: clearing through Neovim keeps `next_id` and forgets the old comments in open
  buffers. When they confirm, read the file again and repeat this step.
- The file exists but is not valid JSON: stop before writing anything, show the user the parse error, and let them
  fix or clear it. Never overwrite it.

## 3. Place each comment

Every comment points at lines of a file as it is on disk now, in the working tree. Not at a diff, and not at a
deleted file.

| Field         | How to fill it                                                                                           |
| ------------- | -------------------------------------------------------------------------------------------------------- |
| `path`        | Relative to the repository root, with `/` separators, no leading `./`, and no `..`. The file must exist. |
| `start_line`  | First commented line, 1-based.                                                                           |
| `end_line`    | Last commented line, 1-based and inclusive. Same as `start_line` for one line.                           |
| `col`         | 1-based byte column the comment points at. Use `1` unless you mean a specific token on the line.         |
| `anchor_text` | The exact text of `start_line`: leading tabs and spaces kept, no trailing newline. `""` if blank.        |

sidecar marks a comment as stale when line `start_line` no longer equals `anchor_text`, so copy it exactly. Get it
with `sed -n '<start_line>p' <path>`, never from a view that prefixes line numbers. In JSON a tab is `\t`, a
backslash `\\`, and a double quote `\"`.

Keep ranges as small as the issue allows: the line where the problem is, or the few lines of one statement or block.

## 4. Rate each comment

Give every comment a `severity`, so the user can deal with the most important findings first. sidecar draws major
comments in red and minor ones in yellow, and its comment list can group them by severity.

| `severity` | Use it for                                                                                             |
| ---------- | ------------------------------------------------------------------------------------------------------ |
| `"major"`  | Must be fixed before merging: bugs, security holes, data loss, crashes, broken behavior or contracts.  |
| `"minor"`  | Should be fixed, but does not block: unhandled edge cases, missing tests, misleading names, slow code. |
| `"nit"`    | Optional polish: style, wording, small readability tweaks, matters of taste.                           |

Never use `"private"`: sidecar also accepts it, but it marks the user's own reminders, which are never exported.

Rate by the impact of the problem, not by how much work the fix is. When unsure between two levels, pick the lower
one: a review where everything is major hides what matters.

## 5. Write the comment text

The `body` is plain text. sidecar wraps it at spaces inside a box about 80 columns wide.

- One issue per comment. Two problems on the same line are two comments.
- Start with what is wrong, then what to do about it. One to four short sentences.
- Optionally begin with a label for the kind of issue: `Bug:`, `Risk:`, `Question:`. Don't write the severity in the
  body (`Major:`, `Nit:`); sidecar shows it.
- Don't repeat the file or line number; sidecar shows and exports them.
- Write each comment so it makes sense alone. The user may export all comments as a numbered list and paste them into
  another agent session that has not seen your review.
- Separate lines with `\n`. Use a blank line (`\n\n`) between paragraphs, and short code references in backticks.

## 6. Optionally write a summary

`summary` is one overall comment that is not tied to any code, for example the verdict of the review and what
matters most, e.g. how many major comments there are. Leave the key out if there is nothing to say beyond the comments. It comes first in `:Sidecar export`,
and saving one makes the export default to review feedback for an agent.

## 7. Write the file

The whole file is one JSON object:

| Key        | Type             | Notes                                                                                     |
| ---------- | ---------------- | ----------------------------------------------------------------------------------------- |
| `next_id`  | integer          | The id the next comment will get: the last id you used plus one.                          |
| `comments` | array of objects | Each has every field below. No field is optional.                                         |
| `summary`  | string           | Optional. Leave the key out when there is no summary; never write `null` or `""`.         |

Each comment has `id` (integer, unique; start at the `next_id` you read and count up), `path`, `start_line`,
`end_line`, `col`, `severity`, `body`, and `anchor_text` as described above. Numbers are JSON numbers, not strings,
and `severity` is one of the three lowercase strings. Never write `null` anywhere: sidecar rejects the whole file and
shows none of its comments.

A complete file, written when `next_id` was `1`:

```json
{
    "next_id": 4,
    "summary": "The retry loop works, but a failed last attempt is reported as success.\n\nFix the major comment before merging.",
    "comments": [
        {
            "id": 1,
            "path": "internal/fetch/client.go",
            "start_line": 42,
            "end_line": 45,
            "col": 2,
            "severity": "major",
            "body": "Bug: the error of the last attempt is dropped, so callers get a nil error when every retry failed.\nReturn `lastErr` after the loop.",
            "anchor_text": "\tfor attempt := 0; attempt < maxRetries; attempt++ {"
        },
        {
            "id": 2,
            "path": "internal/fetch/client.go",
            "start_line": 30,
            "end_line": 30,
            "col": 12,
            "severity": "minor",
            "body": "Risk: the client has no timeout, so a server that stops answering blocks the caller forever.\nSet `Timeout` on the `http.Client`.",
            "anchor_text": "\tclient := &http.Client{}"
        },
        {
            "id": 3,
            "path": "README.md",
            "start_line": 12,
            "end_line": 12,
            "col": 1,
            "severity": "nit",
            "body": "The default is 3 retries, not 5.",
            "anchor_text": "Requests are retried up to 5 times."
        }
    ]
}
```

Create the `sidecar` directory with `mkdir -p` if it is missing, then write the whole file in one go as UTF-8.
Formatting doesn't matter; sidecar rewrites it the next time it saves. Read it back and check that it parses, e.g.
with `jq . <file>` or `python3 -m json.tool <file>` if one is installed, and that every `anchor_text` still matches
its line.

## 8. Tell the user

Say how many comments you wrote of each severity and which files they are in, and how to read them in Neovim:

- `:Sidecar comments` lists every comment (in the sidebar, the quickfix list, Trouble, or the snacks picker). In the
  sidebar, `s` groups them by severity, major first.
- Opening a file draws its comments under the code. Run `:e` in a buffer that was already open to see them.
- `:Sidecar export` copies the summary and all comments as text to paste into an agent.
