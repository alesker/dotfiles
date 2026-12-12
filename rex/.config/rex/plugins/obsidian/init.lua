local picker_limit = 2000
local ascii_controls = "[%z\1-\31\127]"
local c1_controls = "\194[\128-\159]"

local function has_controls(text)
  return text:find(ascii_controls) or text:find(c1_controls)
end

local function escape_control(control)
  -- The last byte is also the code point for the UTF-8 C1 range.
  return ("\\x%02X"):format(control:byte(-1))
end

local function shell_escape(path)
  -- Include zsh's extended glob operators so the path stays literal.
  return (path:gsub([=[[%s\'"`$&;|<>*?%[%](){}!#~^]]=], "\\%0"))
end

local function list_vaults()
  -- The Mac app's server may not inherit the login shell's PATH.
  local path = (os.getenv("PATH") or "/usr/bin:/bin") .. ":/usr/local/bin:/opt/homebrew/bin"
  local result = assert(
    rex.exec({ "obsidian", "vaults", "verbose" }, { env = { PATH = path }, timeout = 8 }),
    "Cannot run obsidian. Enable and register the Obsidian CLI."
  )
  assert(result.ok, "Cannot list Obsidian vaults. Check that Obsidian is running with CLI enabled.")

  local vaults, unavailable = {}, {}
  for row in result.stdout:gmatch("[^\n]+") do
    -- A vault name can contain tabs, but cannot contain a slash.
    local name, root = row:match("^([^/]-)\t(/.*)$")
    assert(name and root:match("([^/]+)/*$") == name, "Obsidian CLI returned an invalid vault list")
    if has_controls(root) then
      local label = name:gsub(ascii_controls, escape_control):gsub(c1_controls, escape_control)
      unavailable[#unavailable + 1] = label
    else
      vaults[#vaults + 1] = { name = name, root = root:gsub("/+$", "") }
    end
  end
  return vaults, unavailable
end

local function note_items()
  local vaults, unavailable = list_vaults()
  -- Start all scans before waiting so their timeouts do not add up.
  for _, vault in ipairs(vaults) do
    -- Read NUL-delimited paths so a newline in a filename can't create a second result.
    -- This also lists notes in closed vaults without opening them in Obsidian.
    vault.scan = rex.exec.start({
      "/usr/bin/find",
      "-H",
      vault.root,
      "-mindepth",
      "1",
      "-name",
      ".*",
      "-prune",
      "-o",
      "-type",
      "f",
      "-iname",
      "*.md",
      "-print0",
    }, { timeout = 8 })
  end

  -- Let the deepest vault claim each path before any containing vault.
  table.sort(vaults, function(a, b)
    return #a.root > #b.root
  end)

  local items, seen = {}, {}
  for _, vault in ipairs(vaults) do
    local result = vault.scan and vault.scan:wait()
    if result and result.ok then
      for path in result.stdout:gmatch("([^%z]+)%z") do
        if not seen[path] and not has_controls(path) then
          seen[path] = true
          local relative_path = path:sub(#vault.root + 2)
          items[#items + 1] = {
            id = path,
            title = vault.name .. "/" .. relative_path,
            subtitle = vault.root,
            icon = "document",
          }
        end
      end
    else
      unavailable[#unavailable + 1] = vault.name
    end
  end
  table.sort(unavailable)
  return items, unavailable
end

local function prompt_answer(answer, reason)
  if answer == nil and reason ~= "cancelled" then
    error("Obsidian note picker: " .. reason, 0)
  end
  return answer
end

local function pick_note(items, unavailable)
  local names = table.concat(unavailable, ", ")
  if #items == 0 then
    local message = "No insertable Markdown notes found in Obsidian vaults"
    if names ~= "" then
      message = message .. ". Check access to these vaults: " .. names
    end
    error(message, 0)
  end

  local warning = names ~= "" and " — could not scan: " .. names or ""
  local matches = items
  local query
  while #matches == 0 or #matches > picker_limit do
    local title = #matches == 0 and "No matches — try again" or "Too many notes — narrow search"
    query = prompt_answer(rex.ui.input({
      title = title .. warning,
      placeholder = "Part of a note name or path",
      value = query,
      confirm = "Search",
    }))
    if query == nil then
      return
    end

    local needle = query:lower()
    matches = {}
    for _, item in ipairs(items) do
      if item.id:lower():find(needle, 1, true) then
        matches[#matches + 1] = item
        if #matches > picker_limit then
          break
        end
      end
    end
  end
  table.sort(matches, function(a, b)
    return a.id < b.id
  end)
  return prompt_answer(rex.ui.pick({
    title = "Insert Obsidian note…" .. warning,
    placeholder = "Filter by note name or path",
    items = matches,
  }))
end

rex.action({
  name = "insert_obsidian_note",
  title = "Insert Obsidian note…",
  description = "Paste a shell-escaped absolute note path into the current terminal pane.",
  args = {},
  run = function(ctx)
    local target = { session_id = ctx.session_id, block_id = ctx.block_id }
    local message = "Run Insert Obsidian note from a terminal pane"
    assert(target.session_id and target.block_id, message)
    local block = assert(rex.session.describe_block(target)).block
    assert(block.creator_name == "com.superlogical.terminal", message)

    local items, unavailable = note_items()
    local path = pick_note(items, unavailable)
    if path == nil then
      return
    end
    target.event = { type = "paste", payload = { text = shell_escape(path) } }
    assert(rex.call("block.event", target))
  end,
})
