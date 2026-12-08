-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Client, locale, time, add-ons, key bindings, macros, console variables, slash commands, secure helpers.
local _, self = ...
local env = self.env
local edition = self.edition
local function define(name, fn) self:define(name, fn) end
local function put(name, value) rawset(env, name, value) end

for name, value in pairs({ WOW_PROJECT_MAINLINE = 1, WOW_PROJECT_CLASSIC = 2, WOW_PROJECT_BURNING_CRUSADE_CLASSIC = 5,
    WOW_PROJECT_WRATH_CLASSIC = 11, WOW_PROJECT_CATACLYSM_CLASSIC = 14, WOW_PROJECT_MISTS_CLASSIC = 19,
    WOW_PROJECT_CAMELOT = 18 }) do
  put(name, value)
end
put("WOW_PROJECT_ID", edition.project)
put("LE_EXPANSION_LEVEL_CURRENT", edition.expansion)

self.realm, self.region, self.screen, self.cursor = "Testrealm", 1, { 2560, 1440 }, { 0, 0 }
self.modifiers, self.cvars, self.keys, self.macros, self.savedBindings = {}, {}, {}, {}, 0

define("GetBuildInfo", function() return edition.version, edition.build, "Jan 1 2026", edition.interface end)
define("GetLocale", function() return self.locale end)
define("GetRealmName", function() return self.realm end)
define("GetNormalizedRealmName", function() return (self.realm:gsub("%s", "")) end)
define("GetCurrentRegion", function() return self.region end)
define("GetCurrentRegionName", function() return ({ "US", "KR", "EU", "TW", "CN" })[self.region] end)
define("RegionalUniqueNamesEnabled", function() return false end)
define("GetTime", function() return self.clock end)
-- The wall clock is virtual too: a fixed starting day plus the game's clock.
local EPOCH = 1767225600
local function now() return EPOCH + math.floor(self.clock) end
put("time", function(parts) if parts then return os.time(parts) end return now() end)
put("date", function(format, at) return os.date(format, at or now()) end)
define("GetServerTime", now)
define("debugprofilestop", function() return self.clock * 1000 end)
define("GetPhysicalScreenSize", function() return self.screen[1], self.screen[2] end)
define("GetCursorPosition", function() return self.cursor[1], self.cursor[2] end)
for _, name in ipairs({ "Shift", "Control", "Alt" }) do
  define("Is" .. name .. "KeyDown", function() return self.modifiers[name:lower()] == true end)
end
define("InCombatLockdown", function() return self.inCombat end)
define("PlaySound", function() return true end)
define("PlaySoundFile", function() return true end)

if edition.secrets then
  local function secret(value) return self.secrets[value] ~= nil end
  local function any(...)
    for i = 1, select("#", ...) do
      if secret((select(i, ...))) then return true end
    end
    return false
  end
  local function mapped(fn, ...)
    local out, count = { ... }, select("#", ...)
    for i = 1, count do out[i] = fn(out[i]) end
    return unpack(out, 1, count)
  end
  define("issecretvalue", secret)
  define("canaccessvalue", function(value) return self.secureDepth > 0 or not secret(value) end)
  define("canaccessallvalues", function(...) return self.secureDepth > 0 or not any(...) end)
  define("canaccesssecrets", function() return self.secureDepth > 0 end)
  define("hasanysecretvalues", any)
  define("scrubsecretvalues", function(...)
    return mapped(function(value) if not secret(value) then return value end end, ...)
  end)
  define("mapvalues", function(fn, ...) return mapped(fn, ...) end)
  define("issecrettable", function() return false end)
  define("canaccesstable", function() return true end)
  define("C_Secrets.HasSecretRestrictions", function() return true end)
  define("C_Secrets.ShouldCooldownsBeSecret", function() return self.inCombat end)
  define("C_Secrets.ShouldAurasBeSecret", function() return self.inCombat end)
end

-- Secure environment: enough for hooks and error handling. Nothing here models taint.
put("issecure", function() return self.secureDepth > 0 end)
put("issecurevariable", function(t, name)
  if name == nil then name = t end
  local who = self.tainted[name]
  return who == nil, who
end)
put("securecall", function(fn, ...)
  if type(fn) == "string" then fn = env[fn] end
  return self:call("securecall", fn, ...)
end)
put("securecallfunction", env.securecall)
define("hooksecurefunc", function(target, name, hook)
  if type(target) == "string" then target, name, hook = env, target, name end
  local original = target[name]
  if type(original) ~= "function" then
    error("hooksecurefunc(): " .. tostring(name) .. " is not a function", 2)
  end
  local function pack(...) return { n = select("#", ...), ... } end
  rawset(target, name, function(...)
    local results = pack(original(...))
    self:call("hook of " .. name, hook, ...)
    return unpack(results, 1, results.n)
  end)
end)
self.errorHandler = function(message) self:fail("error handler", message) end
define("geterrorhandler", function() return self.errorHandler end)
define("seterrorhandler", function(fn) self.errorHandler = fn end)
put("debugstack", function(...) return debug.traceback(...) end)
put("debuglocals", function() return "" end)

-- Timers, run by client:advance and client:flush.
local function timer(delay, fn, repeats)
  local item = { fn = fn, repeats = repeats }
  local handle = {}
  function handle.Cancel() item.cancelled = true end
  function handle.IsCancelled() return item.cancelled == true end
  item.handle = handle
  -- No delay still means the next frame: but one already waiting when a test flushes runs in that flush.
  local wait = math.max(delay, repeats and 0.001 or 0)
  if wait == 0 and self.advancing then wait = 0.01 end
  self:schedule(item, wait)
  return handle
end
define("C_Timer.After", function(delay, fn) timer(delay, fn) end)
define("C_Timer.NewTimer", function(delay, fn) return timer(delay, fn) end)
define("C_Timer.NewTicker", function(delay, fn, iterations) return timer(delay, fn, iterations or math.huge) end)

-- Add-ons, as loaded by client:load_addon.
local function addon(name)
  return self.addons[name] or self.addons[self.addonOrder[tonumber(name) or 0] or ""]
end
local function metadata(name, field)
  local found = addon(name)
  if found then return found.metadata[field] end
  local _, fields = self.installedAddon(name)
  return fields and fields[field]
end
local function loaded(name)
  local found = addon(name)
  return found ~= nil, found ~= nil
end
define("C_AddOns.GetAddOnMetadata", metadata)
define("GetAddOnMetadata", metadata)
define("C_AddOns.IsAddOnLoaded", loaded)
define("IsAddOnLoaded", loaded)
define("C_AddOns.GetNumAddOns", function() return #self.addonOrder end)

-- Key bindings. Changing one in combat is blocked, as the game blocks it (see Client:guard).
define("GetBindingKey", function(action)
  local out = {}
  for key, bound in pairs(self.keys) do
    if bound == action then out[#out + 1] = key end
  end
  table.sort(out)
  return unpack(out)
end)
define("GetBindingAction", function(key) return self.keys[key] or "" end)
-- The events an action causes arrive after it returns, as in game.
local function announce(event, ...)
  if not self.surface.events[event] then return end
  local args, count = { ... }, select("#", ...)
  self:schedule({ fn = function() self:fire(event, unpack(args, 1, count)) end }, 0)
end
define("SetBinding", function(key, action)
  self.keys[key] = action
  announce("UPDATE_BINDINGS")
  return true
end)
define("GetCurrentBindingSet", function() return 1 end)
define("SaveBindings", function() self.savedBindings = self.savedBindings + 1 end)

-- Macros: client.macros[index or name] = { name = , icon = , body = }.
define("GetMacroInfo", function(which)
  local macro = self.macros[which]
  if macro then return macro.name, macro.icon or 134400, macro.body end
end)
define("GetMacroBody", function(which) return self.macros[which] and self.macros[which].body end)
local function macroIndex(which)
  if type(which) == "number" then return self.macros[which] and which end
  for index, macro in pairs(self.macros) do
    if macro.name == which and type(index) == "number" then return index end
  end
end
-- A macro added by name only (client.macros.Mine = ...) is still found by name.
define("GetMacroInfo", function(which)
  local macro = self.macros[which] or self.macros[macroIndex(which) or false]
  if macro then return macro.name, macro.icon or 134400, macro.body end
end)
define("GetNumMacros", function()
  local count = 0
  for index in pairs(self.macros) do
    if type(index) == "number" then count = count + 1 end
  end
  return count, 0
end)
define("CreateMacro", function(name, icon, body)
  local index = 1
  while self.macros[index] do index = index + 1 end
  self.macros[index] = { name = name, icon = icon, body = body or "" }
  announce("UPDATE_MACROS")
  return index
end)
define("EditMacro", function(which, name, icon, body)
  local index = macroIndex(which)
  if not index then return end
  local macro = self.macros[index]
  macro.name, macro.icon, macro.body = name or macro.name, icon or macro.icon, body or macro.body
  announce("UPDATE_MACROS")
  return index
end)
define("DeleteMacro", function(which)
  local index = macroIndex(which)
  if not index then return end
  self.macros[index] = nil
  announce("UPDATE_MACROS")
end)

local function getCVar(name) return self.cvars[name] end
local function setCVar(name, value)
  self.cvars[name] = value ~= nil and tostring(value) or nil
  announce("CVAR_UPDATE", name, self.cvars[name])
  return true
end
define("C_CVar.GetCVar", getCVar)
define("C_CVar.SetCVar", setCVar)
define("GetCVar", getCVar)
define("SetCVar", setCVar)
define("C_CVar.GetCVarBool", function(name) return self.cvars[name] == "1" end)

put("SlashCmdList", {})
put("StaticPopupDialogs", {})
put("UISpecialFrames", {})
put("RAID_CLASS_COLORS", {})
put("ITEM_QUALITY_COLORS", {})
put("STANDARD_TEXT_FONT", "Fonts\\FRIZQT__.TTF")
for name, text in pairs({ OKAY = "Okay", CANCEL = "Cancel", CLOSE = "Close", ACCEPT = "Accept", YES = "Yes",
    NO = "No", NONE = "None", OFF = "Off", UNKNOWN = "Unknown", NAME = "Name", DELETE = "Delete", DEFAULT = "Default" }) do
  put(name, text)
end

-- Runs "/command rest of line" the way the chat box does.
function self:slash(line)
  local command, rest = line:match("^(%S+)%s*(.*)$")
  command = command and command:lower()
  for key, value in pairs(env) do
    local name = type(key) == "string" and key:match("^SLASH_(.-)%d+$")
    if name and type(value) == "string" and value:lower() == command and env.SlashCmdList[name] then
      self:call("slash " .. command, env.SlashCmdList[name], rest)
      return true
    end
  end
  error("wow-addon-tester: no add-on registered " .. tostring(command), 2)
end

-- The Options screen's registry (Settings): Blizzard builds it in Lua, so it is not in the function dumps.
do
  local categories, nextCategory = {}, 0
  local function category(name)
    nextCategory = nextCategory + 1
    local out = { ID = nextCategory, name = name }
    function out:GetID() return self.ID end
    return out
  end
  put("Settings", {
    RegisterCanvasLayoutCategory = function(frame, name) local c = category(name) c.frame = frame return c, {} end,
    RegisterCanvasLayoutSubcategory = function(parent, frame, name) local c = category(name) c.frame, c.parent = frame, parent return c, {} end,
    RegisterVerticalLayoutCategory = function(name) return category(name), {} end,
    RegisterAddOnCategory = function(c) categories[c.ID] = c end,
    GetCategory = function(id) return categories[id] end,
    OpenToCategory = function(id) self.openedSettings = id return categories[id] ~= nil end,
  })
end
