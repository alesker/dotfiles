local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/report%.lua$")
local handoff = dofile(root .. "/handoff.lua")
local args = rex.args
local client = assert(
  handoff.receiver(args.label),
  "Mission receiver unavailable. Tell the coordinator, then retry the same report when it reconnects."
)
local receipt = handoff.request(client, handoff.report_action, {
  assignment_id = args.assignment_id,
  status = args.status,
  text = args.text,
})
assert(
  receipt and receipt.assignment_id == args.assignment_id,
  "Report receipt is uncertain; retry the same report"
)
print(assert(rex.json.encode(receipt)))
