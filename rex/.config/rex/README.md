# Rested Rex

Rex config for organized tabs and parallel work.

## Features

- Run AI workers in a shared tab and get their reports in your chat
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

Configure the `implementation` and `review` workers in [thrall.lua](thrall.lua).
Each role must set `harness`. Use `"opencode"` or `"claude"` with `agent` and
`model`. For another interactive CLI, use a profile such as
`{ harness = "command", command = { "codex" } }`.

With `git`, `jq`, and `treehouse` on your `PATH`, install the Rex and Work Work skills:

```sh
rex skill setup
rex do thrall_skill_setup
```

In a Rex pane, start your request with `@work-work` in OpenCode, `$work-work`
in Codex, or `/work-work` in Claude Code.
