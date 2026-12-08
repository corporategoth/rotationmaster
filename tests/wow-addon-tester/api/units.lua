-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Units: client.units[token] = { name, surname, class, race, level, health, healthMax, power, powerMax, dead,
-- attackable, friendly, combat, guid }. A token with no entry does not exist.
local _, self = ...
local function define(name, fn) self:define(name, fn) end

self.units = {
  player = { name = "Tester", class = "MAGE", race = "Human", level = 60, health = 100, healthMax = 100,
    power = 100, powerMax = 100, friendly = true },
}

local CLASS_IDS = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, DEATHKNIGHT = 6, SHAMAN = 7,
  MAGE = 8, WARLOCK = 9, MONK = 10, DRUID = 11, DEMONHUNTER = 12, EVOKER = 13 }

local function field(key, missing)
  return function(token)
    local unit = self.units[token]
    if not unit then return missing end
    if unit[key] == nil then return missing end
    return unit[key]
  end
end

define("UnitExists", function(token) return self.units[token] ~= nil end)
define("UnitName", field("name"))
define("UnitNameUnmodified", function(token)
  local unit = self.units[token]
  if unit then return unit.name, unit.surname end
end)
define("UnitGUID", function(token)
  local unit = self.units[token]
  if unit then return unit.guid or ("Test-0-" .. token) end
end)
define("UnitClass", function(token)
  local unit = self.units[token]
  if not unit or not unit.class then return nil end
  return unit.class:sub(1, 1) .. unit.class:sub(2):lower(), unit.class, CLASS_IDS[unit.class]
end)
define("UnitRace", function(token)
  local unit = self.units[token]
  if unit and unit.race then return unit.race, unit.race end
end)
define("UnitLevel", field("level", 0))
-- On retail and Forever health and power are secret to add-ons, and so are the maxima of units no player controls.
local function playerControlled(token)
  local unit = self.units[token]
  return token == "player" or token == "pet" or (unit ~= nil and unit.isPlayer == true)
end
local function measured(key, always)
  local read = field(key, 0)
  return function(token)
    local value = read(token)
    if self.edition.secrets and self.secureDepth == 0 and self.units[token] and (always or not playerControlled(token))
        and not self.secrets[value] then
      return self:secret(value)
    end
    return value
  end
end
define("UnitHealth", measured("health", true))
define("UnitHealthMax", measured("healthMax"))
define("UnitPower", measured("power", true))
define("UnitPowerMax", measured("powerMax"))
define("UnitIsDead", field("dead", false))
define("UnitIsDeadOrGhost", field("dead", false))
define("UnitIsFriend", function(_, token) return field("friendly", false)(token) end)
define("UnitCanAttack", function(_, token) return field("attackable", false)(token) end)
define("UnitIsUnit", function(a, b) return self.units[a] ~= nil and self.units[a] == self.units[b] end)
define("UnitAffectingCombat", function(token)
  if token == "player" then return self.inCombat end
  return field("combat", false)(token)
end)
define("UnitFactionGroup", function(token)
  local unit = self.units[token]
  if unit then
    local faction = unit.faction or "Alliance"
    return faction, faction
  end
end)
define("UnitFullName", function(token)
  local unit = self.units[token]
  if unit then return unit.name, self.realm end
end)
define("UnitIsPlayer", function(token) return token == "player" or field("isPlayer", false)(token) end)
