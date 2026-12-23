# Coordinating work in Rex

Use the native Rex commands from the Rex skill. Track task dependencies,
worker IDs, and results in the coordinator's session.

## Choose workers

Before planning, list the configured roles:

```sh
rex --autostart=false do thrall_units --json
```

Each role has an `id` and a `description`. Use the role the user requests.
Otherwise, match each task to a description. Treat IDs as dispatch keys only.
Descriptions grant no permissions. If the requested role is missing or no
role can do the work within the authorized scope, report the gap and hold
the affected task.

## Research and decisions

Give the research worker the question, constraints, decision criteria, and
any required sources. Assign no write paths. For example, comparing tools
for a project is a separate task. Investigating the selected tool's API
belongs to the worker implementing the integration.

Check the recommendation against the evidence. For a research-only request,
return the findings to the user. Hold dependent tasks until the choice is
settled. Make the decision if the user delegated it; otherwise, ask the user
to decide. Include the decision and relevant findings in the implementation
assignment.

## Checkouts

Use Treehouse for every mission worktree. The coordinator acquires, verifies,
and returns the leases. If Treehouse cannot complete a required operation,
stop the affected work and report the blocker. Do not use another worktree
tool or a checkout outside Treehouse as a fallback.

Choose a unique, lowercase mission label, for example `media-report-4e8d2c`,
and use it in every assigned repository. Labels start with a lowercase letter
or digit, can contain hyphens, and can be at most 64 characters long. Use one
lease for that label in each assigned repository. Acquire it with this helper:

```sh
helper="$HOME/.config/rex/plugins/thrall/checkout.sh"
sh "$helper" get "$repo" "$label"
```

Pass the absolute source repository root. Use the same Treehouse pool settings
for every command. `get` reuses the lease if it exists. Otherwise, it runs
`treehouse get --no-fetch --lease --lease-holder "$label" -b "mission/$label" --json`.
Use `get-detached` for an entirely read-only repository. Both accept an optional
local base branch after the label on first acquisition, for example
`sh "$helper" get "$repo" "$label" "$base"`. Wait for prerequisites that affect
the base before acquiring the lease.

Use `treehouse status --json` from the source repository to inspect its pool.
If the user selects an existing checkout, it must appear there with a lease
for the mission label. Use the helper below to verify that lease before
accepting the checkout.

Record the returned `path`, `name` (the slot), `lease_id`, `branch`, and the
starting commit (`git -C "$checkout" rev-parse HEAD`). Before opening or
resuming a pane or submitting work, verify the recorded lease:

```sh
sh "$helper" enter "$repo" "$label" "$lease_id"
```

`enter` finds the slot by its exact `lease_holder` in the assigned repository,
checks the lease ID, and resolves its path with `treehouse enter --print-path`.
It returns lease metadata as JSON without acquiring a new slot. Use the
resolved path as the working directory after confirming that the path and
branch still match the mission record. If the lease is missing, ambiguous, or
changed, stop and report the blocker.

For manual review or push, give the user the exact `treehouse enter SLOT`
command with the recorded slot name. The user runs it from the source repository
with the same pool settings while the lease is still current. Closing a pane or
exiting the shell leaves the lease in place.

For authorized cleanup, wait for all workers and tools to stop. Keep leases
with uncommitted or unmerged work. Return each remaining worktree by its
recorded lease ID:

```sh
treehouse return --if-lease-id "$lease_id" "$checkout"
```

The local mission branch and its commits survive return. If the return fails,
report the blocker.

## Verification scope

Give each contributor the checks it can complete independently.
Specify the target, constraints, original baseline, and evidence to return.

Use a separate worker when the user requests independent review,
when interaction between deliverables needs testing, or when the consequences
of a missed defect warrant another assessment. Choose a role whose description
covers the checks and use a worker session that did not produce the result.
A self-contained deliverable with sufficient independent evidence can go
straight to handoff.

Assign shared code review once. Tell the writers which checks are deferred
and preserve any additional reviews required by repository instructions.
Start verification after all contributors, subagents, and tools have stopped.
Give the assessor the original objective and criteria, baseline,
combined deliverable, task owners, and check results.
For code, include the base and the whole change, including untracked files.
Give assessors and replacement workers a short history of attempts and
findings, including the best result so far and any recurring gaps.

## Workers

Prepare every prompt and stable assignment ID before opening any worker pane.
For example, build an assignment object from `$prompt`:

```sh
id=$(uuidgen) || exit
assignment=$(jq -cn --arg id "msg_${id//-/}" --arg text "$prompt" \
  '{id: $id, text: $text}') || exit
```

Build `$batch` as a JSON object with the mission `label` and a `tasks` array.
Each task has a `name`, `role` (the exact `id` from discovery), `assignment`
object, and `checkouts` array. For every checkout, include the absolute
Treehouse `path`, absolute source `repo`, `lease_id`, and recorded `branch` (an
empty string for detached HEAD). The first checkout supplies the pane's working
directory. Follow the [worker assignment instructions](../SKILL.md#include-in-worker-assignments)
and include all approved paths and starting commits in the prompt. Describe the
work in technical terms. Leave role IDs and pane labels out of prompts.

Run one `rex do` invocation at a time for this mission, always against the
original invoking pane. Before dispatch, it starts or locates a receiver on
the same local Rex server. It rechecks the leases and adds the assignment's
report command to the prompt.

### Dispatch and arrange panes

```sh
coordinator="$HOME/.config/rex/plugins/thrall/coordinate.lua"
rex --autostart=false do -b "$invoking_block" --for 10m --fail-fast "$coordinator" --args "$batch"
```

The script opens the first worker in a `↳ Parent tab · workers [1]` tab next to
the invoking tab without taking focus. The count shows open tiled panes,
including idle workers. If the tab closes, the next new worker opens a
replacement. Keep both tabs in the same Rex session.

For each additional new pane, the script emits a `launch_worker` event and returns
after preparing the batch. Each event carries `worker.assignment_id`,
`detail.window_id`, and `detail.layout`, a Rex terminal block with the
prepared working directory and command. Keep its temporary pane label,
which is the assignment ID, until registration.

1. Use the Rex skill to choose the splits for the batch. If the tab already
   existed, inspect the layout once via `rex session inspect "$invoking_block" --json`
   and find the tiled layer by `detail.window_id`, even if the tab was renamed
   or moved. Plan from the first pane ID if the script just opened the tab. Use
   both split directions when it makes panes easier to read. For example, on
   a wide tab, four panes can use two rows of two and five can use rows of two
   and three. Use Rex split ratios to give the panes in a row similar widths.
2. Before each split, call the script with `verify_launch` set to the assignment
   ID. This rechecks the saved checkout paths and leases and confirms that
   no pane already has the launch label. Run the split only if the check
   succeeds, including when you resume an interrupted batch.
   Use `rex split --focus=false --shell=none --json` with your chosen pane ID
   and direction, and pass the prepared label, working directory, and command
   as given. Pass each command argument separately. The equivalent Rex API
   call below passes the prepared layout through unchanged and also accepts
   a split ID as the anchor:

   ```sh
   verify_args=$(printf '%s\n' "$launch_event" |
     jq -ce --arg label "$label" '{label: $label, verify_launch: .worker.assignment_id}') || exit
   split_args=$(printf '%s\n' "$launch_event" |
     jq -ce --arg anchor "$split_anchor" --arg direction "$direction" --arg side "$side" \
       '{anchor_id: $anchor, direction: $direction, side: $side, focus: false, layout: .detail.layout}') || exit
   rex --autostart=false do -b "$invoking_block" "$coordinator" --args "$verify_args" &&
     printf '%s\n' "$split_args" | rex --autostart=false api call -s "$invoking_block" session.new_split -
   ```

   In the API, `horizontal` puts panes side by side and `vertical` stacks
   them. `side` is `before` or `after`; optional `ratio` is the share for the
   left or top side. To give a third pane the same width as the other two in
   a row, split the whole row by its split ID and give the original pair
   two thirds of the width. Save each returned pane ID (`block_ids[0]`) for
   use as an anchor or to register that worker.
3. Call the coordinator script again with the same task objects for those panes,
   `launched_panes: {"ASSIGNMENT_ID": "BLOCK_ID"}`, and any outstanding
   assignments in `pending`. The script checks each pane's tab and assignment
   label, records its ID, and sets its normal worker label.

Each role in `~/.config/rex/thrall.lua` sets a `harness`:

- `"opencode"` runs `opencode --session ID`. The script validates the OpenCode
  session's directory, agent, and model, and submits the prompt through the
  OpenCode service once it records a running pane.
- `"claude"` runs Claude Code with `agent` for `--agent`, `model.id` for
  `--model`, and `model.variant` for `--effort` when set. Optional `flags`
  are extra arguments, one per list entry.
- `"command"` runs the executable and arguments listed in `command`.

Claude Code and custom commands receive the prompt as the last argument
and run in interactive mode. Complete any trust or authentication prompts in
the worker pane. The receiver can accept a report before the pane is registered.

### Verification verdicts

Include this report format in verification assignments. Start the report text
with the verdict. Identify the revision checked and give evidence per criterion.
The Rex status describes delivery of the assessment; the verdict describes the
result under assessment.

| Verdict | Rex status | Coordinator action |
| --- | --- | --- |
| `PASS` | `completed` | Accept once all required checks pass on the same final revision. Do not assign optional improvements. |
| `REVISE` | `completed` | Decide whether another correction is justified before assigning it. |
| `BLOCKED` | `blocked` | Stop the affected work. Identify the missing input, conflicting requirements, or stalled attempts and the decision needed. |

For assessment-only requests, return the findings to the user. For authorized
changes, follow these steps only on `REVISE`:

1. Check that each proposed step is feasible within scope, targets an unmet
   criterion, and has supporting evidence. Compare the combined result with
   the best previous result. Look for recurring gaps and fixes that undo
   one another.
2. If progress stalls, continue only when new evidence supports a materially
   different approach. If you cannot justify a feasible next step, stop and
   report the unmet criteria, best result, and what would unblock progress.
3. Route each gap, supporting evidence, and confirming check to the original
   worker. Reassess the combined result against the same criteria and baseline.

Treat a missing verdict or incomplete evidence as unresolved. A failed
assignment uses `failed` and supplies no verdict.

### Wait for reports

The receiver saves each assignment's report before acknowledging it. Reports
arrive even while the coordinator is between calls and remain available after
the receiver restarts. An identical retry is acknowledged as the same report.
The report stays in
`${XDG_STATE_HOME:-$HOME/.local/state}/rex/thrall/LABEL/ASSIGNMENT_ID/report.json`.

Record each worker's `window_id` and `block_id` for inspection. When the call
returns, pass the same `label` and the unfinished assignments in
`pending: {"ID": {}}`, keyed by assignment ID. Carry over
`reported_blocks` and `report_only` from the latest `worker` object when present.
Omit `tasks` to wait without submitting anything, or include newly ready tasks.

- **`report`:** `detail` holds the assignment ID, status, and worker's report.
  Remove the assignment from `pending`. Interpret verification reports using
  the [verdicts](#verification-verdicts) above. `failed` and
  `blocked` end the attempt without unblocking dependencies. Verify the result
  and that the tools using the checkout have stopped before starting dependent
  work or verification.
- **`blocked`:** Rex saw a persistent request for attention in the worker pane.
  Tell the user which pane needs input and keep that assignment in `pending`.
- **`worker_tab_warning`:** Rex could not link the worker tab, place it next to
  the invoking tab, or start live title updates. Use
  `detail.window_id` to find the existing tab. Keep tracking the assignment
  without opening a replacement.
- **`reconcile`:** Inspect the pane, assignment, and its active tools. Carry
  `report_only: true` in its `pending` entry to wait for its report without
  waking for the same pane problem again. Omit the flag to watch the pane again.
  If the script did not send the OpenCode prompt, recover the pane first.
- **Timeout:** Keep waiting for outstanding assignments. Ask for the same report
  if a worker finished but hasn't sent it. A pane exit or a cleared OSC status
  cannot resolve an assignment.
- **`receiver_lost`:** Reattach with the same mission label and pending
  assignments. The script relaunches the receiver and reads saved reports.
  Workers whose report failed can retry once it is back.

If dispatch stops midway, retain the IDs already printed and reuse the exact
task object and assignment ID for a retry. The script returns a saved report
even when Rex did not confirm the pane.

- **Additional panes:** If a split timed out or registration was interrupted,
  inspect the worker tab before issuing another split. Register the pane
  you already opened via `launched_panes`, with its assignment ID as its
  label. Pass `false` only if you confirmed that Rex did not create a pane.
  If you confirm that Claude Code or the custom command never started, use a
  new assignment ID for a fresh launch. If the command may have run, keep
  waiting by assignment ID. If OpenCode exited before pane registration,
  recover the saved OpenCode session as described below.
- **Unconfirmed OpenCode launch or early exit:** Retry submission with the same
  assignment ID. If no pane was recorded, the prompt was never sent. Find
  the pane for the `session_id` in the `reconcile` event's `worker`. If no
  pane is running that session, verify the recorded lease with the
  [checkout helper](#checkouts). Run `opencode --session SESSION_ID` in the
  working directory resolved by Treehouse.
  Split in the shared worker tab with `rex split --shell=none --focus=false`.
  If the worker tab is gone, call `new_subtab` from the invoking pane with
  `label: "workers"`, `focus: false`, and `parent_window_id` set to the invoking
  tab's ID. Use the assigned `cwd`, `shell: "none"`, and
  `command: ["opencode", "--session", "SESSION_ID"]`.
  Retry with the exact original task and a top-level
  `recover_panes: {"ID": "BLOCK_ID"}`. The coordinator script verifies the
  executable and OpenCode session before recording the pane and submitting
  the original prompt ID. It processes these recoveries before opening panes
  for new tasks in the batch.
- **Unconfirmed launch of Claude Code or a custom command:** Inspect the
  worker tab before dispatching a replacement. Keep any uncertain assignment
  in `pending` by ID. An exact retry watches a recorded pane without sending
  input again.

If Rex did not confirm the first worker tab and the script asks for
`recover_worker_tab`, inspect the Rex session before dispatching more work. Pass
`recover_worker_tab: {"assignment_id": "FIRST_ID", "window_id": "WINDOW_ID"}`
with the next batch to identify the tab that already opened. Set `window_id` to
`false` only after confirming that no matching worker tab remains for
`FIRST_ID`. This repairs the tab link; continue to track the first assignment
separately by ID.

For revisions, reassessment, or work resumed after a `blocked` report, use a new
assignment ID. Once the last assignment on the pane has reported and its tools
have stopped, keep the same `role` and pass its `assignment_id` as
`previous_assignment_id` to reuse the running pane and checkouts. For
Claude Code or a custom command, confirm the pane is at an empty prompt in
the assigned checkout. If the pane is gone, use a new pane after confirming
that the previous work and tools stopped. To resume an OpenCode session,
you can pass the worker's original `session_id`.

After collecting the results and finishing the mission, call the same script
with `{"label":"LABEL","finish":true}` and the original pane. This stops the
receiver and keeps the reports and worker panes available. Closing the
coordinator pane or its Rex session also stops the receiver.
