-- Started under the mission's receiver lock by coordinate.lua.
local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/receive%.lua$")
local handoff = dofile(root .. "/handoff.lua")
local label = rex.args.label
local state = handoff.state_dir(label)
local master = assert(rex.block_id, "Run the receiver against the original coordinator pane")
local owner = handoff.read(state .. "/master.json")
if owner then
  assert(owner.block_id == master, "This mission belongs to another Rex pane")
else
  handoff.save(state .. "/master.json", { block_id = master })
end

local function save_report(args)
  assert(type(args) == "table", "Pass a report")
  local issued = handoff.worker(state, args.assignment_id)
  assert(issued, "Unknown assignment for " .. label)
  local status, text = args.status, args.text
  assert(
    status == "completed" or status == "blocked" or status == "failed",
    "Report status must be completed, blocked, or failed"
  )
  assert(type(text) == "string" and text:find("%S"), "Pass a nonempty report")

  local path = handoff.assignment_dir(state, issued.assignment_id) .. "/report.json"
  local saved = handoff.read(path)
  if saved then
    assert(
      saved.status == status and saved.text == text,
      "This assignment already has a different report"
    )
  else
    handoff.save(path, { assignment_id = args.assignment_id, status = status, text = text })
  end
  return { assignment_id = args.assignment_id, duplicate = saved ~= nil }
end

local function perform(event)
  assert(event.block_id == master, "Use the original coordinator pane")
  if event.action == handoff.report_action then
    return save_report(event.args)
  end
  assert(event.action == handoff.finish_action, "Unknown Thrall action")
  return { stopped = true }
end

rex.on("client_perform_requested", function(_, event)
  local ok, result = pcall(perform, event)
  local reply = { call_id = event.call_id }
  if ok then
    reply.result = result
  else
    reply.error = { code = "refused", message = result }
  end
  -- The sender may already have timed out. The saved report is still available.
  local acknowledged = rex.call("client.reply", reply)
  if acknowledged and ok and event.action == handoff.finish_action then
    rex.stop()
  end
end)

rex.on("block_closed", function(_, event)
  if event.block_id == master then
    rex.stop()
  end
end)

assert(not handoff.receiver(label), "Rex client label is already in use: " .. label)
assert(rex.call("client.set_label", { label = label }))
