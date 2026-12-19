---
name: work-work
description: Coordinate implementation, research, or review from this chat using worker panes in a shared companion Rex tab.
---

# Work Work

Coordinate from this chat. A worker already assigned a Rex task follows its
assignment. Respect the user's authorization and the invoking agent's permissions.

When the task is clear and you can dispatch workers, say **“Zug-zug.”** once per
user assignment and continue. Ask any blocking questions first. Skip the
acknowledgment in Plan or read-only mode, for plan or status requests, and when
acting as an assigned worker. Use normal technical language in later updates.

## Plan the work

Show **outcome → tasks → suggested subtasks**. Give each task a distinct
deliverable, acceptance checks, write paths, and prerequisites. Make separate
tasks for work that can be implemented independently, even when the tasks share
a repository, inputs, or one review. Agree on the shared contract up front,
give each shared file one owner, and name who combines the results.

Start **one worker per ready task**. Batch large sets of ready tasks and dispatch
every task in a batch before waiting. Independent workers can share a checkout
only with disjoint write paths (including build and test outputs), stable shared
inputs, and no staging, commits, or other Git state changes while they run.
Serialize work with overlapping writes or Git state changes, or use separate
explicitly selected checkouts. Each worker handles or delegates its subtasks
without opening more Rex panes. Start a shared review after all contributing
workers and their tools stop, and give the reviewer their results and checks.

In Plan or read-only mode, say **“No Rex workers will start in this mode.”**
Show the proposed split and any open decisions. A plan or status request alone
does not authorize dispatch.

## Coordinate from the invoking tab

1. Load the bundled `rex` skill, or read `rex skill show`. Identify the invoking
   pane and keep its full ID as the target for orchestration and reports.
   If this chat is outside Rex and no target was named, ask which existing tab to use.
2. Choose one unique mission label. By default, lease one Treehouse checkout
   per assigned repository under that label. Use `mission/$label` for writable
   leases; read-only leases can stay detached. Honor explicitly selected
   checkouts and reuse the recorded paths for revisions and review. See the
   [checkout commands](references/coordinator.md#checkouts).
3. Use the implementation profile in `~/.config/rex/thrall.lua`, or the
   review profile when the user asks for an independent reviewer. Prepare the
   assignments and IDs before opening panes. The [dispatch recipe](references/coordinator.md#workers)
   starts the mission receiver, opens the first worker in a shared tab next
   to this chat, and prepares any additional launches. Use the Rex skill to
   arrange and launch those workers in the shared tab without taking focus.
   Inspect an existing layout once per batch and choose the splits together.
   Recheck each worker's checkout before its split, and pass the new pane IDs
   back to Thrall before waiting for reports.
   Record the tab, pane, and assignment IDs in this chat.
4. Wait for the worker reports through Rex. Tell the user which pane needs
   input when Rex reports a persistent permission request or question. Verify
   each report before dispatching tasks it unblocks. Keep watching the other
   workers and leave their TUIs open for follow-ups until the user requests
   [mission cleanup](#wrap-up-the-mission). A timeout or pane exit does not
   establish that the assignment or its tools have stopped.
5. Inspect the diff and check results before handoff. Give dependent tasks their
   inputs when ready. Report each checkout, its branch, any local commit SHAs,
   and the verification results. The user reviews and pushes the work. Use the
   same recorded checkout for any revisions the user requests. Stop the
   mission receiver when the reports are collected and the work is finished.

## Include in every worker assignment

- State the outcome, task, allowed checkouts and write paths, subtasks, and
  checks. Include the mission label, source repository, checkout path, lease ID,
  and branch for each leased checkout. Workers use only their recorded checkouts.
  Ask for the deliverable or its paths, any authorized commit SHAs, and the
  commands and results of applicable checks after the final edits. Report
  blockers explicitly.
- Follow repository instructions. Native subagents inherit the same authority
  and write limits. Work locally in the assigned checkouts. When sharing a
  checkout in parallel, keep all writes inside the assigned paths and leave Git
  state unchanged. Do not start Rex workers, acquire or return worktrees, switch
  task branches, discard work, install software or dependencies, or publish
   anything. Commit only with explicit authorization. Finish or stop tools using
   the checkouts before running the assignment's Rex report command. Send one
   report and wait for its receipt before ending the turn.
- When one independent review covers several writers, tell the writers to
  verify their own changes and hand them back ready for review. The coordinator
  arranges the required independent review after all writers stop. The writers
  leave that review to the coordinator. If repository instructions require an
  additional review within a worker, account for it before dispatch.
- Workers using `review` read the entire change, including untracked files,
  and check the verification evidence. They report findings and whether
  changes are needed. They leave the checkout and Git state unchanged.

Keep the leases for human inspection and manual pushes. The coordinating chat
may take remote actions only with explicit approval for the specific actions
and destinations.

## Wrap up the mission

For a general request to wrap up, complete the handoff in step 5. Run the
following steps only for missions the user explicitly selects for cleanup:

- Confirm workers have finished, their tools have stopped, and their reports
  are collected.
- Merge a mission branch only when the user explicitly approves the merge and
  its local target branch. Don't push.
- Close the mission's worker panes and stop its receiver if it's still running.
- Return clean Treehouse worktrees by lease ID. Keep any checkout with
  uncommitted or unmerged work.
- Delete a local mission branch only when the user explicitly approves its
  deletion and you have verified that it is merged. Report anything still open.
