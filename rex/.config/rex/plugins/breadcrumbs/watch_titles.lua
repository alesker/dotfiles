-- Started under the session's title-listener lock by init.lua.
local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/watch_titles%.lua$")
local titles = dofile(root .. "/titles.lua")
local session = assert(rex.session_id, "Run the Breadcrumbs title listener in a Rex session")
local expected_labels = {}
local recovered_labels = {}
local observed_trails = {}
local focused_windows = {}
local automatic_windows = {}
local unreadable_record = {}

local function read_record(id)
  local ok, record = pcall(titles.read, id)
  if ok then
    return record
  end
  rex.log("warn", "Cannot read Breadcrumbs state for " .. id .. ": " .. tostring(record))
  automatic_windows[id] = nil
  return unreadable_record
end

local function refresh_titles()
  local view = assert(rex.session.view({ session_id = session }))
  local windows, records, process_names = {}, {}, {}
  local referenced_parents = {}
  focused_windows, automatic_windows = {}, {}
  for _, window in ipairs(view.windows) do
    local id = window.window_id
    windows[id] = window
    if window.focused_block_id then
      focused_windows[window.focused_block_id] = id
    end
    automatic_windows[id] = titles.split_label(window.label) == titles.default_label(id)
  end

  local function refresh(window)
    local id = window.window_id
    if records[id] ~= nil then
      return records[id]
    end
    local record = read_record(id)
    records[id] = record or false
    if not record or record == unreadable_record then
      return record
    end
    referenced_parents[record.parent_id] = true
    local recovery = recovered_labels[id]
    local owned = window.label == record.label
      or window.label == record.pending_label
      or (recovery and window.label == recovery.label)
    if expected_labels[id] or not owned then
      return record
    end
    if record.pending_label and (not recovery or record.pending_label ~= recovery.label) then
      -- Its echo can arrive after this refresh settles the on-disk reservation.
      recovery = { label = record.pending_label, trail = record.pending_trail }
      recovered_labels[id] = recovery
    end

    local label = record.manual_label
    local trail = label and titles.saved_trail(record, label)
    local changed_parent
    if not label then
      local parent = windows[record.parent_id]
      local parent_trail = observed_trails[record.parent_id] or record.parent_trail
      if parent then
        local parent_record = refresh(parent)
        if parent_record ~= unreadable_record then
          parent_trail = titles.parent_trail(session, parent, process_names, parent_record)
            or parent_trail
          observed_trails[record.parent_id] = parent_trail
        end
      end
      if not parent_trail then
        return record
      end
      changed_parent = not titles.same_trail(record.parent_trail, parent_trail)
      record.parent_trail = parent_trail
      local command_name = record.command_block_id
        and record.command_block_id == window.focused_block_id
        and record.command_name
      local suffix = record.suffix
        or titles.program_suffix(session, window, process_names, command_name)
      trail = titles.extend_trail(parent_trail, suffix)
      local _, current_tag = titles.split_label(window.label)
      label = titles.label(parent_trail, suffix, record.indentation, current_tag)
      if label ~= window.label then
        record.generation = (record.generation or 0) + 1
        label = titles.label(
          parent_trail,
          suffix,
          record.indentation,
          titles.write_tag(record.generation)
        )
      end
    end
    if label ~= window.label then
      -- Either label is ours if the listener stops during the rename.
      record.trail = titles.saved_trail(record, window.label)
        or (recovery and window.label == recovery.label and recovery.trail)
        or nil
      record.label = window.label
      record.pending_label = label
      record.pending_trail = trail
      titles.save(session, id, record)
      local renamed, err = rex.session.set_window_label({
        session_id = session,
        window_id = id,
        label = label,
      })
      if not renamed then
        rex.log("warn", err)
        return record
      end
      expected_labels[id] = label
      window.label = label
    end
    local settled = window.label == record.pending_label
    if
      settled
      or changed_parent
      or record.label ~= window.label
      or not titles.same_trail(record.trail, trail)
    then
      record.label = window.label
      record.trail = trail
      if settled then
        record.pending_label = nil
        record.pending_trail = nil
      end
      titles.save(session, id, record)
    end
    -- Truncation can hide a breadcrumb change and Rex won't send a rename event.
    if trail then
      observed_trails[id] = trail
    end
    if recovery and recovery.observed then
      recovered_labels[id] = nil
    end
    return record
  end

  for _, window in ipairs(view.windows) do
    refresh(window)
  end
  for id in pairs(observed_trails) do
    if not windows[id] and not referenced_parents[id] then
      observed_trails[id] = nil
    end
  end
end

local scheduled = false
local function schedule_refresh()
  if scheduled then
    return
  end
  scheduled = true
  rex.after(0.05, function()
    scheduled = false
    refresh_titles()
  end)
end

rex.on("session_view_changed", schedule_refresh)
rex.on("terminal.process_changed", function(ctx, event)
  local id = focused_windows[ctx.block_id]
  if not id then
    return
  end
  if automatic_windows[id] then
    local name = titles.program_name(event.foreground)
    if name then
      observed_trails[id] = { name }
    end
  end
  schedule_refresh()
end)
rex.on("window_label_changed", function(_, event)
  local id = event.window_id
  local expected = expected_labels[id] == event.label
  local recovery = recovered_labels[id]
  local recovered = recovery and recovery.label == event.label
  if expected then
    expected_labels[id] = nil
  end
  if recovered then
    recovery.observed = true
  end
  local record = read_record(id)
  if record == unreadable_record then
    return
  end
  local generated = expected or recovered or (record and record.pending_label == event.label)
  if record and not generated then
    -- A rename can land after the refresh's snapshot but before its write.
    record.manual_label = event.label
    titles.save(session, id, record)
  end
  local manual_label = record and record.manual_label
  local parent_trail = (not manual_label and recovered and recovery.trail)
    or titles.parent_trail(session, {
      window_id = id,
      label = manual_label or event.label,
    }, nil, record)
  automatic_windows[id] = parent_trail == nil
  if parent_trail then
    observed_trails[id] = parent_trail
  end
  schedule_refresh()
end)
rex.on("window_closed", function(_, event)
  expected_labels[event.window_id] = nil
  recovered_labels[event.window_id] = nil
  automatic_windows[event.window_id] = nil
end)
rex.on("client_perform_requested", function(_, event)
  local reply = { call_id = event.call_id }
  if event.action == titles.refresh_action and event.session_id == session then
    schedule_refresh()
    reply.result = {}
  else
    reply.error = { code = "refused", message = "Unknown Breadcrumbs title request" }
  end
  rex.call("client.reply", reply)
end)

assert(rex.call("client.set_label", { label = titles.watcher_label(session) }))
schedule_refresh()
