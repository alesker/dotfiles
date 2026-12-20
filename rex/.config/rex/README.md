# Rested Rex

Rex config for organized tabs and parallel work.

## Features

- Run AI workers in a shared Rex tab and receive reports in your agent session
  - [`Thrall`](#thrall), [`Work Work`](plugins/thrall/skills/work-work/SKILL.md)
- Group nested tabs under their parents and keep their titles in sync
  - [`Breadcrumbs`](plugins/breadcrumbs)
- Search Obsidian vaults and paste a note’s path into the active pane
  - [`Obsidian`](plugins/obsidian)
- Open a terminal below a tall pane or to the right of a wide one
  - [`smart_split`](init.lua)
- Keep your Mac awake while a local Rex pane reports `working` or `blocked`
  - [`Amphetamine`](amphetamine), `Hookaffeine`

## Thrall

Define worker roles under `units` in [thrall.lua](thrall.lua). The coordinator
selects roles by `description`. List them with `rex do thrall_units --json`.
Set `harness` to `"opencode"` or `"claude"` with `agent` and `model`, or use
`harness = "command"` with `command = { "codex" }` for another interactive CLI.

With `git`, `jq`, and `treehouse` on your `PATH`, install the Rex and Work Work skills:

```sh
rex skill setup
rex do thrall_skill_setup
```

In a Rex pane, start your request with `@work-work` in OpenCode, `$work-work`
in Codex, or `/work-work` in Claude Code.
