local M = {
  report_action = "thrall.report",
  finish_action = "thrall.finish",
}

function M.state_dir(label)
  assert(
    type(label) == "string" and #label <= 64 and label:match("^[a-z0-9][a-z0-9-]*$"),
    "Use a mission label of up to 64 lowercase letters, digits, or hyphens, starting with a letter or digit"
  )
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then
    state = os.getenv("HOME") .. "/.local/state"
  end
  return state .. "/rex/thrall/" .. label
end

function M.assignment_dir(state, id)
  assert(type(id) == "string" and #id == 36 and id:match("^msg_%x+$"), "Invalid assignment ID")
  return state .. "/" .. id
end

function M.run(argv, opts)
  local result = assert(rex.exec(argv, opts))
  assert(result.ok, result.stderr ~= "" and result.stderr or argv[1] .. " failed")
  return result.stdout
end

function M.read(path)
  local file = io.open(path, "rb")
  if not file then
    local exists = assert(rex.exec({ "test", "-e", path }))
    if exists.code == 1 then
      return nil
    end
    -- A report can be published between the first open and the existence check.
    file = assert(io.open(path, "rb"))
  end
  local content = assert(file:read("*a"))
  assert(file:close())
  return assert(rex.json.decode(content))
end

function M.worker(state, id)
  local worker = M.read(M.assignment_dir(state, id) .. "/worker.json")
  assert(
    not worker or worker.assignment_id == id,
    "Assignment ID differs from the original: " .. id
  )
  return worker
end

function M.reserve_worker(directory, worker)
  -- Publish a complete record without replacing a reservation from another call.
  M.run({
    "sh",
    "-c",
    [[
      mkdir -p -m 700 "$1" || exit
      temp=$(mktemp "$1/worker.XXXXXX") || exit
      trap 'rm -f -- "$temp"' EXIT
      cat > "$temp" && ln "$temp" "$1/worker.json"
    ]],
    "sh",
    directory,
  }, { stdin = assert(rex.json.encode(worker)) })
end

function M.save(path, value)
  local content = assert(rex.json.encode(value))
  local temp = path .. ".tmp"
  local file = assert(io.open(temp, "wb"))
  local ok, err = file:write(content)
  local closed, close_err = file:close()
  assert(ok, err)
  assert(closed, close_err)
  assert(os.rename(temp, path))
end

function M.receiver(label)
  local result = assert(rex.call("session.list_clients", { session_id = rex.session_id }))
  local id
  for _, client in ipairs(result.clients) do
    if client.info.label == label and client.connection_state == "connected" then
      assert(not id, "More than one Rex client has the mission label " .. label)
      id = client.client_id
    end
  end
  return id
end

function M.request(client, action, args)
  local response = assert(rex.call("client.perform", {
    client_id = client,
    block_id = rex.block_id,
    action = action,
    args = args,
    timeout_ms = 5000,
  }))
  return response.result
end

return M
