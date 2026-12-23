local state_home = os.getenv("XDG_STATE_HOME")
if not state_home or state_home == "" then
  state_home = os.getenv("HOME") .. "/.local/state"
end

local M = {
  state_dir = state_home .. "/rex/breadcrumbs",
  refresh_action = "breadcrumbs.refresh_titles",
  window_title_action = "breadcrumbs.window_title",
}

function M.find_window(windows, id)
  for _, window in ipairs(windows or {}) do
    if window.window_id == id then
      return window
    end
  end
end

-- Rex trims leading spaces. A zero-width space keeps the indentation.
local indentation_marker = "\226\128\139"
local tag_start = "\226\129\163"
local tag_one = "\226\129\160"
local tab_prefix = "↳ "
local suffix_separator = " · "
local breadcrumb_separator = " › "
local ellipsis = "…"
local omitted_breadcrumbs = ellipsis .. breadcrumb_separator

-- Match the trailing Unicode whitespace Rex removes when it stores a label.
local trailing_whitespace = {
  "%s+$",
  "\194[\133\160]$",
  "\225\154\128$",
  "\226\128[\128-\138\168\169\175]$",
  "\226\129\159$",
  "\227\128\128$",
}

local function trim_label(label)
  local before
  repeat
    before = label
    for _, pattern in ipairs(trailing_whitespace) do
      label = label:gsub(pattern, "")
    end
  until label == before
  return label
end

local function shorten(text, limit)
  local length = 0
  for index in text:gmatch("()[^\128-\191]") do
    if length == limit then
      return text:sub(1, index - 1)
    end
    length = length + 1
  end
  return text
end

local function length(text)
  local _, count = text:gsub("[^\128-\191]", "")
  return count
end

local function fit_trail(trail, limit)
  local full = table.concat(trail, breadcrumb_separator)
  if length(full) <= limit then
    return full
  end

  local nearest = trail[#trail]
  local used = length(nearest)
  if used > limit then
    local marker = limit > 1 and ellipsis or ""
    local skip = used - limit + length(marker)
    for index in nearest:gmatch("()[^\128-\191]") do
      if skip == 0 then
        return marker .. nearest:sub(index)
      end
      skip = skip - 1
    end
  end

  local budget = limit - length(omitted_breadcrumbs)
  if used > budget then
    return used < limit and ellipsis .. nearest or nearest
  end
  local first = #trail
  local separator_length = length(breadcrumb_separator)
  while first > 2 do
    used = used + separator_length + length(trail[first - 1])
    if used > budget then
      break
    end
    first = first - 1
  end
  return omitted_breadcrumbs .. table.concat(trail, breadcrumb_separator, first)
end

-- Rex doesn't identify the writer of a rename event. An invisible tag lets a
-- generated write and a manual rename to the same visible title remain distinct.
function M.write_tag(generation)
  local bits = {}
  repeat
    bits[#bits + 1] = generation % 2 == 0 and indentation_marker or tag_one
    generation = math.floor(generation / 2)
  until generation == 0
  return tag_start .. table.concat(bits)
end

function M.split_label(label)
  local title, tag, bits = label:match("^(.*)(" .. tag_start .. "(.+))$")
  if bits and #bits <= 3 * 53 and bits:gsub(indentation_marker, ""):gsub(tag_one, "") == "" then
    return title, tag
  end
  return label, ""
end

function M.label(parent_trail, suffix, indentation, tag, max_length)
  local limit = (max_length or 128) - length(tag)
  local prefix = tab_prefix
  if indentation > 0 then
    -- Leave room for the arrow, separator, and at least one character on each side.
    prefix = indentation_marker .. string.rep(" ", math.min(indentation, limit - 8)) .. prefix
  end
  local available = limit - length(prefix)
  local ending = shorten(trim_label(suffix_separator .. suffix), available - 1)
  local parent = fit_trail(parent_trail, available - length(ending))
  return trim_label(prefix .. parent .. ending) .. tag
end

local function clean_name(name)
  local cleaned = name:gsub("%c", " "):gsub("\194[\128-\159]", " "):match("^%s*(.-)%s*$")
  if cleaned ~= "" then
    return cleaned
  end
end

local function basename(path)
  local name = path and path:match("[^/\\]+$")
  return name and clean_name(name)
end

function M.program_name(foreground)
  -- On macOS Rex can report the login wrapper instead of the program it ran.
  if foreground and foreground.path ~= "/usr/bin/login" then
    return basename(foreground.script)
      or basename(foreground.argv0 and foreground.argv0:gsub("^%-", ""))
      or clean_name(foreground.name)
  end
end

local function foreground_name(session, block, names)
  if not block then
    return
  end
  if names and names[block] ~= nil then
    return names[block]
  end
  local process = rex.block.call("com.superlogical.terminal", "process", {
    session_id = session,
    block_id = block,
  })
  local name = M.program_name(process and process.foreground)
  if names then
    names[block] = name or false
  end
  return name
end

function M.default_label(window_id)
  return "Window " .. window_id:sub(-8)
end

function M.extend_trail(parent_trail, suffix)
  local trail = {}
  for index, name in ipairs(parent_trail) do
    trail[index] = name
  end
  trail[#trail + 1] = trim_label(suffix)
  return trail
end

function M.same_trail(first, second)
  if first == second then
    return true
  end
  if not first or not second or #first ~= #second then
    return false
  end
  for index, name in ipairs(first) do
    if name ~= second[index] then
      return false
    end
  end
  return true
end

function M.saved_trail(record, label)
  if record then
    -- Pinning a title by its visible text keeps its existing ancestry.
    local pinned = record.manual_label == label
    if label == record.label or (pinned and label == M.split_label(record.label)) then
      return record.trail
    elseif
      label == record.pending_label
      or (pinned and record.pending_label and label == M.split_label(record.pending_label))
    then
      return record.pending_trail
    end
  end
end

function M.parent_trail(session, window, names, record)
  if record and record.title_released then
    return record.trail
  end
  local saved = M.saved_trail(record, window.label)
  if saved then
    return saved
  end
  local label = M.split_label(window.label)
  if label == M.default_label(window.window_id) then
    local name = foreground_name(session, window.focused_block_id, names)
    return name and { name }
  end
  return { label }
end

function M.command_name(command)
  return basename(command and command[1])
end

function M.shell_name(shell)
  return basename(shell ~= "none" and shell) or basename(os.getenv("SHELL")) or "zsh"
end

function M.program_suffix(session, window, names, command_name)
  return foreground_name(session, window.focused_block_id, names) or command_name or M.shell_name()
end

function M.suffix(session, window, record, names)
  local command_name = record.command_block_id
    and record.command_block_id == window.focused_block_id
    and record.command_name
  return record.suffix or M.program_suffix(session, window, names, command_name)
end

local function current_parent_trail(view, record, observed_trails)
  local last_trail = observed_trails and observed_trails[record.parent_id] or record.parent_trail
  local parent = M.find_window(view.windows, record.parent_id)
  if parent then
    local parent_record = M.read(parent.window_id)
    local generated = parent_record
      and not parent_record.manual_label
      and M.saved_trail(parent_record, parent.label)
    if generated or (parent_record and parent_record.title_released) then
      return M.extend_trail(
        current_parent_trail(view, parent_record, observed_trails),
        M.suffix(view.session_id, parent, parent_record)
      )
    end
    return M.parent_trail(view.session_id, parent, nil, parent_record) or last_trail
  end
  return last_trail
end

-- Return the generated title of a linked tab, independently of its displayed label.
-- An optional length limit leaves room for callers to add their own text.
function M.title(window_id, max_length)
  local result, err =
    rex.invoke("breadcrumbs_window_title", { window_id = window_id, max_length = max_length })
  return result and result.title, err
end

function M.resolve_title(window_id, view, max_length, observed_trails)
  local window = M.find_window(view.windows, window_id)
  local record = window and M.read(window_id)
  if record then
    return M.label(
      current_parent_trail(view, record, observed_trails),
      M.suffix(view.session_id, window, record),
      record.indentation,
      "",
      max_length
    )
  end
end

local function record_path(window_id)
  return M.state_dir .. "/" .. window_id:gsub("^window:", "") .. ".json"
end

function M.read(window_id)
  local file, err = io.open(record_path(window_id), "rb")
  if not file then
    -- Rex's Lua runtime does not distinguish open errors by numeric code.
    if err:lower():match(": no such file or directory$") then
      return
    end
    error(err, 0)
  end
  local content = assert(file:read("*a"))
  assert(file:close())
  return assert(rex.json.decode(content))
end

function M.save(session, window_id, record)
  local path = record_path(window_id)
  local temp = path .. "." .. session:gsub("^session:", "") .. ".tmp"
  local content = assert(rex.json.encode(record))
  local file = assert(io.open(temp, "wb"))
  local written, write_error = file:write(content)
  local closed, close_error = file:close()
  assert(written, write_error)
  assert(closed, close_error)
  assert(os.rename(temp, path))
end

function M.watcher_label(session)
  return "breadcrumbs-" .. session:gsub("^session:", "")
end

return M
