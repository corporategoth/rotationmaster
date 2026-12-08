-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Loads add-ons the way the client does: the edition's TOC, its files in order (with XML includes), a private
-- table per add-on, saved variables, then the login events.
local _, self = ...

local function readFile(path)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local text = handle:read("*a")
  handle:close()
  return (text:gsub("^\239\187\191", ""))
end

local function wanted(list)
  for item in list:lower():gmatch("[%w_]+") do
    for _, game in ipairs(self.edition.game) do
      if item == game then return true end
    end
  end
  return false
end

local function findToc(dir, name)
  for _, suffix in ipairs(self.edition.suffixes) do
    for _, joined in ipairs({ suffix, (suffix:gsub("^_", "-")) }) do
      local path = dir .. "/" .. name .. joined .. ".toc"
      if readFile(path) then return path end
    end
  end
  local path = dir .. "/" .. name .. ".toc"
  if readFile(path) then return path end
  error("wow-addon-tester: no TOC for " .. self.edition.name .. " in " .. dir .. " (add-on name '" .. name
    .. "'; relative paths start at the current folder)", 3)
end

local function run(path, name, namespace)
  local source = readFile(path)
  if not source then error("wow-addon-tester: missing file " .. path, 0) end
  if source:byte(1) == 27 then error("wow-addon-tester: compiled file " .. path, 0) end
  local chunk, problem = loadstring(source, "@" .. path)
  if not chunk then error("wow-addon-tester: " .. problem, 0) end
  setfenv(chunk, self.env)
  self:call("loading " .. path, chunk, name, namespace)
end

-- `relative`, from folder `dir`, as a path that stays under `root` (the folder holding the add-on and its siblings).
local function inside(root, dir, relative)
  relative = relative:gsub("\\", "/")
  if relative:sub(1, 1) == "/" or relative:match("^%a:") then error("wow-addon-tester: absolute path " .. relative, 0) end
  local parts = {}
  for part in (dir .. "/" .. relative):gmatch("[^/]+") do
    if part == ".." and #parts > 0 and parts[#parts] ~= ".." then
      table.remove(parts)
    elseif part ~= "." then
      parts[#parts + 1] = part
    end
  end
  local out = (dir:sub(1, 1) == "/" and "/" or "") .. table.concat(parts, "/")
  local depth = 0
  for part in relative:gmatch("[^/]+") do
    if part == ".." then depth = depth - 1 elseif part ~= "." then depth = depth + 1 end
    local from = dir == root and 0 or select(2, dir:sub(#root + 1):gsub("[^/]+", ""))
    if from + depth < -1 then error("wow-addon-tester: " .. relative .. " leaves the add-ons folder", 0) end
  end
  return out
end

local function loadFile(path, name, namespace, root)
  if not path:lower():match("%.xml$") then return run(path, name, namespace) end
  local text = readFile(path)
  if not text then error("wow-addon-tester: missing file " .. path, 0) end
  text = text:gsub("<!%-%-.-%-%->", "")
  local dir = path:match("^(.*)/[^/]*$") or "."
  for tag, quote, file in text:gmatch("<(%a+)%s+file%s*=%s*([\"'])([^\"']+)%2") do
    local kind = tag:lower()
    if kind == "script" or kind == "include" then loadFile(inside(root, dir, file), name, namespace, root) end
  end
  if text:match("<[Ss]cript%s*>") then self.unmocked["inline XML script in " .. path] = 1 end
  if text:match("<Frame[%s>]") or text:match("<Button[%s>]") then
    -- Frames declared in XML are not built.
    self.unmocked["XML frames in " .. path] = 1
  end
end

-- dir: the add-on's folder. options: name (default: the folder's name), saved = { VariableName = value }.
-- Returns the add-on: { name, namespace, metadata, files, savedVariables }.
function self:load_addon(dir, options)
  options = options or {}
  dir = dir:gsub("/+$", "")
  local name = options.name or dir:match("([^/]+)$")
  if name == "." or name == ".." then error("wow-addon-tester: pass { name = ... } with a relative folder", 2) end
  local addon = { name = name, dir = dir, namespace = {}, metadata = {}, files = {}, savedVariables = {} }
  for line in readFile(findToc(dir, name)):gmatch("[^\r\n]+") do
    local key, value = line:match("^##%s*([^:]+):%s*(.-)%s*$")
    if key then
      addon.metadata[key] = value
      if key == "SavedVariables" or key == "SavedVariablesPerCharacter" then
        for variable in value:gmatch("[%w_]+") do addon.savedVariables[#addon.savedVariables + 1] = variable end
      end
    elseif not line:match("^%s*#") and line:match("%S") then
      local keep = true
      local file = line:gsub("%[([^%]]*)%]", function(directive)
        local verb, list = directive:match("^(%a+)%s+(.*)$")
        if verb == "AllowLoadGameType" then keep = keep and wanted(list) end
        if verb == "ExcludeLoadGameType" then keep = keep and not wanted(list) end
        if directive == "Family" then return (wanted("classic") and "Classic" or "Mainline") end
        if directive == "Game" then return self.edition.game[1] end
        return ""
      end)
      file = file:match("^%s*(.-)%s*$"):gsub("\\", "/")
      if keep and file ~= "" then addon.files[#addon.files + 1] = file end
    end
  end
  self.currentAddon = name
  self.addons[name] = addon
  self.addonOrder[#self.addonOrder + 1] = name
  for _, file in ipairs(addon.files) do loadFile(inside(dir, dir, file), name, addon.namespace, dir) end
  -- Saved values arrive after the files and before ADDON_LOADED, which follows at once, as in game.
  for variable, value in pairs(options.saved or {}) do self:global(variable, value) end
  self:fire("ADDON_LOADED", name)
  return addon
end

-- Folders that hold add-ons which C_AddOns.LoadAddOn may load on demand, like Interface/AddOns.
function self:addon_path(folder) self.addonPaths[#self.addonPaths + 1] = folder:gsub("/+$", "") end

-- The folder and header fields of an add-on that is installed but not necessarily loaded.
local function installed(name)
  if type(name) ~= "string" or name:find("[/\\]") or name:find("..", 1, true) then return nil end
  for _, folder in ipairs(self.addonPaths) do
    local dir = folder .. "/" .. name
    local ok, toc = pcall(findToc, dir, name)
    if ok then
      local fields = {}
      for key, value in readFile(toc):gmatch("\n?##%s*([^:\n]+):%s*([^\r\n]*)") do fields[key] = value:match("^(.-)%s*$") end
      return dir, fields
    end
  end
end
self.installedAddon = installed

local function loadOnDemand(name, asked)
  if self.addons[name] then return true end
  local dir, fields = installed(name)
  if not dir then return false, "MISSING" end
  if fields.AllowLoadGameType and not wanted(fields.AllowLoadGameType) then return false, "WRONG_GAME_TYPE" end
  asked = asked or {}
  asked[name] = true
  for dependency in (fields.Dependencies or fields.RequiredDeps or ""):gmatch("[^,%s]+") do
    if not self.addons[dependency] and (asked[dependency] or not loadOnDemand(dependency, asked)) then
      return false, "DEP_MISSING"
    end
  end
  self:load_addon(dir)
  return true
end
self:define("C_AddOns.LoadAddOn", function(name) return loadOnDemand(name) end)
self:define("LoadAddOn", function(name) return loadOnDemand(name) end)

-- PLAYER_LOGIN and PLAYER_ENTERING_WORLD. Each add-on had its ADDON_LOADED as it loaded.
function self:login()
  self:fire("PLAYER_LOGIN")
  self:fire("PLAYER_ENTERING_WORLD", true, false)
  self:flush()
end

-- What the game can write to a saved variables file: plain values and tables, copied.
local function storable(value, seen)
  local kind = type(value)
  if kind == "string" or kind == "number" or kind == "boolean" then return value end
  if kind ~= "table" or seen[value] then return nil end
  seen[value] = true
  local out = {}
  for k, v in pairs(value) do
    local key = storable(k, seen)
    if key ~= nil then out[key] = storable(v, seen) end
  end
  seen[value] = nil
  return out
end

-- PLAYER_LOGOUT, then each add-on's saved variables as the next session would get them.
function self:logout()
  self:fire("PLAYER_LOGOUT")
  local out = {}
  for _, addon in pairs(self.addons) do
    for _, variable in ipairs(addon.savedVariables) do out[variable] = storable(rawget(self.env, variable), {}) end
  end
  return out
end
