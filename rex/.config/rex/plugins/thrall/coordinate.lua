local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(/.*)/coordinate%.lua$")
assert(root, "Run coordinate.lua using its absolute path")
local handoff = dofile(root .. "/handoff.lua")
local args = rex.args
local state = handoff.state_dir(args.label)
local anchor = assert(rex.block_id, "Run Thrall against the invoking pane")
local pending, timers = {}, {}
local receiver, stopping

local function assignment_dir(id)
  return handoff.assignment_dir(state, id)
end

local function saved_report(id)
  return handoff.read(assignment_dir(id) .. "/report.json")
end

local function emit(event, block, detail, worker)
  local message =
    { event = event, block_id = block, worker = worker or pending[block], detail = detail }
  print(assert(rex.json.encode(message)))
end

local function wake(event, block, detail, worker)
  emit(event, block, detail, worker)
  if not stopping then
    stopping = true
    rex.after(0, function()
      rex.stop()
    end)
  end
end

local function collect_report(worker)
  local report = saved_report(worker.assignment_id)
  if not report then
    return false
  end
  local key = worker.block_id or worker.assignment_id
  if pending[key] and pending[key].assignment_id == worker.assignment_id then
    pending[key] = nil
  end
  wake("report", worker.block_id, report, worker)
  return true
end

local function collect_reports()
  for _, worker in pairs(pending) do
    collect_report(worker)
  end
end

local function reconcile(worker, reason)
  if not worker.report_only and not collect_report(worker) then
    worker.report_only = true
    wake("reconcile", worker.block_id, reason, worker)
  end
end

local function observe_blocked(block, record)
  local worker = pending[block]
  if
    not worker
    or worker.report_only
    or record.state ~= "blocked"
    or (worker.session_id and record.id ~= worker.session_id)
  then
    return
  end
  local id = record.id or ""
  worker.reported_blocks = worker.reported_blocks or {}
  if worker.reported_blocks[id] == record.updated_at then
    return
  end
  local pane_timers = timers[block] or {}
  timers[block] = pane_timers
  if pane_timers[id] then
    pane_timers[id]:cancel()
  end
  pane_timers[id] = rex.after(0.5, function()
    pane_timers[id] = nil
    if pending[block] ~= worker or worker.report_only or collect_report(worker) then
      return
    end
    local status, err =
      rex.block.call("com.superlogical.terminal", "program_status", { block_id = block })
    if not status then
      reconcile(worker, err)
      return
    end
    for _, current in ipairs(status.records) do
      if
        current.state == "blocked"
        and current.id == record.id
        and current.updated_at == record.updated_at
      then
        worker.reported_blocks[id] = current.updated_at
        wake("blocked", block, current)
        return
      end
    end
  end)
end

local command_submission_uncertain =
  "Rex did not confirm prompt submission; check the worker pane before retrying"

local function snapshot(worker)
  local block = worker.block_id
  if worker.command and not worker.submitted then
    local reason = command_submission_uncertain
    if worker.submission_error then
      reason = reason .. ": " .. worker.submission_error
    end
    reconcile(worker, reason)
    return
  end
  local process, err = rex.block.call("com.superlogical.terminal", "process", { block_id = block })
  if not process or process.last_exit then
    reconcile(worker, err or "Worker process exited without reporting")
    return
  end
  local status, status_error =
    rex.block.call("com.superlogical.terminal", "program_status", { block_id = block })
  if not status then
    reconcile(worker, status_error)
    return
  end
  for _, record in ipairs(status.records) do
    observe_blocked(block, record)
  end
end

local function verify_checkouts(checkouts)
  assert(type(checkouts) == "table" and #checkouts > 0, "Pass at least one checkout")
  for _, checkout in ipairs(checkouts) do
    assert(
      type(checkout) == "table"
        and type(checkout.path) == "string"
        and checkout.path:sub(1, 1) == "/",
      "Pass absolute checkout paths"
    )
    if next(checkout) == "path" and next(checkout, "path") == nil then
      local exists = assert(rex.exec({ "test", "-d", checkout.path }))
      assert(exists.ok, "Checkout directory is missing: " .. checkout.path)
    else
      assert(
        type(checkout.lease_id) == "string" and checkout.lease_id ~= "",
        "Pass the Treehouse lease ID for " .. checkout.path
      )
      assert(
        type(checkout.repo) == "string"
          and checkout.repo:sub(1, 1) == "/"
          and type(checkout.branch) == "string",
        "Pass the source repository and branch for " .. checkout.path
      )
      local current = assert(rex.json.decode(handoff.run({
        "sh",
        root .. "/checkout.sh",
        "enter",
        checkout.repo,
        args.label,
        checkout.lease_id,
      }, { timeout = 20 })))
      assert(
        current.path == checkout.path and current.branch == checkout.branch,
        "Mission checkout changed: " .. checkout.path
      )
    end
  end
end

local function verify_unique_launch_label(id, allowed_block)
  for _, block in ipairs(assert(rex.session.list_blocks({})).blocks) do
    assert(
      block.label ~= id or block.block_id == allowed_block,
      "Rex pane " .. block.block_id .. " already has the launch label for " .. id
    )
  end
end

local owner = handoff.read(state .. "/master.json")
assert(not owner or owner.block_id == anchor, "This mission belongs to another Rex pane")
if args.verify_launch ~= nil then
  assert(
    not args.tasks and not args.pending and not args.finish,
    "Verify a Rex launch in a separate call"
  )
  local worker = handoff.worker(state, args.verify_launch)
  assert(
    worker and worker.awaiting_pane and not saved_report(worker.assignment_id),
    "No pending Rex launch for " .. args.verify_launch
  )
  verify_unique_launch_label(worker.assignment_id)
  verify_checkouts(worker.checkouts)
  return
end
if args.finish then
  assert(not args.tasks and not next(args.pending or {}), "Finish after resolving all assignments")
  local client = owner and handoff.receiver(args.label)
  if client then
    local receipt = handoff.request(client, handoff.finish_action)
    assert(receipt and receipt.stopped, "Mission receiver did not confirm shutdown")
  end
  emit("receiver_stopped", anchor)
  return
end
if not next(args.pending or {}) and not (args.tasks and #args.tasks > 0) then
  return
end

local roles = args.tasks and dofile(root .. "/roles.lua")

local function start_receiver()
  local client = handoff.receiver(args.label)
  if client then
    assert(owner, "Rex client label is already in use: " .. args.label)
    return client
  end
  handoff.run({ "mkdir", "-p", "-m", "700", state })
  -- Keep accepting reports between coordinator invocations without a pane of its own.
  local process = assert(rex.exec.start({
    "/usr/bin/lockf",
    "-k",
    "-t",
    "0",
    state .. "/receiver.lock",
    "rex",
    "--autostart=false",
    "do",
    "-b",
    anchor,
    "--fail-fast",
    root .. "/receive.lua",
    "--args",
    assert(rex.json.encode({ label = args.label })),
  }, { detach = true, stdout = false, stderr = false }))
  for _ = 1, 40 do
    client = handoff.receiver(args.label)
    if client then
      local binding = handoff.read(state .. "/master.json")
      assert(binding and binding.block_id == anchor, "This mission belongs to another Rex pane")
      return client
    end
    rex.sleep(0.1)
  end
  process:kill()
  error("Mission receiver did not start for " .. args.label)
end

rex.on("client_performed", function(_, event)
  -- The event signals receipt; the report itself is in the mission directory.
  if event.client_id == receiver and event.action == handoff.report_action then
    collect_reports()
  end
end)
local function receiver_disconnected(_, event)
  if event.client_id ~= receiver then
    return
  end
  collect_reports()
  if next(pending) then
    wake("receiver_lost", anchor, "Reattach to restart the mission receiver")
  end
end
rex.on("client_disconnected", receiver_disconnected)
rex.on("client_connection_changed", function(ctx, event)
  if event.connection_state ~= "connected" then
    receiver_disconnected(ctx, event)
  end
end)

rex.on("terminal.program_status_changed", function(_, event)
  observe_blocked(event.block_id, event.record)
end)
local function worker_exited(_, event)
  local worker = pending[event.block_id]
  if worker then
    reconcile(worker, "Worker pane closed or its process exited")
  end
end
rex.on("terminal.child_exited", worker_exited)
rex.on("block_closed", worker_exited)
assert(rex.call("session.attach_all", { event_scope = "all" }))

for key, worker in pairs(args.pending or {}) do
  local saved = handoff.worker(state, worker.assignment_id or key)
  assert(
    saved and (saved.block_id == key or saved.assignment_id == key),
    "Pending worker does not match its saved assignment"
  )
  local saved_key = saved.block_id or saved.assignment_id
  assert(not pending[saved_key], "More than one pending entry for " .. saved_key)
  saved.reported_blocks = worker.reported_blocks
  saved.report_only = worker.report_only == true
  pending[saved_key] = saved
end
receiver = start_receiver()

local function describe(block)
  local info, err =
    rex.call("session.describe_block", { session_id = rex.session_id, block_id = block })
  return assert(info, err).block
end

local function verify_pane(block, window_id, launch)
  assert(block ~= anchor, "The coordinator pane cannot be reused as a worker")
  local description, err = rex.session.describe_block({ block_id = block })
  if launch and not description then
    return nil, nil, err
  end
  local info = assert(description, err).block
  assert(
    info.window_id and (not window_id or info.window_id == window_id),
    "Worker pane is outside its assigned tab: " .. block
  )
  if launch then
    assert(
      info.flavor == "com.superlogical.terminal.shell" and info.label == launch.assignment_id,
      "Rex pane does not match the reserved launch for " .. launch.assignment_id .. ": " .. block
    )
    verify_unique_launch_label(launch.assignment_id, block)
    return nil, info.window_id
  end
  local process =
    assert(rex.block.call("com.superlogical.terminal", "process", { block_id = block }))
  assert(process.child and not process.last_exit, "Worker process is no longer running: " .. block)
  return process.child, info.window_id
end

local function verify_recovered_opencode(process, binary, session)
  local pid = tostring(process.pid)
  local program = process.argv0
  if process.path == "/usr/bin/login" then
    -- On macOS, Rex's login wrapper can remain in the foreground process group.
    local children = handoff.run({ "/usr/bin/pgrep", "-P", pid })
    pid = assert(children:match("^(%d+)\n$"), "Cannot identify one OpenCode process in the pane")
    program = "-" .. binary:match("[^/]+$")
  end
  local running =
    assert(rex.exec({ "/usr/sbin/lsof", "-nP", "-a", "-p", pid, "-d", "txt", "-t", "--", binary }))
  assert(running.ok, "Recovered pane is not running " .. binary)
  local argv = { "/bin/ps", "-ww", "-p", pid, "-o", "args=" }
  local command = handoff.run(argv):gsub("\n$", "")
  assert(
    program and command == program .. " --session " .. session,
    "Recovered pane is not running OpenCode session " .. session
  )
end

local function verify_pane_reports(block, id, new_pane)
  -- The caller may have omitted a newer assignment from pending.
  local records = handoff.run({
    "find",
    state,
    "-mindepth",
    "2",
    "-maxdepth",
    "2",
    "-name",
    "worker.json",
    "-print0",
  })
  for path in records:gmatch("([^%z]+)%z") do
    local worker = handoff.read(path)
    if worker.block_id == block and worker.assignment_id ~= id then
      assert(not new_pane, "A new worker needs a new pane: " .. block)
      assert(
        saved_report(worker.assignment_id),
        "Wait for the report from " .. worker.assignment_id .. " before reusing pane " .. block
      )
    end
  end
end

local function same_checkouts(old, new)
  if #old ~= #new then
    return false
  end
  for i, checkout in ipairs(old) do
    local other = new[i]
    if
      checkout.path ~= other.path
      or checkout.repo ~= other.repo
      or checkout.lease_id ~= other.lease_id
      or checkout.branch ~= other.branch
    then
      return false
    end
  end
  return true
end

local function same_command(old, new)
  if not old or not new then
    return old == new
  end
  if #old ~= #new then
    return false
  end
  for i, part in ipairs(old) do
    if part ~= new[i] then
      return false
    end
  end
  return true
end

local function quote(text)
  return "'" .. text:gsub("'", "'\\''") .. "'"
end

local function prompt_for(assignment)
  local target = "-b " .. quote(anchor) .. " " .. quote(root .. "/report.lua")
  local report_args = "--arg label "
    .. quote(args.label)
    .. " --arg assignment_id "
    .. quote(assignment.id)
  return table.concat({
    "Rex assignment " .. assignment.id,
    "",
    assignment.text,
    "",
    "Report back using the Rex skill and the command below. Replace STATUS with completed, blocked, or failed.",
    "Finish or stop tools using the assigned checkouts before reporting. Include your deliverable, checks,",
    "and any findings or blockers. Send one final report for this assignment, then stop working on it.",
    "Wait for the receipt. If delivery fails, tell the coordinator and retry the same status and text.",
    "",
    "```sh",
    "jq -Rs " .. report_args .. " --arg status STATUS \\",
    "  '{label:$label,assignment_id:$assignment_id,status:$status,text:.}' <<'WORKER_REPORT' | \\",
    "  rex --autostart=false do " .. target .. " --args -",
    "REPLACE THIS LINE WITH YOUR REPORT",
    "WORKER_REPORT",
    "```",
  }, "\n")
end

local function executable(name)
  local path = handoff.run({ "sh", "-c", 'command -v "$1"', "sh", name }):gsub("\n$", "")
  assert(path:sub(1, 1) == "/", "Use an executable on PATH or an absolute path: " .. name)
  return path
end

local function append_arguments(cli, values, field)
  local message = "Set " .. field .. " to a list of strings"
  assert(type(values) == "table", message)
  -- Count all keys because # and ipairs can miss gaps and named arguments.
  local count = 0
  for _ in pairs(values) do
    count = count + 1
  end
  for i = 1, count do
    local value = values[i]
    assert(type(value) == "string", message)
    cli[#cli + 1] = value
  end
end

local function claude_command(role, id)
  local agent, model = role.agent, role.model
  assert(type(agent) == "string" and agent ~= "", "Set a Claude Code agent for " .. id)
  assert(
    type(model) == "table" and type(model.id) == "string" and model.id ~= "",
    "Set model.id for " .. id
  )
  local cli = { "claude", "--agent", agent, "--model", model.id }
  if model.variant ~= nil then
    assert(
      type(model.variant) == "string",
      "Set model.variant to a Claude Code effort level for " .. id
    )
    cli[#cli + 1] = "--effort"
    cli[#cli + 1] = model.variant
  end
  if role.flags ~= nil then
    append_arguments(cli, role.flags, id .. ".flags")
  end
  cli[#cli + 1] = "--"
  return cli
end

local function opencode_api(binary, method, path, body)
  local argv = { binary, "api", method, path }
  if body then
    argv[5], argv[6] = "--data", assert(rex.json.encode(body))
  end
  return assert(rex.json.decode(handoff.run(argv, { timeout = 20 }))).data
end

local worker_tab_path = state .. "/worker-tab.json"
local worker_tab = args.tasks and handoff.read(worker_tab_path)

local function start_worker_tab_listener(window_id)
  local id = window_id:gsub("^window:", "")
  local label = "thrall-worker-tab:" .. id
  if handoff.receiver(label) then
    return
  end

  local server = assert(rex.call("server.status", {}))
  local endpoint
  for _, listener in ipairs(server.listeners) do
    if listener.transport == "unix" then
      endpoint = listener.endpoint
      break
    end
  end
  assert(endpoint, "No local Rex socket for the Thrall tab listener")
  local title_state = state .. "/../worker-tab-" .. id
  -- The tab can outlive the mission receiver.
  local process = assert(rex.exec.start({
    "/usr/bin/lockf",
    "-ks",
    "-t",
    "0",
    title_state .. ".lock",
    "rex",
    "--autostart=false",
    "--server",
    endpoint,
    "do",
    "--session",
    rex.session_id,
    "--fail-fast",
    root .. "/watch_worker_tab.lua",
    "--args",
    assert(rex.json.encode({
      window_id = window_id,
      client_label = label,
      state_path = title_state .. ".json",
    })),
  }, { detach = true, stdout = false }))
  for _ = 1, 40 do
    local result, err = process:wait(0.1)
    if result then
      -- EX_TEMPFAIL means another launcher holds the tab's lock.
      assert(
        result.ok or result.code == 75,
        result.stderr ~= "" and result.stderr
          or "Thrall tab listener exited with status " .. result.code
      )
      return
    end
    assert(err == "timeout", err)
    if handoff.receiver(label) then
      return
    end
  end
  error("Thrall tab listener did not register for " .. window_id)
end

local function watch_worker_tab(window_id)
  if window_id then
    local ok, err = pcall(start_worker_tab_listener, window_id)
    if not ok then
      emit("worker_tab_warning", nil, { window_id = window_id, title_sync_error = tostring(err) })
    end
  end
end

local function save_worker_tab(record)
  handoff.save(worker_tab_path, record)
  worker_tab = record
end

local function window_in_session(id)
  if id then
    for _, window in ipairs(assert(rex.session.view({})).windows) do
      if window.window_id == id then
        return id
      end
    end
  end
end

local function current_worker_tab()
  return worker_tab and window_in_session(worker_tab.window_id)
end

if args.tasks and args.recover_worker_tab ~= nil then
  local recovery = args.recover_worker_tab
  assert(
    type(recovery) == "table"
      and (type(recovery.window_id) == "string" or recovery.window_id == false),
    "Pass the opening assignment ID and a confirmed window ID (or false) in recover_worker_tab"
  )
  local opening = worker_tab and worker_tab.opening_assignment_id
  if opening then
    assert(
      recovery.assignment_id == opening,
      "Confirm recovery for the worker tab opened by " .. opening
    )
    if recovery.window_id == false then
      save_worker_tab({})
    else
      assert(
        recovery.window_id ~= describe(anchor).window_id and window_in_session(recovery.window_id),
        "Pass a separate worker tab ID in the invoking pane's Rex session"
      )
      save_worker_tab({ window_id = recovery.window_id })
    end
  else
    assert(
      recovery.window_id == false or (worker_tab and worker_tab.window_id == recovery.window_id),
      "There is no worker tab creation to recover"
    )
  end
end

local found, window_id = pcall(function()
  if args.tasks then
    return current_worker_tab()
  end
  local saved = handoff.read(worker_tab_path)
  return saved and window_in_session(saved.window_id)
end)
if found then
  watch_worker_tab(window_id)
else
  rex.log("warn", "Cannot look up the worker tab for title updates: " .. tostring(window_id))
end

local function open_worker_tab(id, label, options)
  local parent_window_id = assert(describe(anchor).window_id, "The coordinator must be in a tab")
  -- Reserve this creation before Rex can start the first worker.
  save_worker_tab({ opening_assignment_id = id })
  local tab = assert(rex.invoke("new_subtab", {
    label = "workers",
    pane_label = label,
    parent_window_id = parent_window_id,
    cwd = options.cwd,
    shell = options.shell,
    command = options.command,
    focus = false,
  }))
  local window_id = assert(tab.window_id, "Rex did not return a worker tab")
  save_worker_tab({ window_id = window_id })
  local block = assert(tab.block_ids[1], "Rex did not return a worker pane")
  if not tab.link_error then
    watch_worker_tab(window_id)
  end
  if tab.link_error or tab.placement_error or tab.title_sync_error then
    emit("worker_tab_warning", block, {
      window_id = window_id,
      link_error = tab.link_error,
      placement_error = tab.placement_error,
      title_sync_error = tab.title_sync_error,
    })
  end
  return block, window_id
end

local function reconcile_launch(worker, reason)
  if worker.session_id then
    reason = "OpenCode prompt was not sent for " .. worker.session_id .. ": " .. reason
  end
  reconcile(worker, reason)
end

local function dispatch(task)
  local role_id = task.role
  local assignment = task.assignment
  local path = assignment_dir(assignment.id)
  local checksum = handoff.run({ "/usr/bin/shasum", "-a", "256" }, {
    stdin = assert(rex.json.encode(task)),
  })
  local digest = assert(checksum:match("^%x+"), "Could not hash the assignment payload")
  local existing = handoff.worker(state, assignment.id)
  local launched_pane = args.launched_panes and args.launched_panes[assignment.id]
  local recovery_pane = args.recover_panes and args.recover_panes[assignment.id]
  if launched_pane ~= nil then
    assert(
      recovery_pane == nil
        and existing
        and (type(launched_pane) == "string" or launched_pane == false)
        and (existing.awaiting_pane or (existing.block_id and existing.block_id == launched_pane)),
      "Pass the new Rex pane ID (or false if Rex created no pane) for its reserved launch"
    )
  end
  if recovery_pane ~= nil then
    assert(
      type(recovery_pane) == "string"
        and existing
        and not existing.command
        and (not existing.block_id or existing.block_id == recovery_pane),
      "Recover a pane only for its saved OpenCode assignment"
    )
  end
  local registering = type(launched_pane) == "string" and not existing.block_id
  if existing then
    assert(existing.task_digest == digest, "Use a new assignment ID when the task changes")
    if not existing.block_id and launched_pane == nil and not recovery_pane then
      local reason = "No pane was recorded; check the worker tab and wait by assignment ID"
      if existing.awaiting_pane then
        reason = "Confirm which Rex pane was launched for this assignment with launched_panes"
      elseif not existing.command then
        reason = "OpenCode prompt was not sent; confirm the pane for "
          .. existing.session_id
          .. " and retry with recover_panes"
      end
      reconcile(existing, reason)
      return
    end
    if not registering and collect_report(existing) then
      return
    end
  end
  if launched_pane == false then
    verify_unique_launch_label(assignment.id)
  end

  local previous
  if not existing and task.previous_assignment_id then
    assert(task.previous_assignment_id ~= assignment.id, "Use a new assignment ID for a revision")
    previous = assert(
      handoff.worker(state, task.previous_assignment_id),
      "Previous assignment is not recorded for this mission"
    )
    assert(previous.block_id, "Previous assignment has no recorded pane")
    assert(previous.role == role_id, "Worker role has changed; use a new pane")
    assert(
      not task.session_id or task.session_id == previous.session_id,
      "OpenCode session does not match the saved worker"
    )
  end

  local worker = existing or previous
  local block = (worker and worker.block_id) or launched_pane or recovery_pane
  if not existing and task.block_id then
    assert(
      previous and task.block_id == block,
      "Pass previous_assignment_id to reuse a worker pane"
    )
  end
  local watching = block and pending[block]
  assert(
    not watching or watching.assignment_id == assignment.id,
    "Resolve the previous assignment before reusing its pane"
  )
  if existing and existing.command and existing.block_id then
    -- Retrying a command task watches the original pane, even if it has exited.
    pending[block] = watching or existing
    emit("worker", block)
    return
  end

  local role, opencode, session
  -- Register a command that has already started using its saved launch record.
  local cli = registering and existing.command or nil
  if not cli then
    role = assert(roles[role_id], "Unknown role: " .. tostring(role_id))
    verify_checkouts(task.checkouts)
    if previous then
      assert(same_checkouts(previous.checkouts, task.checkouts), "Worker checkouts have changed")
    end
    local harness = role.harness
    assert(
      role.command == nil or harness == "command",
      'Set harness = "command" to use a custom command for ' .. role_id
    )
    if harness == "command" then
      cli = {}
      append_arguments(cli, role.command, role_id .. ".command")
      assert(cli[1] and cli[1] ~= "", "Set command[1] to an executable for " .. role_id)
    elseif harness == "claude" then
      cli = claude_command(role, role_id)
    elseif harness == "opencode" then
      opencode = executable(os.getenv("WORKER_OPENCODE") or "opencode")
      session = (worker and worker.session_id) or task.session_id
    else
      error("Set harness to opencode, claude, or command for " .. role_id)
    end
    if cli then
      cli[1] = executable(cli[1])
      assert(not task.session_id, "Only an OpenCode role can attach to an OpenCode session")
    end
  end
  local directory = task.checkouts[1].path
  if worker then
    assert(same_command(worker.command, cli), "Worker command has changed; use a new pane")
  end
  local window_id
  if block then
    verify_pane_reports(block, assignment.id, registering)
    local recovering = recovery_pane and not existing.block_id
    local expected
    if recovering and worker.window_id ~= nil then
      expected = current_worker_tab()
      local opening = worker_tab and worker_tab.opening_assignment_id
      assert(not opening or opening == assignment.id, "Recover the mission's first worker tab")
    else
      expected = worker.window_id or describe(anchor).window_id
    end
    local process, pane_error
    process, window_id, pane_error = verify_pane(block, expected, registering and existing)
    if not window_id then
      reconcile_launch(worker, pane_error)
      return
    end
    if cli and process and process.cwd then
      local same = assert(rex.exec({ "test", directory, "-ef", process.cwd }))
      assert(same.ok, "Worker checkout directory changed: " .. process.cwd)
    end
    if recovering then
      verify_recovered_opencode(process, opencode, session)
      if not expected then
        assert(window_id ~= describe(anchor).window_id, "Recover the worker in a separate tab")
        save_worker_tab({ window_id = window_id })
        watch_worker_tab(window_id)
      end
    end
  else
    if worker_tab and worker_tab.opening_assignment_id then
      error(
        "Rex did not confirm the worker tab opened by "
          .. worker_tab.opening_assignment_id
          .. "; inspect the Rex session and pass recover_worker_tab"
      )
    end
    window_id = current_worker_tab()
  end

  assert(
    type(assignment.text) == "string" and assignment.text:find("%S"),
    "Pass a nonempty assignment prompt"
  )
  local prompt = prompt_for(assignment)
  local label = task.name .. " / " .. role_id:gsub("^%l", string.upper)
  if opencode then
    local info
    if session then
      info = opencode_api(opencode, "get", "/api/session/" .. session)
    else
      info = opencode_api(opencode, "post", "/api/session", {
        title = args.label .. " / " .. label,
        location = { directory = directory },
        agent = role.agent,
        model = role.model,
      })
    end
    session = assert(info.id)
    assert(info.location.directory == directory, "OpenCode directory changed for " .. session)
    local model = info.model
    assert(
      info.agent == role.agent
        and model.providerID == role.model.providerID
        and model.id == role.model.id
        and (role.model.variant == nil or model.variant == role.model.variant),
      "OpenCode agent or model does not match role " .. role_id .. " for " .. session
    )
  end

  if not existing then
    existing = {
      task = task.name,
      task_digest = digest,
      role = role_id,
      assignment_id = assignment.id,
      block_id = block,
      -- nil identifies older assignments that opened in the coordinator tab.
      window_id = window_id or false,
      awaiting_pane = not block and window_id and true or nil,
      checkouts = task.checkouts,
      session_id = session,
      command = cli,
    }
    -- A CLI with a prompt on its command line may report before Rex returns the pane.
    handoff.reserve_worker(path, existing)
  elseif launched_pane == false then
    existing.window_id = window_id or false
    existing.awaiting_pane = window_id and true or nil
    handoff.save(path .. "/worker.json", existing)
  end
  if not existing.block_id then
    if not block then
      local command = cli and { unpack(cli) } or { opencode, "--session", session }
      if cli then
        command[#command + 1] = prompt
      end
      local options = { cwd = directory, shell = "none", command = command }
      if window_id then
        if cli then
          -- Rex can fall back to HOME if the checkout vanishes after the preflight.
          options.command = {
            "/bin/sh",
            "-c",
            'cd -- "$1" && shift && exec "$@"',
            "thrall-worker",
            directory,
            unpack(command),
          }
        end
        wake("launch_worker", nil, {
          window_id = window_id,
          layout = rex.layout.block({
            flavor = "com.superlogical.terminal.shell",
            label = assignment.id,
            options = options,
          }),
        }, existing)
        return
      end
      block, window_id = open_worker_tab(assignment.id, label, options)
    end
    if opencode then
      local process, err =
        rex.block.call("com.superlogical.terminal", "process", { block_id = block })
      if not process or not process.child or process.last_exit then
        reconcile_launch(existing, err or ("Worker process is no longer running: " .. block))
        return
      end
    end
    existing.block_id = block
    existing.window_id = window_id
    existing.awaiting_pane = nil
    existing.submitted = cli and true
    handoff.save(path .. "/worker.json", existing)
    if registering then
      local _, err = rex.session.set_block_label({ block_id = block, label = label })
      if err then
        rex.log("warn", err)
      end
    end
  end
  if watching then
    existing.reported_blocks = watching.reported_blocks
    existing.report_only = watching.report_only
  end
  pending[assignment.id] = nil
  pending[block] = existing

  if registering and collect_report(existing) then
    return
  end
  if opencode then
    emit("worker", block)
    assignment.text = prompt
    local receipt =
      opencode_api(opencode, "post", "/api/session/" .. session .. "/prompt", assignment)
    assert(
      receipt and receipt.id == assignment.id,
      "Prompt acceptance is uncertain for " .. session
    )
    return
  end

  if previous then
    local target = {
      session_id = rex.session_id,
      block_id = block,
      event = { type = "paste", payload = { text = prompt } },
    }
    local result, err = rex.call("block.event", target)
    if result then
      target.event = {
        type = "key",
        payload = {
          key = "enter",
          mods = "",
          consumed_mods = "",
          text = "",
          unshifted_codepoint = 0,
          composing = false,
          action = "press",
        },
      }
      result, err = rex.call("block.event", target)
    end
    if not result then
      existing.submission_error = err
      return
    end
    existing.submitted = true
    handoff.save(path .. "/worker.json", existing)
  end
  emit("worker", block)
end

if args.tasks then
  local recoveries = args.recover_panes or {}
  if next(recoveries) then
    -- Bind a recovered tab before new tasks can open a replacement.
    for _, task in ipairs(args.tasks) do
      if recoveries[task.assignment.id] ~= nil then
        dispatch(task)
      end
    end
  end
  for _, task in ipairs(args.tasks) do
    if recoveries[task.assignment.id] == nil then
      dispatch(task)
    end
  end
end

-- A report can arrive before Rex returns a pane, or between two waits.
collect_reports()
for _, worker in pairs(pending) do
  if worker.block_id and not worker.report_only then
    snapshot(worker)
  end
end
if not next(pending) and not stopping then
  rex.stop()
end
