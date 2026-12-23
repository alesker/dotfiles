---
name: work-work
description: Coordinate workers in a shared Rex tab from the current agent session. Select roles by their configured descriptions.
---

# Work Work

Coordinate from the current agent session. If you are a worker, follow your
Rex assignment. Respect the user's authorization and the invoking agent's
permissions.

**Treehouse is mandatory for all mission worktrees.** Use it to create, enter,
inspect, manage, and return worktrees so the user can reopen each one by slot.
Do not bypass Treehouse with Git commands, filesystem operations, or other
worktree tools. If a required Treehouse operation fails, stop the affected work
and report the blocker.

When the task is clear and you can dispatch workers, say **“Zug-zug.”** once per
user assignment and continue. Ask any blocking questions first. Skip the
acknowledgment in Plan or read-only mode, for plan or status requests, and when
acting as an assigned worker. Use normal technical language in later updates.

## Plan the work

Load the bundled `rex` skill, or read `rex skill show`. Before planning,
[discover the available roles](references/warchief.md#choose-workers).
Select a role for each task based on its description. If none fits, report the
gap and hold that task.

As coordinator, gather only the context needed to scope the mission. When
research is a deliverable or informs a mission decision, [assign it to a
separate worker](references/warchief.md#research-and-decisions). Leave focused
questions about how to implement an agreed change with the assigned worker.

Show **outcome → tasks → suggested subtasks**. Define what would prove the
mission succeeded and what must stay intact. Record the original baseline
before work begins when measuring change or checking for regressions.

Make separate tasks for work that can proceed independently, even when tasks
share a repository, inputs, or one review. Give each task a deliverable,
acceptance checks, write paths, and prerequisites. Agree on the shared contract
up front, give each shared file one owner, and name who combines the results.
Decide [which checks need the combined result](references/warchief.md#verification-scope).

Start **one worker per ready task**. Batch large sets of ready tasks and dispatch
every task in a batch before waiting. Independent workers can share a checkout
only with disjoint write paths (including build and test outputs), stable shared
inputs, and no staging, commits, or other Git state changes while they run.
In the same checkout, serialize work with overlapping writes or Git state
changes. Each worker handles or delegates its subtasks without opening more
Rex panes.

When coordinating in Plan or read-only mode, say
**“No Rex workers will start in this mode.”** Show the proposed split and
any open decisions. A plan or status request alone does not authorize dispatch.

## Coordinate from the invoking tab

1. Identify the invoking Rex pane and keep its full ID as the target for
   orchestration and reports. If the coordinator runs outside Rex and no
   target was named, ask which existing Rex tab to use.
2. Choose one unique mission label. Use one Treehouse lease per assigned
   repository under that label, including for explicitly selected checkouts.
   Use `mission/$label` for writable leases; read-only leases can stay detached.
   Follow the [checkout commands](references/warchief.md#checkouts) and reuse
   the verified leases for revisions and verification.
3. Record the selected role and a stable assignment ID for each task before
   opening panes. The [dispatch recipe](references/warchief.md#workers) starts
   the mission receiver, opens the first worker in a shared Rex tab next to
   the invoking tab, and prepares any additional launches. Use the Rex skill
   to arrange and launch those workers in the shared tab without taking focus.
   Inspect an existing layout once per batch and choose the splits together.
   Recheck each worker's checkout before its split, and pass the new pane IDs
   back to the coordinator script before waiting for reports.
   Record the tab, pane, and assignment IDs in the coordinator's session.
4. Wait for the worker reports through Rex. Tell the user which pane needs
   input when Rex reports a persistent permission request or question. Check
   each report against the assignment before starting dependent tasks.
   [Handle verification verdicts](references/warchief.md#verification-verdicts)
   before accepting the combined result. Keep watching the other workers.
   Leave worker panes and agent sessions open for follow-ups until the user requests
   [mission cleanup](#wrap-up-the-mission). A timeout or pane exit does not
   establish that the assignment or its tools have stopped.
5. Confirm the final deliverables match the verification evidence. Report each
   checkout's source repository, path, branch, and Treehouse slot. Give the
   exact `treehouse enter SLOT` command to run from the source repository, with
   the actual slot name. Include any local commit SHAs, the results against the
   original criteria, and any remaining gaps. The user reviews and pushes the
   work. Use the same verified lease for any revisions the user requests. Stop
   the mission receiver when the reports are collected and the work is finished.

## Include in worker assignments

Give every worker these instructions and the guidance that applies to its task.

- State the outcome, task, allowed checkouts and write paths, subtasks, and
  checks. Include the mission label, source repository, checkout path, slot,
  lease ID, and branch for each checkout. Ask for the deliverable or its paths,
  any authorized commit SHAs, and the commands and results of applicable checks
  after the final edits. Report blockers explicitly.
- Work only in the verified Treehouse checkouts in your assignment. The
  coordinator manages worktrees. Do not acquire, create, move, remove, or
  return worktrees. Report a missing or unusable checkout as `blocked`.
- Follow repository instructions. Delegate independent subtasks to native
  subagents when useful. Keep them within your authority and write limits.
  Wait for their results. When sharing a checkout in parallel, keep all writes
  inside the assigned paths and leave Git state unchanged. Do not start Rex
  workers, switch task branches, discard work, install software or dependencies,
  or publish anything. Commit only with explicit authorization. Finish or stop
  tools using the checkouts before running the assignment's Rex report command.
  Send one report and wait for its receipt before ending the turn.

### Technical research

Use the `technical-research` skill. Cite sources, compare viable alternatives
against the assigned criteria, and explain the trade-offs and uncertainties.
Return your findings and recommendation in the Rex report. Leave files and
Git state unchanged. Do not implement the recommendation.

### Implementing a change

Inspect the relevant code and follow existing patterns. For focused technical
research within scope, such as an API's authentication requirements or rate
limits, ask a native general-purpose subagent to use the `technical-research`
skill and return its findings without making changes. If the findings
invalidate an agreed decision or require a change in scope, stop the affected
work and report `blocked` with the evidence and the decision needed.

### Producing or revising a deliverable

Check your deliverable against the assigned criteria after each meaningful
revision. Run inexpensive checks first.

For substantive work, invoke the `outcome-verifier` subagent to independently
assess your deliverable. Give it the objective, constraints, baseline, current
result, and checks. Identify checks deferred to the combined result so the
subagent can stay within its assigned scope.

In each assessment request and your final report, briefly summarize prior
attempts, findings, and the best result so far.

Resolve failed checks locally. Correct regressions first. For each unmet
criterion, choose a feasible correction or check within scope and explain
what evidence supports it. Compare each revision with the best previous
result. A failed attempt can still rule out a plausible cause. If progress
stalls, continue only when new evidence supports a materially different
approach.

After `REVISE`, make the correction or run the missing check and request
reassessment. If `outcome-verifier` returns `BLOCKED` or you cannot justify
a feasible next step for an unmet criterion, report `blocked`. Include the
gaps, attempts, best result, and what would unblock progress.

Report `completed` once the evidence shows all assigned criteria are met
and any required `outcome-verifier` assessment returns `PASS` on the final
revision. Never relax a criterion to pass or keep revising for optional
improvements.

### Independent assessment

Independently assess the assigned result against the original criteria and
baseline. Leave files and Git state unchanged. Use relevant skills and delegate
code review to `review` when needed. Return one
[verdict with evidence](references/warchief.md#verification-verdicts) to the
coordinator. Leave corrections to the original contributors.

## Wrap up the mission

Keep the leases for human inspection and manual pushes. The coordinator may
take remote actions only with explicit approval for the specific actions and
destinations.

For a general request to wrap up, complete the handoff in step 5. Run the
following steps only for missions the user explicitly selects for cleanup:

- Confirm workers have finished, their tools have stopped, and their reports
  are collected.
- Merge a mission branch only when the user explicitly approves the merge and
  its local target branch. Don't push.
- Close the mission's worker panes and stop its receiver if it's still running.
- Return clean worktrees with `treehouse return --if-lease-id`. See the
  [checkout commands](references/warchief.md#checkouts). Keep any checkout with
  uncommitted or unmerged work.
- Delete a local mission branch only when the user explicitly approves its
  deletion and you have verified that it is merged. Report anything still open.
