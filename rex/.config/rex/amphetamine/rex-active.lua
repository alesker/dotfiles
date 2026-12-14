local terminal = "com.superlogical.terminal"

local function pane_is_active(session_id, block_id)
  local status, err = rex.block.call(terminal, "program_status", {
    session_id = session_id,
    block_id = block_id,
  })
  if not status then
    rex.log("warn", err)
    return false
  end
  for _, record in ipairs(status.records) do
    if record.state == "working" or record.state == "blocked" then
      return true
    end
  end
  return false
end

local server = assert(rex.call("server.status", {}))
local host_id = assert(server.host_id, "Cannot identify the local Rex host")
-- The polling script starts outside Rex and needs access to every session.
local attached = assert(rex.call("session.attach_all", { event_scope = "session" }))
for _, session in ipairs(attached.sessions or {}) do
  local result, err = rex.session.list_blocks({ session_id = session.session_id })
  if result then
    for _, block in ipairs(result.blocks or {}) do
      if
        block.creator_name == terminal
        and block.host_id == host_id
        and pane_is_active(session.session_id, block.block_id)
      then
        print("on")
        return
      end
    end
  else
    rex.log("warn", err)
  end
end

print("off")
