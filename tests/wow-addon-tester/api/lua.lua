-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- The Lua the game adds on top of 5.1, and the few places it differs.
local _, self = ...
local env = self.env

local function put(name, value) rawset(env, name, value) end

put("print", function(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  self.printed[#self.printed + 1] = table.concat(parts, " ")
end)

-- A secret keeps the type of the value it hides.
put("type", function(value)
  local held = self.secrets[value]
  if held then return held.kind end
  return type(value)
end)

put("tostring", function(value)
  if self.secrets[value] then return self:secret(tostring(self:reveal(value))) end
  return tostring(value)
end)
put("tonumber", function(value, base)
  if self.secrets[value] then error("attempt to convert a secret value to a number", 2) end
  return tonumber(value, base)
end)

-- The game's xpcall passes extra arguments on.
put("xpcall", function(fn, handler, ...)
  local args, count = { ... }, select("#", ...)
  return xpcall(function() return fn(unpack(args, 1, count)) end, handler)
end)

-- setfenv and getfenv work, with the game environment standing for the global one. The raw setfenv would reach the
-- library's own functions further up the stack, and with them the host.
put("setfenv", function(which, environment)
  local fn = which
  if type(which) == "number" then
    if which == 0 then error("setfenv: the thread environment cannot be changed", 2) end
    fn = debug.getinfo(which + 1, "f").func
  end
  if type(fn) ~= "function" or getfenv(fn) == _G then error("setfenv: cannot change that function", 2) end
  setfenv(fn, environment)
  return fn
end)
put("getfenv", function(which)
  if which == nil or which == 0 or which == 1 then return env end
  local found = type(which) == "function" and getfenv(which) or getfenv(which + 1)
  if found == _G then return env end
  return found
end)
-- Source only: compiled chunks can break out of the interpreter, and the game refuses them.
put("loadstring", function(code, name)
  if type(code) == "string" and code:byte(1) == 27 then return nil, "binary chunks cannot be loaded" end
  local chunk, problem = loadstring(code, name)
  if chunk then setfenv(chunk, env) end
  return chunk, problem
end)

env.string.dump = nil
-- Strings share one metatable with the library itself; hand add-ons a throwaway in its place.
put("getmetatable", function(value)
  if type(value) == "string" then return { __index = env.string } end
  return getmetatable(value)
end)

for alias, target in pairs({ format = string.format, gsub = string.gsub, strfind = string.find, strsub = string.sub,
    strlen = string.len, strlower = string.lower, strupper = string.upper, strmatch = string.match,
    strrep = string.rep, strbyte = string.byte, strchar = string.char, gmatch = string.gmatch,
    tinsert = table.insert, tremove = table.remove, tconcat = table.concat, sort = table.sort,
    floor = math.floor, ceil = math.ceil, abs = math.abs, max = math.max, min = math.min, mod = math.fmod,
    random = math.random, sqrt = math.sqrt, difftime = os.difftime }) do
  put(alias, target)
end

local function trim(text, chars)
  local class = "[" .. (chars or " \t\r\n"):gsub("%W", "%%%0") .. "]"
  return (text:gsub("^" .. class .. "+", ""):gsub(class .. "+$", ""))
end

local function split(separators, text, limit)
  local class = "[" .. separators:gsub("%W", "%%%0") .. "]"
  local out, start = {}, 1
  while not limit or #out < limit - 1 do
    local at = text:find(class, start)
    if not at then break end
    out[#out + 1] = text:sub(start, at - 1)
    start = at + 1
  end
  out[#out + 1] = text:sub(start)
  return unpack(out)
end

local function join(separator, ...)
  local parts, hidden = {}, false
  for i = 1, select("#", ...) do
    local value = select(i, ...)
    if self.secrets[value] then value, hidden = self:reveal(value), true end
    parts[i] = tostring(value)
  end
  local out = table.concat(parts, separator)
  if hidden then return self:secret(out) end
  return out
end

put("strtrim", trim)
put("strsplit", split)
put("strjoin", join)
put("strconcat", function(...) return join("", ...) end)
env.string.trim, env.string.join, env.string.split = trim, join, split
-- ("x"):split(...) looks in the interpreter's own string library, so the game's three must be there as well.
string.trim, string.join, string.split = trim, join, split

put("wipe", function(t)
  for k in pairs(t) do t[k] = nil end
  return t
end)
env.table.wipe = env.wipe
put("tContains", function(t, value)
  for _, item in ipairs(t) do
    if item == value then return true end
  end
  return false
end)
put("tInvert", function(t)
  local out = {}
  for k, v in pairs(t) do out[v] = k end
  return out
end)
local function deep(t)
  local out = {}
  for k, v in pairs(t) do out[k] = type(v) == "table" and deep(v) or v end
  return out
end
put("CopyTable", deep)
put("Mixin", function(object, ...)
  for i = 1, select("#", ...) do
    for k, v in pairs((select(i, ...))) do object[k] = v end
  end
  return object
end)
put("CreateFromMixins", function(...) return env.Mixin({}, ...) end)

-- The bit library, for the interpreters that lack one.
local function bits(a, b, test)
  local result, place = 0, 1
  a, b = a % 4294967296, b % 4294967296
  for _ = 1, 32 do
    if test(a % 2, b % 2) then result = result + place end
    a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
  end
  return result
end
local function fold(test)
  return function(first, ...)
    local out = first
    for i = 1, select("#", ...) do out = bits(out, (select(i, ...)), test) end
    return out
  end
end
put("bit", rawget(_G, "bit") or {
  band = fold(function(x, y) return x == 1 and y == 1 end),
  bor = fold(function(x, y) return x == 1 or y == 1 end),
  bxor = fold(function(x, y) return x ~= y end),
  bnot = function(a) return 4294967295 - a % 4294967296 end,
  lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
  rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
})

-- Enum, with the edition's real values; an unknown member is nil, as in game.
put("Enum", setmetatable({}, { __index = function(t, name)
  local values = self.surface.enums[name]
  if not values then return nil end
  local out = {}
  for k, v in pairs(values) do out[k] = v end
  rawset(t, name, out)
  return out
end }))
