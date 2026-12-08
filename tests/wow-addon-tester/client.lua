-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- One fake game client: an environment holding what the edition holds, plus the controls a test needs.
-- See docs/api.md for every method.
local root = ...
local Editions = dofile(root .. "/editions.lua")
local Surface = dofile(root .. "/surface.lua")

local Client = {}
Client.__index = Client

-- Secret values: what each hides, and the one metatable they share. One registry for all clients, so that the string
-- functions (which are the interpreter's own) recognize them.
local SECRETS = setmetatable({}, { __mode = "k" })
local PROTO = newproxy(true)

local function secretOf(value)
  local proxy = newproxy(PROTO)
  SECRETS[proxy] = { kind = type(value), value = value }
  return proxy
end

local function reveal(value)
  local held = SECRETS[value]
  if held then return held.value end
  return value
end

local function anySecret(...)
  for i = 1, select("#", ...) do
    if SECRETS[(select(i, ...))] then return true end
  end
  return false
end

do
  local meta = getmetatable(PROTO)
  local function refuse(what)
    return function() error("attempt to " .. what .. " a secret value", 2) end
  end
  for _, name in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm" }) do
    meta[name] = refuse("perform arithmetic on")
  end
  meta.__lt, meta.__le, meta.__eq = refuse("compare"), refuse("compare"), refuse("compare")
  meta.__len, meta.__call = refuse("measure"), refuse("call")
  meta.__index, meta.__newindex = refuse("index"), refuse("index")
  meta.__tostring = function() return "<secret>" end
  -- Joining is allowed, and the result is secret.
  meta.__concat = function(a, b) return secretOf(tostring(reveal(a)) .. tostring(reveal(b))) end

  -- ("%d"):format(secret) goes to the interpreter's string library, so the rule has to live there.
  local format = string.format
  string.format = function(pattern, ...)
    if not (SECRETS[pattern] or anySecret(...)) then return format(pattern, ...) end
    local args, count = { ... }, select("#", ...)
    for i = 1, count do args[i] = reveal(args[i]) end
    return secretOf(format(reveal(pattern), unpack(args, 1, count)))
  end
end

-- The long-standing protected functions: Blizzard's documentation marks few of the global ones.
local FORBIDDEN = {}
for name in ([[CastSpellByName CastSpellByID CastSpell CastShapeshiftForm CastPetAction UseAction UseItemByName
  UseInventoryItem C_Container.UseContainerItem TargetUnit TargetNearestEnemy TargetNearestFriend ClearTarget
  AssistUnit FocusUnit ClearFocus AttackTarget PetAttack SpellStopCasting SpellTargetUnit RunMacro RunMacroText
  JumpOrAscendStart MoveForwardStart MoveForwardStop MoveBackwardStart TurnLeftStart TurnRightStart
  StrafeLeftStart StrafeRightStart ToggleAutoRun InteractUnit C_Spell.CastSpell]]):gmatch("%S+") do
  FORBIDDEN[name] = true
end
-- Allowed to add-ons out of combat only.
local COMBAT_LOCKED = { SetBinding = true, SaveBindings = true, CreateMacro = true, EditMacro = true,
  DeleteMacro = true, PickupAction = true, PlaceAction = true, SetBindingClick = true, SetOverrideBinding = true }
-- Helpers whose whole purpose is to be given secrets, whatever their documentation says.
local TAKES_SECRETS = { issecretvalue = true, canaccessvalue = true, canaccessallvalues = true,
  hasanysecretvalues = true, scrubsecretvalues = true, mapvalues = true, issecrettable = true, canaccesstable = true,
  type = true, tostring = true }

-- What the game gives addons from the Lua library. No files, processes or modules.
local STD = { "assert", "error", "getmetatable", "ipairs", "loadstring", "next", "pairs", "pcall", "rawequal",
  "rawget", "rawset", "select", "setmetatable", "tonumber", "tostring", "unpack", "_VERSION", "newproxy",
  "collectgarbage", "gcinfo" }

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- A stand-in for an API that exists and has no behavior here: returns nothing, and is recorded.
local function placeholder(self, name)
  return function()
    if self.strict then
      error("wow-addon-tester: " .. name .. " exists on " .. self.edition.name
        .. " but this test gave it no behavior; use client:stub(\"" .. name .. "\", ...)", 2)
    end
    self.unmocked[name] = (self.unmocked[name] or 0) + 1
  end
end

local function namespace(self, space)
  local table_ = setmetatable({}, { __index = function(t, member)
    local members = self.surface.spaces[space]
    if members and members[member] and not self.removed[space .. "." .. member] then
      local fn = self:guard(space .. "." .. member, placeholder(self, space .. "." .. member))
      rawset(t, member, fn)
      return fn
    end
  end })
  rawset(self.env, space, table_)
  return table_
end

local function makeEnv(self)
  local env = {}
  for _, name in ipairs(STD) do env[name] = _G[name] end
  env.string, env.math, env.table, env.coroutine = copy(string), copy(math), copy(table), copy(coroutine)
  env._G = env
  return setmetatable(env, { __newindex = function(t, name, value)
    -- A global an add-on creates is tainted by it. (The library itself writes with rawset.)
    self.tainted[name] = self.currentAddon or "UnknownAddon"
    rawset(t, name, value)
  end, __index = function(_, name)
    if type(name) ~= "string" or self.removed[name] then return nil end
    if self.surface.spaces[name] then return namespace(self, name) end
    if self.surface.globals[name] then
      local fn = self:guard(name, placeholder(self, name))
      rawset(env, name, fn)
      return fn
    end
  end })
end

-- Sets "Name" or "Space.Name" in the environment, without asking whether the edition has it.
function Client:put(name, value)
  if self.surface:has(name) then value = self:guard(name, value) end
  local space, member = name:match("^([%w_]+)%.([%w_]+)$")
  if not space then
    rawset(self.env, name, value)
    return
  end
  local table_ = rawget(self.env, space) or (self.surface.spaces[space] and namespace(self, space))
  if not table_ then
    table_ = {}
    rawset(self.env, space, table_)
  end
  rawset(table_, member, value)
end

-- Built-in behavior: applied only where the edition has the name, so an absent API stays absent.
function Client:define(name, fn)
  if self.surface:has(name) then self:put(name, fn) end
end

-- A test's own behavior for a game API. A function is used as is; any other value is what it returns.
-- Fails for a name the edition does not have: that is the mistake this library exists to catch.
function Client:stub(name, value)
  if not self.surface:has(name) then
    local like = self.surface:like(name)
    error("wow-addon-tester: " .. self.edition.name .. " has no " .. name
      .. (#like > 0 and ("; did you mean " .. table.concat(like, " or ") .. "?") or "")
      .. " (use client:global(name, value) for something that is not a game API)", 2)
  end
  self.removed[name] = nil
  local fn = value
  if type(value) ~= "function" then fn = function() return value end end
  self:put(name, fn)
  return fn
end

-- Like stub, but also records the arguments of every call. With no value, the current behavior continues.
function Client:spy(name, value)
  local behavior = value
  if behavior == nil then behavior = self:lookup(name) end
  local spy = { calls = {} }
  local fn = behavior
  if type(behavior) ~= "function" then fn = function() return behavior end end
  self:stub(name, function(...)
    spy.calls[#spy.calls + 1] = { n = select("#", ...), ... }
    return fn(...)
  end)
  return spy
end

function Client:lookup(name)
  local space, member = name:match("^([%w_]+)%.([%w_]+)$")
  if not space then return self.env[name] end
  local table_ = self.env[space]
  return table_ and table_[member]
end

-- A global that is not a game API: another addon, a library, a localized string.
function Client:global(name, value)
  self.removed[name] = nil
  self:put(name, value)
  return value
end

-- Makes a global or API absent, as on a client that lacks it.
function Client:remove(name)
  self.removed[name] = true
  self:put(name, nil)
end

-- Errors the game would report. Handlers after a failing one still run.
function Client:fail(where, message)
  message = tostring(message)
  -- Lua skips a metamethod when a userdata meets a number, so the message never names the secret.
  if message:find("userdata", 1, true) then message = "(a secret value from client:secret?) " .. message end
  self.errors[#self.errors + 1] = where .. ": " .. message
end

function Client:call(where, fn, ...)
  local args, count = { ... }, select("#", ...)
  local results = { xpcall(function() return fn(unpack(args, 1, count)) end, debug.traceback) }
  if not results[1] then
    self:fail(where, results[2])
    return nil
  end
  return unpack(results, 2)
end

-- Fires a game event to every frame registered for it.
function Client:fire(event, ...)
  if not self.surface.events[event] and not self.customEvents[event] then
    error("wow-addon-tester: " .. self.edition.name .. " has no event " .. tostring(event)
      .. " (client:declare_event(name) for one the data lacks)", 2)
  end
  local frames = {}
  for _, frame in ipairs(self.objects) do
    local wanted = frame._events and frame._events[event]
    if wanted and (wanted == true or wanted[(...)]) and frame._scripts.OnEvent then frames[#frames + 1] = frame end
  end
  for _, frame in ipairs(frames) do self:call("event " .. event, frame._scripts.OnEvent, frame, event, ...) end
  return #frames
end

function Client:declare_event(name)
  self.customEvents[name] = true
end

local FRAME, SLACK = 1 / 20, 1e-6

-- Runs timers and OnUpdate scripts for `seconds` of game time (0: only what is already due). Time passes in frames
-- while any OnUpdate is listening; a timer set with no delay runs in the next frame, not this one.
function Client:advance(seconds)
  local target = self.clock + (seconds or 0)
  local ran, guard = 0, 0
  local outer = self.advancing
  self.advancing = true
  while true do
    guard = guard + 1
    if guard > 200000 then error("wow-addon-tester: timers never settle (or too long an advance with OnUpdate)", 2) end
    local best
    for index, timer in ipairs(self.timers) do
      if timer.due <= target + SLACK and (not best or timer.due < self.timers[best].due - SLACK
          or (math.abs(timer.due - self.timers[best].due) <= SLACK and timer.id < self.timers[best].id)) then
        best = index
      end
    end
    local due = best and math.max(self.timers[best].due, self.clock) or target
    if self:updating() and due - self.clock > FRAME + SLACK then
      self.clock = self.clock + FRAME
      self:update(FRAME)
    elseif best then
      local timer = table.remove(self.timers, best)
      local step = due - self.clock
      if step > SLACK then
        self.clock = due
        self:update(step)
      end
      if not timer.cancelled then
        ran = ran + 1
        if timer.repeats then
          timer.repeats = timer.repeats - 1
          if timer.repeats > 0 then self:schedule(timer, timer.delay, timer.due) end
        end
        self:call("timer", timer.fn, timer.handle)
      end
    else
      break
    end
  end
  if target - self.clock > SLACK then
    local step = target - self.clock
    self.clock = target
    self:update(step)
  end
  self.advancing = outer
  return ran
end

function Client:flush() return self:advance(0) end

-- from: when the delay starts (a ticker counts from when it was due, so it does not drift).
function Client:schedule(timer, delay, from)
  self.timerId = self.timerId + 1
  timer.id, timer.delay, timer.due = self.timerId, delay, (from or self.clock) + delay
  self.timers[#self.timers + 1] = timer
end

function Client:updating()
  for _, frame in ipairs(self.objects) do
    if frame._scripts.OnUpdate and frame.IsVisible and frame:IsVisible() then return true end
  end
  return false
end

function Client:update(elapsed)
  for _, frame in ipairs(self.objects) do
    if frame._scripts.OnUpdate and frame.IsVisible and frame:IsVisible() then
      self:call("OnUpdate", frame._scripts.OnUpdate, frame, elapsed)
    end
  end
end

-- Enters or leaves combat: the lockdown, the player's combat flag and the events.
function Client:combat(on)
  on = on and true or false
  if on == self.inCombat then return end
  if on then
    self:fire("PLAYER_REGEN_DISABLED")
    self.inCombat = true
  else
    self.inCombat = false
    self:fire("PLAYER_REGEN_ENABLED")
  end
end

-- A value the game will not let an addon read: it can be stored, passed on, joined and formatted (staying secret),
-- but arithmetic, comparison, measuring, indexing and calling raise. type() answers with the hidden type.
-- (Lua cannot trap `if secret then` or `t[secret] = ...`, which the game also refuses for some.)
function Client:secret(value)
  if not self.edition.secrets then
    error("wow-addon-tester: " .. self.edition.name .. " has no secret values", 2)
  end
  return secretOf(value)
end

-- The value behind a secret, for a test's own assertions.
function Client:reveal(value) return reveal(value) end

-- Runs fn as the game's own code would: protected actions are allowed and secrets may be passed anywhere.
function Client:secure(fn, ...)
  self.secureDepth = self.secureDepth + 1
  local results = { pcall(fn, ...) }
  self.secureDepth = self.secureDepth - 1
  if not results[1] then error(results[2], 2) end
  return unpack(results, 2)
end

-- An action add-on code may not take: it does not happen, the game announces it, and client.blocked lists it.
function Client:block(event, what)
  self.blocked[#self.blocked + 1] = what
  if self.surface.events[event] then self:fire(event, self.currentAddon or "UnknownAddon", what) end
end

-- Applies protection and secret rules to a function before add-ons can reach it.
function Client:guard(name, fn)
  if type(fn) ~= "function" then return fn end
  local forbidden = FORBIDDEN[name] or self.surface.protected[name]
  local locked = COMBAT_LOCKED[name]
  local refuses = self.edition.secrets and self.surface.secretsRefused[name] and not TAKES_SECRETS[name]
  if not (forbidden or locked or refuses) then return fn end
  return function(...)
    if self.secureDepth == 0 then
      if refuses and anySecret(...) then error(name .. ": secret values cannot be passed by add-on code", 2) end
      if locked then
        if self.inCombat then
          self:block("ADDON_ACTION_BLOCKED", name)
          return false
        end
      elseif forbidden then
        self:block("ADDON_ACTION_FORBIDDEN", name)
        return
      end
    end
    return fn(...)
  end
end

-- Links a setter to a getter, so that the getter answers with what was set. keys: how many leading arguments say
-- which one is meant (SetRaidTarget(unit, mark): 1). initial: what the getter returns before anything is set.
-- event: fired, with the keys and values, after each set.
function Client:pair(options)
  local keys, values, count = options.keys or 0, {}, nil
  local function slot(...)
    local parts = {}
    for i = 1, keys do parts[i] = tostring((select(i, ...))) end
    return table.concat(parts, "\1")
  end
  self:stub(options.get, function(...)
    local held = values[slot(...)]
    if held then return unpack(held, 1, held.n) end
    return options.initial
  end)
  self:stub(options.set, function(...)
    count = select("#", ...)
    values[slot(...)] = { n = count - keys, select(keys + 1, ...) }
    if options.event then self:fire(options.event, ...) end
    return true
  end)
end

local M = {}

-- options: edition (required), strict (calling an API with no behavior is an error), locale, every_spell.
function M.new(options)
  options = options or {}
  local edition = Editions[options.edition or ""]
  if not edition then
    error("wow-addon-tester: client{ edition = ... } is required: retail, forever, mists, tbc or era", 2)
  end
  local self = setmetatable({
    edition = edition, surface = Surface.get(root, edition.name), strict = options.strict == true,
    locale = options.locale or "enUS", everySpell = options.every_spell == true, removed = {}, unmocked = {}, errors = {}, printed = {}, objects = {},
    timers = {}, timerId = 0, clock = 1000, inCombat = false, secrets = SECRETS, secureDepth = 0, tainted = {},
    customEvents = {}, addons = {}, addonOrder = {}, addonPaths = {}, blocked = {},
  }, Client)
  self.env = makeEnv(self)
  for _, file in ipairs({ "api/lua.lua", "api/system.lua", "api/units.lua", "api/spells.lua", "widgets.lua",
      "loader.lua", "input.lua", "render.lua" }) do
    assert(loadfile(root .. "/" .. file))(Client, self, root)
  end
  for _, setup in ipairs(M.setups) do setup(self) end
  return self
end

M.setups = {}
M.editions = Editions
M.surface = function(edition) return Surface.get(root, edition) end
return M
