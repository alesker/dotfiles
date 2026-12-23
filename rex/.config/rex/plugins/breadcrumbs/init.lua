local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/init%.lua$")
local titles = dofile(root .. "/titles.lua")

local function inherited_cwd(target)
  local process = rex.block.call("com.superlogical.terminal", "process", target)
  if process then
    local cwd = (process.foreground and process.foreground.cwd)
      or (process.child and process.child.cwd)
    if cwd then
      return cwd
    end
  end
  local directory = rex.block.call("com.superlogical.terminal", "pwd", target)
  if directory and directory.pwd then
    local path = directory.pwd:match("^file://[^/]*(/.*)")
    if path then
      local decoded = path:gsub("%%(%x%x)", function(byte)
        return string.char(tonumber(byte, 16))
      end)
      return decoded
    end
    return directory.pwd:match("^/.*")
  end
end

local function place_after_parent(session, window_id, parent_id)
  local view, view_error = rex.session.view({ session_id = session })
  if not view then
    return view_error
  end
  for index, window in ipairs(view.windows) do
    if window.window_id == parent_id then
      local successor = view.windows[index + 1]
      if not successor or successor.window_id ~= window_id then
        local _, move_error = rex.session.move_window({
          session_id = session,
          window_id = window_id,
          before_window_id = successor and successor.window_id,
        })
        return move_error
      end
      return
    end
  end
  return "The parent tab is no longer in this Rex session"
end

local function tab_listener(session, label)
  local clients = assert(rex.session.list_clients({ session_id = session }))
  for _, client in ipairs(clients.clients) do
    if client.info and client.info.label == label and client.connection_state == "connected" then
      return client.client_id
    end
  end
end

local function launch_tab_listener(session, label)
  local server = assert(rex.call("server.status", {}))
  local endpoint
  for _, listener in ipairs(server.listeners) do
    if listener.transport == "unix" then
      endpoint = listener.endpoint
      break
    end
  end
  assert(endpoint, "No local Rex socket for the Breadcrumbs tab listener")
  -- The Mac app starts the server with a PATH that may not contain the Rex CLI.
  local process = assert(rex.exec({ "/bin/ps", "-ww", "-p", tostring(server.pid), "-o", "comm=" }))
  local binary = process.stdout:gsub("[\r\n]+$", "")
  assert(process.ok and binary:sub(1, 1) == "/", "Cannot find the running Rex server executable")
  -- The draft entry point used a different lock and state directory.
  assert(rex.exec.start({
    "/usr/bin/lockf",
    "-ks",
    "-t",
    "1",
    titles.state_dir .. "/" .. label .. ".lock",
    binary,
    "--autostart=false",
    "--server",
    endpoint,
    "do",
    "--session",
    session,
    "--fail-fast",
    root .. "/watch_tabs.lua",
  }, { detach = true, stdout = false, stderr = false }))
end

local function start_tab_listener(session)
  local label = titles.watcher_label(session)
  local client = tab_listener(session, label)
  if not client then
    launch_tab_listener(session, label)
    -- A launch may race another creation, or wait for the previous listener's lock.
    for _ = 1, 20 do
      local delay = assert(rex.exec({ "/bin/sleep", "0.1" }))
      assert(delay.ok, delay.stderr)
      client = tab_listener(session, label)
      if client then
        -- A newly registered listener schedules its own initial refresh.
        return client
      end
    end
    error("Breadcrumbs tab listener did not register")
  end

  return client
end

local function request_tab_listener(session, client, action, args)
  local response, err = rex.call("client.perform", {
    client_id = client,
    session_id = session,
    action = action,
    args = args,
    timeout_ms = 1000,
  })
  if not response and err:find("Unknown Breadcrumbs listener request", 1, true) then
    error("Restart this session's Breadcrumbs listener to load the tab title API", 0)
  end
  return assert(response, err).result
end

rex.action({
  name = "breadcrumbs_window_title",
  title = "Breadcrumbs: Tab title",
  description = "Read a linked tab's title or transfer control of its label.",
  args = {
    window_id = "string",
    max_length = "integer?",
    owner = "string?",
    keep_trail = "boolean?",
  },
  run = function(ctx, args)
    assert(not ctx.server, "Breadcrumbs needs a local Rex session")
    local session = ctx.session_id
    local limit = args.max_length
    assert(not limit or (limit >= 8 and limit <= 128), "Use a title length between 8 and 128")
    if args.owner then
      assert(args.owner == "external" or args.owner == "manual", "Use an external or manual owner")
      return request_tab_listener(
        session,
        start_tab_listener(session),
        titles.window_title_action,
        args
      )
    end
    local client = tab_listener(session, titles.watcher_label(session))
    if client then
      return request_tab_listener(session, client, titles.window_title_action, args)
    end
    local view = assert(rex.session.view({ session_id = session }))
    return { title = titles.resolve_title(args.window_id, view, limit) }
  end,
})

rex.action({
  name = "new_subtab",
  title = "New Sub-tab",
  description = "Open a child of the current tab. Set nested=false to open a sibling.",
  args = {
    label = "string?",
    pane_label = "string?",
    parent_window_id = "string?",
    nested = "boolean?",
    cwd = "string?",
    shell = "string?",
    command = "array?",
    focus = "boolean?",
  },
  run = function(ctx, args)
    assert(not ctx.server, "Breadcrumbs needs a local Rex session")
    local session = ctx.session_id
    local windows = assert(rex.session.view({ session_id = session })).windows
    local parent
    if args.parent_window_id then
      parent = assert(
        titles.find_window(windows, args.parent_window_id),
        "The parent tab must be in this Rex session"
      )
    else
      local block = assert(ctx.block_id, "Run New Sub-tab from a pane in the parent tab")
      local info = assert(rex.session.describe_block({ session_id = session, block_id = block }))
      parent = assert(
        titles.find_window(windows, info.block.window_id),
        "The invoking pane must be in a tab"
      )
    end

    local parent_record = titles.read(parent.window_id)
    if not args.parent_window_id and args.nested == false and parent_record then
      local sibling_parent = titles.find_window(windows, parent_record.parent_id)
      if sibling_parent then
        parent = sibling_parent
        parent_record = titles.read(parent.window_id)
      end
    end
    local cwd = args.cwd
    if not cwd then
      local block = assert(ctx.block_id, "Run New Sub-tab from a pane or pass cwd")
      cwd = inherited_cwd({ session_id = session, block_id = block })
    end
    local directory = assert(rex.exec({ "mkdir", "-p", "-m", "700", titles.state_dir }))
    assert(directory.ok, directory.stderr)
    local parent_trail = titles.parent_trail(session, parent, nil, parent_record)
      or { parent.label }
    local indentation = parent_record and (parent_record.indentation + 2) or 0
    local command_name
    if args.label == nil then
      command_name = titles.command_name(args.command) or titles.shell_name(args.shell)
    end
    local suffix = args.label or command_name
    local label = titles.label(parent_trail, suffix, indentation, titles.write_tag(0))
    local created = assert(rex.session.new_window({
      session_id = session,
      window_label = label,
      focus = false,
      layout = rex.layout.block({
        flavor = "com.superlogical.terminal.shell",
        label = args.pane_label,
        options = {
          cwd = cwd,
          shell = args.shell,
          command = args.command,
        },
      }),
    }))
    -- Store the parent and suffix together before making the child active.
    local linked, link_error = pcall(titles.save, session, created.window_id, {
      parent_id = parent.window_id,
      parent_trail = parent_trail,
      suffix = args.label,
      command_name = command_name,
      command_block_id = command_name and created.block_ids[1],
      indentation = indentation,
      generation = 0,
      label = label,
      trail = titles.extend_trail(parent_trail, suffix),
    })
    if not linked then
      created.link_error = link_error
    end
    -- Once a tab exists, report failures alongside its IDs so callers can still use it.
    created.placement_error = place_after_parent(session, created.window_id, parent.window_id)
    if args.focus ~= false and not created.link_error and not created.placement_error then
      local _, focus_error =
        rex.session.focus_window({ session_id = session, window_id = created.window_id })
      created.focus_error = focus_error
      -- Select the tab in the app that ran the shortcut or palette action.
      if ctx.client_id and (ctx.origin == "key" or ctx.origin == "palette") then
        rex.client.queue("session.select", { session_id = session, window_id = created.window_id })
      end
    end
    if linked then
      local started, sync_error = pcall(function()
        -- The creation event may have arrived before its title record was saved.
        request_tab_listener(session, start_tab_listener(session), titles.refresh_action)
      end)
      if not started then
        created.title_sync_error = sync_error
      end
    end
    return created
  end,
})
