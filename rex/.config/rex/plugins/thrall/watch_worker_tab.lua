local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/watch_worker_tab%.lua$")
local breadcrumbs = dofile(root .. "/../breadcrumbs/titles.lua")
local handoff = dofile(root .. "/handoff.lua")
local window_id = rex.args.window_id
local state_path = rex.args.state_path
local label_state = handoff.read(state_path) or {}
local ownership =
  assert(rex.invoke("breadcrumbs_window_title", { window_id = window_id, owner = "external" }))
if not ownership.label then
  return
end
label_state.label = label_state.label or ownership.label

-- Rex doesn't report the writer. A manual rename to the same visible text is
-- still distinct from a generated label.
local title_marker = "\226\129\164"
local expected_labels = {}
local manual_label, previous_label

local function same_visible_label(manual, generated)
  return generated and manual .. title_marker == generated
end

local function pin_title(label)
  local keep_trail = same_visible_label(label, label_state.label)
    or same_visible_label(label, label_state.pending_label)
    or same_visible_label(label, previous_label)
  assert(rex.invoke("breadcrumbs_window_title", {
    window_id = window_id,
    owner = "manual",
    keep_trail = keep_trail,
  }))
end

local function refresh()
  local view = assert(rex.session.view({}))
  local window = breadcrumbs.find_window(view.windows, window_id)
  if not window then
    return
  end
  local current = window.label
  local owned = current == label_state.label or current == label_state.pending_label
  if manual_label or not owned then
    -- If our last write raced a manual rename, restore the user's label first.
    if manual_label and owned and current ~= manual_label then
      assert(rex.session.set_window_label({ window_id = window_id, label = manual_label }))
      current = manual_label
    end
    pin_title(current)
    rex.stop()
    return
  end

  local tiled = (window.layers or {})[1]
  local count = tiled and tiled.kind == "tiled" and #(tiled.blocks or {}) or 0
  local suffix = (" [%d]"):format(count)
  local title, err = breadcrumbs.title(window_id, 128 - #suffix - 1)
  assert(title, err or ("Cannot read Breadcrumbs title for " .. window_id))
  local label = title .. suffix .. title_marker
  if label ~= current then
    -- If the listener stops during a rename, either exact label can be ours.
    previous_label = current
    label_state.label = current
    label_state.pending_label = label
    handoff.save(state_path, label_state)
    assert(rex.session.set_window_label({ window_id = window_id, label = label }))
    expected_labels[label] = true
  end
  if label_state.pending_label then
    label_state.label, label_state.pending_label = label, nil
    handoff.save(state_path, label_state)
  end
  return true
end

local scheduled = false
local function schedule_refresh()
  if not scheduled then
    scheduled = true
    rex.after(0.05, function()
      scheduled = false
      refresh()
    end)
  end
end

rex.on("session_view_changed", schedule_refresh)
rex.on("terminal.process_changed", schedule_refresh)
-- A peer listener can hand back a manual title without changing the Rex label.
rex.on("client_disconnected", schedule_refresh)
rex.on("window_label_changed", function(_, event)
  if event.window_id ~= window_id then
    return
  end
  if expected_labels[event.label] or event.label == label_state.label then
    expected_labels[event.label] = nil
    return
  end
  -- A Breadcrumbs rename queued before handoff may still arrive.
  local _, breadcrumb_tag = breadcrumbs.split_label(event.label)
  if breadcrumb_tag == "" then
    manual_label = event.label
    schedule_refresh()
  end
end)
rex.on("window_closed", function(_, event)
  if event.window_id == window_id then
    if manual_label then
      pin_title(manual_label)
    end
    rex.stop()
  end
end)

if not refresh() then
  rex.stop()
end
assert(rex.call("client.set_label", { label = rex.args.client_label }))
