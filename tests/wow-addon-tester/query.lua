-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- wow-addon-tester api <edition> <text>: which API functions the edition has.
local here = (arg[0]:match("^(.*)/[^/]*$") or ".")
local spec = assert(loadfile(here .. "/init.lua"))()
if not (arg[1] and arg[2] and spec.editions[arg[1]]) then
  io.stderr:write("usage: wow-addon-tester api <retail|forever|mists|tbc|era> <text>\n")
  os.exit(2)
end
local surface, want = spec.surface(arg[1]), arg[2]:lower()
local found = surface:search(arg[2])
local function match(name) return name:lower():find(want, 1, true) end
for event in pairs(surface.events) do
  if match(event) then found[#found + 1] = "event " .. event end
end
for kind, methods in pairs(surface.widgets) do
  for method in pairs(methods) do
    if match(method) then found[#found + 1] = "widget " .. kind .. ":" .. method end
  end
end
for name in pairs(surface.enums) do
  if match(name) then found[#found + 1] = "enum Enum." .. name end
end
table.sort(found)
for _, name in ipairs(found) do print(name) end
if #found == 0 then
  io.stderr:write(arg[1] .. " has nothing containing " .. arg[2] .. "\n")
  os.exit(1)
end
