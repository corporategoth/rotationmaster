-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- The API surface of one edition, from wow-addon-tester/data/<edition>.lua.
local Surface = {}
Surface.__index = Surface

local cache = {}

local function set(text)
  local out = {}
  for word in text:gmatch("%S+") do out[word] = true end
  return out
end

local function load(root, edition)
  local chunk = assert(loadfile(root .. "/data/" .. edition .. ".lua"),
    "no API data for edition '" .. edition .. "' (wow-addon-tester/data)")
  local data = chunk()
  local self = setmetatable({ edition = edition, globals = {}, spaces = {}, events = set(data.events),
    widgets = {}, handlers = {}, enums = data.enums, protected = set(data.protected or ""),
    protectedMethods = set(data.protectedMethods or ""), secretsRefused = set(data.secretsRefused or ""),
    secretMethods = set(data.secretMethods or ""), secretReturns = set(data.secretReturns or "") }, Surface)
  for _, list in ipairs({ data.functions, data.framexml }) do
    for name in list:gmatch("%S+") do
      local space, member = name:match("^([%w_]+)%.([%w_]+)$")
      if space then
        self.spaces[space] = self.spaces[space] or {}
        self.spaces[space][member] = true
      else
        self.globals[name] = true
      end
    end
  end
  local raw = data.widgets
  local function inherit(kind, field, into, seen)
    local entry = raw[kind]
    if not entry or seen[kind] then return end
    seen[kind] = true
    for parent in entry[1]:gmatch("%S+") do inherit(parent, field, into, seen) end
    for name in (entry[field] or ""):gmatch("%S+") do into[name] = true end
  end
  for kind in pairs(raw) do
    self.widgets[kind], self.handlers[kind] = {}, {}
    inherit(kind, 2, self.widgets[kind], {})
    inherit(kind, 3, self.handlers[kind], {})
  end
  return self
end

function Surface.get(root, edition)
  cache[edition] = cache[edition] or load(root, edition)
  return cache[edition]
end

-- Whether the edition has a function, given as "Name" or "Space.Name".
function Surface:has(name)
  local space, member = name:match("^([%w_]+)%.([%w_]+)$")
  if space then return self.spaces[space] ~= nil and self.spaces[space][member] == true end
  return self.globals[name] == true or self.spaces[name] ~= nil
end

-- Names that share the last part, for "did you mean".
function Surface:like(name)
  local last = name:match("([%w_]+)$")
  local found = {}
  for space, members in pairs(self.spaces) do
    if members[last] and space .. "." .. last ~= name then found[#found + 1] = space .. "." .. last end
  end
  if self.globals[last] and last ~= name then found[#found + 1] = last end
  table.sort(found)
  return found
end

-- Every function name containing `pattern` (plain text, any case).
function Surface:search(pattern)
  local want, found = pattern:lower(), {}
  for name in pairs(self.globals) do
    if name:lower():find(want, 1, true) then found[#found + 1] = name end
  end
  for space, members in pairs(self.spaces) do
    for member in pairs(members) do
      local name = space .. "." .. member
      if name:lower():find(want, 1, true) then found[#found + 1] = name end
    end
  end
  table.sort(found)
  return found
end

return Surface
