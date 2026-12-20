local roles = dofile(os.getenv("HOME") .. "/.config/rex/thrall.lua").units
assert(type(roles) == "table" and next(roles), "Configure at least one role in thrall.lua")
for id, role in pairs(roles) do
  assert(type(id) == "string" and id:find("%S"), "Use a nonempty string for each role ID")
  assert(
    type(role) == "table" and type(role.description) == "string" and role.description:find("%S"),
    "Set a nonempty description for role " .. id
  )
end
return roles
