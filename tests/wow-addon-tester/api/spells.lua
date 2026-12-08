-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Spells and items. Add them with client:add_spell{ id =, name = } and client:add_item{ id =, name = }; any other
-- field below can be set on the returned record. A spell or item that was not added does not exist.
local _, self = ...
local function define(name, fn) self:define(name, fn) end

self.spells, self.items, self.equipped, self.form = {}, {}, {}, 0
self.requested = { spell = {}, item = {} }

local function finder(store)
  return function(which)
    if which == nil then return nil end
    if store[which] then return store[which] end
    for _, record in pairs(store) do
      if record.name == which then return record end
    end
  end
end
local added, item = finder(self.spells), finder(self.items)
-- With every_spell, any ID the test did not add is a spell with a made-up name.
local function spell(which)
  return added(which) or (self.everySpell and type(which) == "number" and { id = which, name = "Spell " .. which })
    or nil
end

local nextId = 900000
local function add(store, record)
  if not record.id then
    nextId = nextId + 1
    record.id = nextId
  end
  store[record.id] = record
  return record
end

-- fields: name, icon, known (default true), pet, helpful, harmful, usable (default true), lacking, inRange,
-- cooldown = { start =, duration = }.
function self:add_spell(record) return add(self.spells, record) end
-- fields: name, icon, count, usable (default true), inRange.
function self:add_item(record) return add(self.items, record) end

local function info(which)
  local found = spell(which)
  if found then
    return { name = found.name, spellID = found.id, iconID = found.icon or 134400, castTime = found.castTime or 0,
      minRange = 0, maxRange = found.range or 40 }
  end
end
define("C_Spell.GetSpellInfo", info)
define("C_Spell.GetSpellName", function(which) local found = spell(which) return found and found.name end)
define("C_Spell.GetSpellTexture", function(which) local found = spell(which) return found and (found.icon or 134400) end)
define("C_Spell.RequestLoadSpellData", function(which) self.requested.spell[which] = true end)
define("GetSpellInfo", function(which)
  local data = info(which)
  if data then return data.name, nil, data.iconID, data.castTime, data.minRange, data.maxRange, data.spellID end
end)

local function usable(which)
  local found = spell(which)
  if not found then return false, false end
  if found.lacking then return false, true end
  return found.usable ~= false, false
end
define("C_Spell.IsSpellUsable", usable)
define("IsUsableSpell", usable)
define("C_Spell.IsSpellInRange", function(which)
  local found = spell(which)
  if not found then return nil end
  return found.inRange ~= false
end)
define("C_Spell.IsSpellHelpful", function(which) local found = spell(which) return found and found.helpful == true end)
define("C_Spell.IsSpellHarmful", function(which) local found = spell(which) return found and found.harmful == true end)

local function cooldown(which)
  local found = spell(which)
  local cd = found and found.cooldown
  local start, duration = cd and cd.start or 0, cd and cd.duration or 0
  local active = duration > 0 and self.clock < start + duration
  local out = { startTime = active and start or 0, duration = active and duration or 0, isEnabled = true,
    isActive = active, isOnGCD = false, modRate = 1 }
  -- The times are secret in combat; the three flags never are.
  if self.edition.secrets and self.inCombat and self.secureDepth == 0 then
    out.startTime, out.duration = self:secret(out.startTime), self:secret(out.duration)
  end
  return out
end
define("C_Spell.GetSpellCooldown", cooldown)
define("GetSpellCooldown", function(which)
  local data = cooldown(which)
  return data.startTime, data.duration, 1, 1
end)

local function known(which, pet)
  local found = spell(which)
  if not found or found.known == false then return false end
  return (found.pet == true) == pet
end
define("C_SpellBook.IsSpellKnown", function(which, bank) return known(which, bank == 1) end)
define("C_SpellBook.IsSpellInSpellBook", function(which, bank) return known(which, bank == 1) end)
define("IsSpellKnown", function(which, pet) return known(which, pet == true) end)
define("IsPlayerSpell", function(which) return known(which, false) end)

local function itemData(which)
  local found = item(which)
  if found then
    return found.name, "item:" .. found.id, 1, 1, 0, "", "", 1, "", found.icon or 134400
  end
end
define("C_Item.GetItemInfo", itemData)
define("GetItemInfo", itemData)
define("C_Item.GetItemInfoInstant", function(which)
  local found = item(which)
  if found then return found.id, "", "", "", found.icon or 134400, 0, 0 end
end)
define("C_Item.RequestLoadItemDataByID", function(id) self.requested.item[id] = true end)
define("C_Item.IsUsableItem", function(which) local found = item(which) return found ~= nil and found.usable ~= false, false end)
define("C_Item.IsItemInRange", function(which) local found = item(which) return found and found.inRange ~= false end)
define("C_Item.GetItemCount", function(which) local found = item(which) return found and (found.count or 1) or 0 end)
define("GetItemCount", function(which) local found = item(which) return found and (found.count or 1) or 0 end)
define("GetInventoryItemID", function(_, slot) return self.equipped[slot] end)
define("GetShapeshiftForm", function() return self.form end)
