local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)/init%.lua$")
assert(root and root:sub(1, 1) == "/", "Use an absolute plugin path")

local function test_path(...)
  local result = assert(rex.exec({ "test", ... }))
  assert(result.ok or result.code == 1, result.stderr)
  return result.ok
end

rex.action({
  name = "thrall_units",
  title = "Thrall: List roles",
  args = {},
  run = function()
    local roles = {}
    for id, role in pairs(dofile(root .. "/roles.lua")) do
      roles[#roles + 1] = { id = id, description = role.description }
    end
    table.sort(roles, function(a, b)
      return a.id < b.id
    end)
    return roles
  end,
})

rex.action({
  name = "thrall_skill_setup",
  title = "Thrall: Install Work Work skill",
  args = {},
  run = function()
    local name = "work-work"
    local source = root .. "/skills/" .. name
    assert(test_path("-f", source .. "/SKILL.md"), "Missing bundled SKILL.md in " .. source)

    local home = os.getenv("HOME")
    local paths, missing = {}, {}
    for _, directory in ipairs({ home .. "/.agents/skills", home .. "/.claude/skills" }) do
      local path = directory .. "/" .. name
      paths[#paths + 1] = path
      if test_path("-e", path) or test_path("-L", path) then
        assert(test_path(path, "-ef", source), "Skill path is already in use: " .. path)
      else
        missing[#missing + 1] = directory
      end
    end

    if #missing > 0 then
      local mkdir = assert(rex.exec({ "mkdir", "-p", unpack(missing) }))
      assert(mkdir.ok, mkdir.stderr)
      for _, directory in ipairs(missing) do
        -- Target the parent so ln never descends into a competing skill directory.
        local link = assert(rex.exec({ "ln", "-s", source, directory .. "/" }))
        assert(link.ok or test_path(directory .. "/" .. name, "-ef", source), link.stderr)
      end
    end
    return { paths = paths }
  end,
})
