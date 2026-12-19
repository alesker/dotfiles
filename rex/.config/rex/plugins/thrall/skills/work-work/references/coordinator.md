# Coordinating work in Rex

Use the native Rex commands from the Rex skill. Keep task dependencies, worker
IDs, and results in the invoking chat.

## Checkouts

Choose a unique, lowercase mission label, for example `media-report-4e8d2c`,
and use it in every assigned repository. Labels start with a lowercase letter
or digit, can contain hyphens, and can be at most 64 characters long. By default,
the coordinator acquires one lease for that label in each repository:

```sh
helper="$HOME/.config/rex/plugins/thrall/checkout.sh"
sh "$helper" get "$repo" "$label"
```

Pass the absolute checkout root. Use the same Treehouse pool settings for
every lookup. `get` reuses the lease if it exists. Otherwise, it runs
`treehouse get --no-fetch --lease --lease-holder "$label" -b "mission/$label" --json`.
Use `get-detached` for an entirely read-only repository. Both accept an optional
base branch after the label on first acquisition. Wait for prerequisites that
affect the base before acquiring it.

Record the returned `path`, `name` (the slot), `lease_id`, `branch`, and the
starting commit (`git -C "$checkout" rev-parse HEAD`). The coordinator checks the
lease before opening the pane or submitting work. To diagnose a lease problem,
look it up by ID:

```sh
sh "$helper" enter "$repo" "$label" "$lease_id"
```

`enter` finds the slot by its exact `lease_holder` in the assigned repository,
checks the lease ID, and resolves its path with `treehouse enter --print-path`.
It does not acquire a new slot. If the lease is missing, ambiguous or changed,
stop and inspect the original checkout before proceeding.

For manual review or push, the user can run `treehouse enter SLOT` from the source
repository while that lease is still current. Closing a pane or exiting the
shell leaves the lease in place. After all workers and tools stop and the work
is preserved, release the lease with the user's authorization:

```sh
treehouse return --if-lease-id "$lease_id" "$checkout"
```

The local mission branch and its commits survive return. Preserve uncommitted
changes before releasing the slot.

An explicitly selected `worktree` path takes precedence. Confirm it belongs
to the repository and is dedicated to this mission. For a Treehouse slot,
require a lease with the mission label and record its ID. For `new_from`, use
`git worktree add` with an authorized local ref and a new path outside the pool.
Use `mission/$label` if creating a branch. Reuse those exact paths for later work.

## Workers

Prepare every prompt and stable assignment ID before opening any worker pane.
For example, build an assignment object from `$prompt`:

```sh
id=$(uuidgen) || exit
assignment=$(jq -cn --arg id "msg_${id//-/}" --arg text "$prompt" \
  '{id: $id, text: $text}') || exit
```

Build `$batch` as a JSON object with the mission `label` and a `tasks` array.
Each task has a `name`, `role` (`implementation` or `review`), `assignment`
object, and `checkouts` array. Use `{ "path": "/absolute/checkout" }` for an
explicit checkout outside the pool. For a Treehouse checkout, also include the
absolute source `repo`, `lease_id`, and the recorded `branch` (an empty string
for detached HEAD). The first checkout supplies the pane's working directory.
Include all approved paths and starting commits in the prompt.

Run one `rex do` invocation at a time for this mission, always against the
original invoking pane. Before dispatch, it starts or locates a receiver on
the same local Rex server. It rechecks the leases and adds the assignment's
report command to the prompt.

### Dispatch and arrange panes

```sh
coordinator="$HOME/.config/rex/plugins/thrall/coordinate.lua"
rex --autostart=false do -b "$invoking_block" --for 10m --fail-fast "$coordinator" --args "$batch"
```

Thrall opens the first worker in a `↳ Parent tab · workers` tab next to the
invoking tab without taking focus. If that tab closes, the next new worker
opens a replacement. Keep both tabs in the same Rex session.

For each additional new pane, Thrall emits a `launch_worker` event and returns
after preparing the batch. Each event carries `worker.assignment_id`,
`detail.window_id`, and `detail.layout`, a Rex terminal block with the
prepared working directory and command. Keep its temporary pane label,
which is the assignment ID, until registration.

1. Use the Rex skill to choose the splits for the batch. If the tab already
   existed, inspect the layout once via `rex session inspect "$invoking_block" --json`
   and find the tiled layer by `detail.window_id`, even if the tab was renamed
   or moved. Plan from the first pane ID if Thrall just opened the tab. Use
   both split directions when it makes panes easier to read. For example, on
   a wide tab, four panes can use two rows of two and five can use rows of two
   and three. Use Rex split ratios to give the panes in a row similar widths.
2. Before each split, call Thrall with `verify_launch` set to the assignment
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
3. Call the coordinator again with the same task objects for those panes,
   `launched_panes: {"ASSIGNMENT_ID": "BLOCK_ID"}`, and any outstanding
   assignments in `pending`. Thrall checks each pane's tab and assignment
   label, records its ID, and sets its normal worker label.

Each role in `~/.config/rex/thrall.lua` must set `harness`:

- `"opencode"` opens `opencode --session ID`. Thrall validates the session's
  directory, agent, and model, and submits the prompt through the OpenCode
  service once it records a running pane.
- `"claude"` uses `agent` for `--agent`, `model.id` for `--model`, and
  `model.variant` for `--effort` when set. Optional `flags` are extra arguments,
  one per list entry.
- `"command"` runs the executable and arguments listed in `command`.

Claude and custom `command` profiles receive the prompt as the last argument
and run in interactive mode. Complete any trust or auth prompts in the worker
pane. The receiver can accept a report before the pane is registered.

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
  Remove the assignment from `pending`. `completed` means the worker delivered
  its result; a completed review can still require changes. `failed` and
  `blocked` end the attempt without unblocking dependencies. Verify the result
  and that the tools using the checkout have stopped before starting dependent
  work or review.
- **`blocked`:** Rex saw a persistent request for attention in the worker pane.
  Tell the user which pane needs input and keep that assignment in `pending`.
- **`worker_tab_warning`:** The worker tab opened, but Rex could not link it,
  place it next to the invoking tab, or start live title updates. Use
  `detail.window_id` to find the existing tab. Keep tracking the assignment
  without opening a replacement.
- **`reconcile`:** Inspect the pane, assignment, and its active tools. Carry
  `report_only: true` in its `pending` entry to wait for its report without
  waking for the same pane problem again. Omit the flag to watch the pane again.
  If Thrall says it did not send the OpenCode prompt, recover the pane first.
- **Timeout:** Keep waiting for outstanding assignments. Ask for the same report
  if a worker finished but hasn't sent it. A pane exit or a cleared OSC status
  cannot resolve an assignment.
- **`receiver_lost`:** Reattach with the same mission label and pending
  assignments. Thrall relaunches the receiver and reads saved reports.
  Workers whose report failed can retry once it is back.

If dispatch stops midway, retain the IDs already printed and reuse the exact
task object and assignment ID for a retry. Thrall returns a saved report
even when Rex did not confirm the pane.

- **Additional panes:** If a split timed out or registration was interrupted,
  inspect the worker tab before issuing another split. Register the pane
  you already opened via `launched_panes`, with its assignment ID as its
  label. Pass `false` only if you confirmed that Rex did not create a pane.
  If you confirm that the CLI never started in a Claude or custom-command pane,
  use a new assignment ID for a fresh launch. If the command may have run,
  keep waiting by assignment ID. For an OpenCode pane that exited before
  registration, recover the saved session as described below.
- **Unconfirmed or exited OpenCode pane:** Retry submission with the same
  assignment ID. If no pane was recorded, the prompt was never sent. Find
  the pane for the `session_id` in the `reconcile` event's `worker`. If no
  pane is running that session, run
  `opencode --session SESSION_ID` directly in the assigned checkout. For an
  older record with no `window_id` field, split in the invoking tab. Otherwise,
  split in the shared worker tab. Use `rex split --shell=none --focus=false`.
  If the worker tab is gone, call `new_subtab` from the invoking pane with
  `label: "workers"`, `focus: false`, and `parent_window_id` set to the invoking
  tab's ID. Use the assigned `cwd`, `shell: "none"`, and
  `command: ["opencode", "--session", "SESSION_ID"]`.
  Retry with the exact original task and a top-level
  `recover_panes: {"ID": "BLOCK_ID"}`. The coordinator verifies the executable
  and session before recording the pane and submitting the original prompt ID.
  It processes these recoveries before opening panes for new tasks in the batch.
- **Unconfirmed Claude or custom-command pane:** Inspect the worker tab before
  dispatching a replacement. Keep any uncertain assignment in `pending` by
  ID. An exact retry watches a recorded pane without sending input again.

If Rex did not confirm the first worker tab and Thrall asks for
`recover_worker_tab`, inspect the session before dispatching more work. Include
`recover_worker_tab: {"assignment_id": "FIRST_ID", "window_id": "WINDOW_ID"}`
with the next batch to identify the tab that already opened. Set `window_id` to
`false` only after confirming that no matching worker tab remains for
`FIRST_ID`. This repairs the tab link; continue to track the first assignment
separately by ID.

For revisions, re-review, or work resumed after a `blocked` report, use a new
assignment ID. Once the last assignment on the pane has reported and its tools
have stopped, pass its `assignment_id` as `previous_assignment_id` to reuse the
running pane and checkouts. For Claude and custom `command` profiles, also
confirm the pane is at an empty prompt in the assigned checkout. If the pane is
gone, use a new pane after confirming that the previous work and tools stopped.
For OpenCode you can include the original `session_id` to reopen that chat.
Older assignments that started in the invoking tab can still reuse or recover
panes there.

After collecting the results and finishing the mission, call the same script
with `{"label":"LABEL","finish":true}` and the original pane. This stops the
receiver and keeps the reports and worker panes available. Closing the
coordinator pane or its Rex session also stops the receiver.
