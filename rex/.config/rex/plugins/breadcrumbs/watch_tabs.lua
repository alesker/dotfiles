-- Started under the session's listener lock by init.lua.
local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/watch_tabs%.lua$")
local titles = dofile(root .. "/titles.lua")
local session = assert(rex.session_id, "Run the Breadcrumbs tab listener in a Rex session")
local expected_labels = {}
local recovered_labels = {}
local observed_trails = {}
local released_labels = {}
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

local function tab_index(order, tab)
  for index, window in ipairs(order) do
    if window == tab then
      return index
    end
  end
  error("Missing Rex tab in the current order: " .. tab.window_id)
end

local function same_tab_order(first, second)
  if #first ~= #second then
    return false
  end
  for index, window in ipairs(first) do
    if window.window_id ~= second[index].window_id then
      return false
    end
  end
  return true
end

local function move_subtab(current, position, before)
  -- A native move may have landed during title refresh or an earlier correction.
  -- Its view-change event will start a fresh pass.
  local live = assert(rex.session.view({ session_id = session })).windows or {}
  if not same_tab_order(current, live) then
    return false
  end
  local window, successor = current[position], current[before]
  local moved, err = rex.session.move_window({
    session_id = session,
    window_id = window.window_id,
    before_window_id = successor and successor.window_id,
  })
  if not moved then
    rex.log("warn", "Cannot group Breadcrumbs sub-tab " .. window.window_id .. ": " .. err)
    return false
  end
  table.remove(current, position)
  if position < before then
    before = before - 1
  end
  table.insert(current, before, window)
  return true
end

local function group_subtabs(current, windows, records)
  local roots, children = {}, {}
  for _, window in ipairs(current) do
    local record = records[window.window_id]
    if record == unreadable_record then
      -- Its unknown parent could change the order of the other tabs.
      return
    end
    local parent_id = record and record.parent_id
    if parent_id and windows[parent_id] then
      local siblings = children[parent_id] or {}
      siblings[#siblings + 1] = window
      children[parent_id] = siblings
    else
      roots[#roots + 1] = window
    end
  end

  local desired, root_for = {}, {}
  local function append_group(tabs, root)
    for _, window in ipairs(tabs) do
      desired[#desired + 1] = window
      root_for[window] = root
      local subtabs = children[window.window_id]
      if subtabs then
        append_group(subtabs, root or window)
      end
    end
  end
  append_group(roots)
  if same_tab_order(current, desired) then
    return
  end

  -- Move sub-tabs past their root from right to left so siblings keep their order.
  for position = #current, 1, -1 do
    local root = root_for[current[position]]
    if root then
      local root_position = tab_index(current, root)
      if position < root_position and not move_subtab(current, position, root_position + 1) then
        return
      end
    end
  end

  -- Each sub-tab now follows its root. Fill each group from left to right.
  for position, window in ipairs(desired) do
    if current[position] ~= window then
      local from = tab_index(current, window)
      if not move_subtab(current, from, position) then
        return
      end
    end
  end
end

local function refresh_tabs()
  local ordered_windows = assert(rex.session.view({ session_id = session })).windows or {}
  local windows, records, process_names = {}, {}, {}
  local referenced_parents = {}
  focused_windows, automatic_windows = {}, {}
  for _, window in ipairs(ordered_windows) do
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
    if not record.title_released and (expected_labels[id] or not owned) then
      return record
    end
    if record.pending_label and (not recovery or record.pending_label ~= recovery.label) then
      -- Its echo can arrive after this refresh settles the on-disk reservation.
      recovery = { label = record.pending_label, trail = record.pending_trail }
      recovered_labels[id] = recovery
    end

    local label = not record.title_released and record.manual_label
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
      local suffix = titles.suffix(session, window, record, process_names)
      trail = titles.extend_trail(parent_trail, suffix)
      if record.title_released then
        -- Descendants still inherit the breadcrumb trail.
        if changed_parent or not titles.same_trail(record.trail, trail) then
          record.trail = trail
          titles.save(session, id, record)
        end
        observed_trails[id] = trail
        return record
      end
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

  for _, window in ipairs(ordered_windows) do
    refresh(window)
  end
  group_subtabs(ordered_windows, windows, records)
  for id in pairs(observed_trails) do
    if not windows[id] and not referenced_parents[id] then
      observed_trails[id] = nil
    end
  end
  for id in pairs(released_labels) do
    if not windows[id] and not referenced_parents[id] then
      released_labels[id] = nil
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
    refresh_tabs()
  end)
end

local function window_title(args)
  local window_id = args.window_id
  local view = assert(rex.session.view({ session_id = session }))
  if not args.owner then
    return { title = titles.resolve_title(window_id, view, args.max_length, observed_trails) }
  end
  local window = titles.find_window(view.windows, window_id)
  if not window and args.owner == "manual" then
    -- The owner may acknowledge a manual rename just after the tab closes.
    local label = released_labels[window_id]
    if not label then
      return {}
    end
    window = { window_id = window_id, label = label }
  end
  assert(window, "Tab is no longer in this Rex session")
  local record = read_record(window_id)
  assert(record and record ~= unreadable_record, "Tab is not linked by Breadcrumbs: " .. window_id)
  if args.owner == "manual" then
    if record.title_released then
      record.title_released = nil
      record.manual_label = window.label
      record.trail = (args.keep_trail and record.trail) or titles.saved_trail(record, window.label)
      record.label = window.label
      titles.save(session, window_id, record)
      released_labels[window_id] = nil
      observed_trails[window_id] = titles.parent_trail(session, window, nil, record)
      schedule_refresh()
    end
    return {}
  end
  assert(args.owner == "external", "Use an external or manual owner")
  if record.title_released then
    return { label = record.label }
  end
  local trail = titles.saved_trail(record, window.label)
  local recovery = recovered_labels[window_id]
  trail = trail or (recovery and window.label == recovery.label and recovery.trail)
  if record.manual_label or not trail then
    return {}
  end
  record.title_released = true
  record.label = window.label
  record.trail = trail
  record.pending_label, record.pending_trail = nil, nil
  titles.save(session, window_id, record)
  schedule_refresh()
  return { label = record.label }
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
  if record and record.title_released then
    released_labels[id] = event.label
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
  if event.session_id == session and event.action == titles.refresh_action then
    schedule_refresh()
    reply.result = {}
  elseif event.session_id == session and event.action == titles.window_title_action then
    local ok, result = pcall(window_title, event.args)
    if ok then
      reply.result = result
    else
      reply.error = { code = "refused", message = tostring(result) }
    end
  else
    reply.error = { code = "refused", message = "Unknown Breadcrumbs listener request" }
  end
  rex.call("client.reply", reply)
end)

assert(rex.call("client.set_label", { label = titles.watcher_label(session) }))
schedule_refresh()
