# Rex setup

This config adds `rex do smart_split`, the Your Mission skill installer, and a
helper that resolves labeled Treehouse checkouts. Use local Rex with `git`,
`jq`, and `treehouse` on `PATH`.

1. **Set your profiles** in [team-leader.lua](team-leader.lua). `workspace` is the
   absolute parent directory for source repositories (default:
    `~/Developer/bondora`). The default `roles.implementation` and `roles.review`
    profiles select an OpenCode agent and model and launch the full OpenCode V2
    TUI. To use another CLI, replace a role's profile with a `command` argument
    list, for example `review = { command = { "claude", "--model", "sonnet" } }`
    or `review = { command = { "codex" } }`. The CLI must accept an initial
    prompt as its final argument and run in interactive mode.

2. **Load the actions:**

   ```sh
   rex config check && rex config reload
   rex actions
   ```

   Look for `smart_split` and `team_leader_skill_setup` in the action list.

3. **Install the skill:**

   ```sh
   rex do team_leader_skill_setup
   ```

   This links the skill into `~/.agents/skills` and `~/.claude/skills`.
    Use Rex’s bundled `rex` skill in every worker harness. `rex skill setup`
    makes that skill available and adds session hooks where supported. Your
    Mission can read `rex skill show` when working without the installed skill.

Open a chat from your checkout in a Rex session. For example, in OpenCode:

> @your-mission Add a `--version` flag to this CLI. Run its tests and leave the
> commits on the local mission branch for me to review.

Use `$your-mission` in Codex or `/your-mission` in Claude Code. The invoking chat
splits the outcome into tasks and starts one worker per ready task in the same
Rex tab. Each worker uses the same Rex report command to deliver its result to
the invoking chat. [OSC 7501](https://www.superlogical.com/rex/docs/build/program-status)
shows activity and requests for attention in harnesses that emit it. In Plan
mode, the chat proposes the work without launching workers.

Each mission gets one [labeled Treehouse lease](plugins/team-leader/skills/your-mission/references/coordinator.md#checkouts)
per repository by default. Independent tasks can write to disjoint paths in the
same checkout in parallel when they leave Git state unchanged. Tasks that
touch the same paths or change Git state take turns on `mission/$label`.
The lease stays available after the worker panes close. Review and push from
the mission branch, then return the lease when you're done.
