-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Frames and regions. A widget has exactly the methods its type has on this edition: a method the game lacks is
-- nil here too. Methods with no behavior below do nothing and are recorded in client.unmocked.
local _, self = ...
local env = self.env

local M = {}
local templates = {}
local KINDS = {}
for kind in pairs(self.surface.widgets) do KINDS[kind:lower()] = kind end

local BACKDROP = { SetBackdrop = true, GetBackdrop = true, SetBackdropColor = true, SetBackdropBorderColor = true,
  GetBackdropColor = true, GetBackdropBorderColor = true, ApplyBackdrop = true }

local meta = {}
meta.__index = function(object, key)
  if type(key) ~= "string" then return nil end
  local kind = rawget(object, "_kind")
  local allowed = self.surface.widgets[kind]
  if (allowed and allowed[key]) or (rawget(object, "_backdropTemplate") and BACKDROP[key]) then
    local method = M[key]
    if method then return self:guardMethod(key, method) end
    local fn = function()
      if self.strict then error("wow-addon-tester: " .. kind .. ":" .. key .. " has no behavior here", 2) end
      self.unmocked[kind .. ":" .. key] = (self.unmocked[kind .. ":" .. key] or 0) + 1
    end
    return fn
  end
end

-- Methods a protected frame may not run from add-on code in combat, and methods that may be handed a secret.
local guarded = {}
function self:guardMethod(name, method)
  if guarded[name] == nil then
    local protects = self.surface.protectedMethods[name] or name == "SetAttribute"
    local takes = not self.edition.secrets or self.surface.secretMethods[name]
    guarded[name] = function(o, ...)
      if self.secureDepth == 0 then
        if not takes then
          for i = 1, select("#", ...) do
            if self.secrets[(select(i, ...))] then
              error(o._kind .. ":" .. name .. "(): secret values cannot be passed by add-on code", 2)
            end
          end
        end
        if protects and self.inCombat and o.IsProtected and M.IsProtected(o) then
          self:block("ADDON_ACTION_BLOCKED", o._kind .. ":" .. name)
          return
        end
      end
      return method(o, ...)
    end
  end
  return guarded[name]
end

-- Protected itself (a secure template), or the parent of something that is.
function M.IsProtected(o)
  if o._protected then return true, true end
  for _, child in ipairs(o._children) do
    if M.IsProtected(child) then return true, false end
  end
  return false, false
end
function M.HasSecretValues(o) return o._secretText ~= nil or o._secretValue ~= nil or o._secretRange ~= nil end
function M.SetToDefaults(o)
  o._text, o._secretText, o._value, o._secretValue, o._secretRange = nil, nil, nil, nil, nil
end

local function new(kind, name, parent)
  -- Internal state is prefixed: a real frame has no readable fields, and add-ons use plain names for their own.
  local object = setmetatable({ _kind = KINDS[kind:lower()] or "Frame", _name = name, _parent = parent, _shown = true,
    _alpha = 1, _scripts = {}, _points = {}, _children = {} }, meta)
  if parent then parent._children[#parent._children + 1] = object end
  self.objects[#self.objects + 1] = object
  if name then rawset(env, name, object) end
  return object
end

function M.GetObjectType(o) return o._kind end
function M.IsObjectType(o, kind) return o._kind == kind end
function M.GetName(o) return o._name end
function M.GetDebugName(o) return o._name or o._kind end
function M.GetParent(o) return o._parent end
function M.SetParent(o, parent)
  if type(parent) == "string" then parent = env[parent] end
  local was = o.IsVisible and o:IsVisible()
  if o._parent then
    for i, child in ipairs(o._parent._children) do
      if child == o then table.remove(o._parent._children, i) break end
    end
  end
  o._parent = parent
  if parent then parent._children[#parent._children + 1] = o end
  if o.IsVisible and o._shown then
    local is = o:IsVisible()
    if was and not is then self.announce(o, "OnHide") elseif is and not was then self.announce(o, "OnShow") end
  end
end
local REGIONS = { Texture = true, FontString = true, Line = true, MaskTexture = true }
local function family(o, regions)
  local out = {}
  for _, child in ipairs(o._children) do
    if (REGIONS[child._kind] == true) == regions then out[#out + 1] = child end
  end
  return out
end
function M.GetChildren(o) return unpack(family(o, false)) end
function M.GetNumChildren(o) return #family(o, false) end
function M.GetRegions(o) return unpack(family(o, true)) end

local function run(o, script, ...)
  local fn = o._scripts[script]
  if fn then self:call(script, fn, o, ...) end
end

local function has(o, script)
  local known = self.surface.handlers[o._kind]
  return not known or next(known) == nil or known[script] == true
end
function M.SetScript(o, script, fn)
  if not has(o, script) then error(o._kind .. ":SetScript(): Doesn't have a \"" .. tostring(script) .. "\" script", 2) end
  o._scripts[script] = fn
end
function M.GetScript(o, script) return o._scripts[script] end
function M.HookScript(o, script, fn)
  local before = o._scripts[script]
  o._scripts[script] = function(...)
    if before then before(...) end
    fn(...)
  end
end
function M.HasScript(o, script) return has(o, script) end

local function known(event)
  if not self.surface.events[event] and not self.customEvents[event] then
    error("Attempt to register unknown event \"" .. tostring(event) .. "\"", 3)
  end
end
function M.RegisterEvent(o, event)
  known(event)
  o._events = o._events or {}
  o._events[event] = true
  return true
end
function M.RegisterUnitEvent(o, event, ...)
  known(event)
  local wanted = {}
  for i = 1, select("#", ...) do wanted[select(i, ...)] = true end
  o._events = o._events or {}
  o._events[event] = wanted
  return true
end
function M.UnregisterEvent(o, event) if o._events then o._events[event] = nil end end
function M.UnregisterAllEvents(o) o._events = nil end
function M.IsEventRegistered(o, event) return o._events ~= nil and o._events[event] ~= nil end

function M.IsShown(o) return o._shown end
function M.IsVisible(o)
  while o do
    if not o._shown then return false end
    o = o._parent
  end
  return true
end
-- OnShow and OnHide fire for the frame and its shown children when what is on screen changes.
local function announce(o, script)
  run(o, script)
  for _, child in ipairs(o._children) do
    if child._shown then announce(child, script) end
  end
end
self.announce = announce
function M.Show(o)
  if o._shown then return end
  o._shown = true
  if o:IsVisible() then announce(o, "OnShow") end
end
function M.Hide(o)
  if not o._shown then return end
  local visible = o:IsVisible()
  o._shown = false
  if visible then announce(o, "OnHide") end
end
function M.SetShown(o, shown)
  if shown then M.Show(o) else M.Hide(o) end
end

function M.SetAttribute(o, name, value)
  o._attributes = o._attributes or {}
  o._attributes[name] = value
  run(o, "OnAttributeChanged", name, value)
end
function M.GetAttribute(o, name) return o._attributes and o._attributes[name] end
function M.SetID(o, id) o._id = id end
function M.GetID(o) return o._id or 0 end

function M.SetAlpha(o, alpha) o._alpha = alpha end
function M.GetAlpha(o) return o._alpha end
function M.GetEffectiveAlpha(o)
  local alpha = 1
  while o do alpha, o = alpha * o._alpha, o._parent end
  return alpha
end
function M.SetScale(o, scale) o._scale = scale end
function M.GetScale(o) return o._scale or 1 end
function M.GetEffectiveScale(o)
  local scale = 1
  while o do scale, o = scale * (o._scale or 1), o._parent end
  return scale
end
function M.SetFrameLevel(o, level) o._level = level end
function M.GetFrameLevel(o) return o._level or (o._parent and M.GetFrameLevel(o._parent) + 1) or 0 end
function M.SetFrameStrata(o, strata) o._strata = strata end
function M.GetFrameStrata(o) return o._strata or (o._parent and M.GetFrameStrata(o._parent)) or "MEDIUM" end
function M.EnableMouse(o, on) o._mouse = on and true or false end
function M.IsMouseEnabled(o) return o._mouse == true end
function M.SetMovable(o, on) o._movable = on and true or false end
function M.IsMovable(o) return o._movable == true end
function M.StartMoving(o)
  if not o._movable then error("Frame is not movable", 2) end
  o._moving = true
end
function M.StartSizing(o) o._sizing = true end
function M.StopMovingOrSizing(o) o._moving, o._sizing = false, false end

local POINTS = { TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
  BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true }
function M.SetPoint(o, point, ...)
  point = type(point) == "string" and point:upper() or point
  if not POINTS[point] then error("Invalid region point " .. tostring(point), 2) end
  local args, count = { ... }, select("#", ...)
  local relative, relativePoint, x, y = o._parent, point, 0, 0
  if type(args[1]) == "number" then
    x, y = args[1], args[2] or 0
  elseif count > 0 then
    relative = args[1]
    if type(relative) == "string" then
      if not env[relative] then error("SetPoint: no region named " .. relative, 2) end
      relative = env[relative]
    end
    if relative == nil then relative = o._parent end
    if relative == o then error("SetPoint: a region cannot anchor to itself", 2) end
    if type(args[2]) == "number" then
      x, y = args[2], args[3] or 0
    else
      relativePoint, x, y = args[2] or point, args[3] or 0, args[4] or 0
    end
  end
  for i, anchor in ipairs(o._points) do
    if anchor[1] == point then table.remove(o._points, i) break end
  end
  o._points[#o._points + 1] = { point, relative, relativePoint, x, y }
end
function M.SetAllPoints(o, relative)
  o._points = {}
  M.SetPoint(o, "TOPLEFT", relative or o._parent, "TOPLEFT", 0, 0)
  M.SetPoint(o, "BOTTOMRIGHT", relative or o._parent, "BOTTOMRIGHT", 0, 0)
end
function M.ClearAllPoints(o) o._points = {} end
function M.GetNumPoints(o) return #o._points end
function M.GetPoint(o, index)
  local anchor = o._points[index or 1]
  if anchor then return unpack(anchor) end
end

-- The game delivers these after layout, so a handler cannot re-enter itself through another frame.
local function resized(o)
  if not o._scripts.OnSizeChanged or o._resizing then return end
  o._resizing = true
  run(o, "OnSizeChanged", o:GetWidth(), o:GetHeight())
  o._resizing = false
end
-- The game announces a size change only when there is one; layout code that sets sizes in the handler relies on it.
function M.SetSize(o, width, height)
  if width == o._width and height == o._height then return end
  o._width, o._height = width, height
  resized(o)
end
function M.SetWidth(o, width) M.SetSize(o, width, o._height) end
function M.SetHeight(o, height) M.SetSize(o, o._width, height) end

-- Where it is, bottom-left origin, as the game reports it. nil when the anchors do not place it.
local function rect(o) return self:rect(o) end
function M.GetWidth(o)
  local r = rect(o)
  return r and r.width or o._width or 0
end
function M.GetHeight(o)
  local r = rect(o)
  return r and r.height or o._height or 0
end
function M.GetSize(o) return M.GetWidth(o), M.GetHeight(o) end
function M.GetLeft(o) local r = rect(o) return r and r.left end
function M.GetRight(o) local r = rect(o) return r and r.left + r.width end
function M.GetBottom(o) local r = rect(o) return r and r.bottom end
function M.GetTop(o) local r = rect(o) return r and r.bottom + r.height end
function M.GetCenter(o)
  local r = rect(o)
  if r then return r.left + r.width / 2, r.bottom + r.height / 2 end
end
function M.GetRect(o)
  local r = rect(o)
  if r then return r.left, r.bottom, r.width, r.height end
end

function M.CreateTexture(o, name) return new("Texture", name, o) end
function M.CreateMaskTexture(o, name) return new("MaskTexture", name, o) end
function M.CreateLine(o, name) return new("Line", name, o) end
local function useFont(o, font)
  if type(font) == "string" then font = env[font] end
  if type(font) == "table" and font._font then
    o._font, o._fontSize, o._flags = font._font, font._fontSize, font._flags
  else
    o._font, o._fontSize, o._flags = "Fonts\\FRIZQT__.TTF", 12, ""
  end
end
function M.CreateFontString(o, name, _, template)
  local out = new("FontString", name, o)
  if template then useFont(out, template) end
  return out
end
function M.CreateAnimationGroup(o, name) return new("AnimationGroup", name, o) end
function M.CreateAnimation(o, kind, name) return new(kind or "Animation", name, o) end

function M.SetText(o, text)
  -- A secret is kept hidden from the add-on; the player sees the value.
  local hidden = self.secrets[text] and text or nil
  if hidden then text = self:reveal(text) end
  if o._kind == "Button" or o._kind == "CheckButton" then
    M.GetFontString(o)._text, M.GetFontString(o)._secretText = text, hidden
    return
  end
  o._secretText = hidden
  if o._kind == "FontString" and text ~= nil and not o._font and not o._fontObject then
    error("FontString:SetText(): Font not set", 2)
  end
  o._text = text ~= nil and tostring(text) or nil
  if o._kind == "EditBox" then run(o, "OnTextChanged", false) end
end
function M.GetText(o)
  if o._kind == "Button" or o._kind == "CheckButton" then
    local label = o._fontString
    return label and (label._secretText or label._text)
  end
  if o._secretText then return o._secretText end
  if o._kind == "EditBox" then return o._text or "" end
  return o._text
end
function M.SetFormattedText(o, pattern, ...) M.SetText(o, string.format(pattern, ...)) end
function M.SetNumber(o, number) M.SetText(o, tostring(number)) end
function M.GetNumber(o) return tonumber(o._text) or 0 end
function M.SetFont(o, font, size, flags) o._font, o._fontSize, o._flags = font, size, flags return true end
function M.GetFont(o) return o._font, o._fontSize, o._flags end
function M.SetFontObject(o, font)
  o._fontObject = font
  local source = type(font) == "string" and env[font] or font
  if type(source) == "table" and source._font then o._font, o._fontSize, o._flags = source._font, source._fontSize, source._flags end
end
function M.GetFontObject(o) return o._fontObject end
function M.SetTextColor(o, r, g, b, a) o._color = { r, g, b, a } end
function M.GetTextColor(o) return unpack(o._color or { 1, 1, 1, 1 }) end
function M.SetJustifyH(o, value) o._justifyH = value end
function M.GetJustifyH(o) return o._justifyH or "CENTER" end
function M.SetJustifyV(o, value) o._justifyV = value end
-- An estimate: half the font size per character.
local function textWidth(o)
  local text = (o._text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  return math.floor(#text * (o._fontSize or 12) / 2)
end
M.GetStringWidth, M.GetUnboundedStringWidth = textWidth, textWidth
function M.GetStringHeight(o) return o._fontSize or 12 end

function M.SetTexture(o, texture) o._texture, o._atlas, o._colorTexture = texture, nil, nil end
function M.GetTexture(o) return o._texture end
function M.SetAtlas(o, atlas) o._atlas, o._texture, o._colorTexture = atlas, nil, nil end
function M.GetAtlas(o) return o._atlas end
function M.SetColorTexture(o, r, g, b, a) o._colorTexture, o._texture, o._atlas = { r, g, b, a }, nil, nil end
function M.SetVertexColor(o, r, g, b, a) o._vertex = { r, g, b, a } end
function M.GetVertexColor(o) return unpack(o._vertex or { 1, 1, 1, 1 }) end
function M.SetTexCoord(o, ...) o._texCoord = { ... } end
function M.GetTexCoord(o) return unpack(o._texCoord or { 0, 0, 0, 1, 1, 0, 1, 1 }) end
function M.SetDesaturated(o, on) o._desaturated = on and true or false end
function M.IsDesaturated(o) return o._desaturated == true end

function M.AddMaskTexture(o, mask)
  o._masks = o._masks or {}
  o._masks[#o._masks + 1] = mask
end
function M.RemoveMaskTexture(o, mask)
  for i, held in ipairs(o._masks or {}) do
    if held == mask then table.remove(o._masks, i) return end
  end
end
function M.GetNumMaskTextures(o) return o._masks and #o._masks or 0 end
function M.GetMaskTexture(o, index) return o._masks and o._masks[index] end

local function part(slot)
  return function(o)
    o[slot] = o[slot] or new("Texture", nil, o)
    return o[slot]
  end
end
for _, which in ipairs({ "Normal", "Pushed", "Highlight", "Disabled", "Checked", "Thumb" }) do
  local slot = "_" .. which:lower() .. "Texture"
  M["Get" .. which .. "Texture"] = part(slot)
  M["Set" .. which .. "Texture"] = function(o, texture) M.SetTexture(part(slot)(o), texture) end
end
function M.GetFontString(o)
  if not o._fontString then
    -- A button's label sits in its middle until the add-on moves it.
    o._fontString = new("FontString", nil, o)
    o._fontString._font, o._fontString._fontSize = "Fonts\\FRIZQT__.TTF", 12
    M.SetPoint(o._fontString, "CENTER", o, "CENTER", 0, 0)
  end
  return o._fontString
end
function M.SetFontString(o, fontString) o._fontString = fontString end
function M.GetTextWidth(o) return o._fontString and o._fontString:GetStringWidth() or 0 end
function M.GetTextHeight(o) return o._fontString and o._fontString:GetStringHeight() or 0 end
function M.Enable(o) o._disabled = false end
function M.Disable(o) o._disabled = true end
function M.SetEnabled(o, on) o._disabled = not on end
function M.IsEnabled(o) return not o._disabled end
function M.RegisterForClicks(o, ...) o._clicks = { ... } end
function M.RegisterForDrag(o, ...) o._drags = { ... } end
function M.Click(o, button)
  if o._disabled then return end
  if o._kind == "CheckButton" then o._checked = not o._checked end
  run(o, "PreClick", button or "LeftButton", false)
  run(o, "OnClick", button or "LeftButton", false)
  run(o, "PostClick", button or "LeftButton", false)
end
function M.SetChecked(o, on) o._checked = on and true or false end
function M.GetChecked(o) return o._checked == true end

function M.SetMinMaxValues(o, low, high)
  o._secretRange = (self.secrets[low] or self.secrets[high]) and { low, high } or nil
  o._low, o._high = self:reveal(low), self:reveal(high)
end
function M.GetMinMaxValues(o)
  if o._secretRange then return o._secretRange[1], o._secretRange[2] end
  return o._low or 0, o._high or 0
end
function M.SetValueStep(o, step) o._step = step end
function M.GetValueStep(o) return o._step or 0 end
function M.SetValue(o, value)
  o._secretValue = self.secrets[value] and value or nil
  value = self:reveal(value)
  if o._low then value = math.max(o._low, math.min(value, o._high)) end
  if value == o._value then return end
  o._value = value
  run(o, "OnValueChanged", value, false)
end
function M.GetValue(o) return o._secretValue or o._value or o._low or 0 end

function M.SetScrollChild(o, child) o._scrollChild = child M.SetParent(child, o) end
function M.GetScrollChild(o) return o._scrollChild end
function M.SetVerticalScroll(o, offset) o._scroll = offset run(o, "OnVerticalScroll", offset) end
function M.GetVerticalScroll(o) return o._scroll or 0 end
function M.GetVerticalScrollRange(o)
  return o._scrollChild and math.max(M.GetHeight(o._scrollChild) - M.GetHeight(o), 0) or 0
end

function M.SetFocus(o)
  if self.focus == o then return end
  if self.focus then M.ClearFocus(self.focus) end
  self.focus = o
  run(o, "OnEditFocusGained")
end
function M.ClearFocus(o)
  if self.focus ~= o then return end
  self.focus = nil
  run(o, "OnEditFocusLost")
end
function M.HasFocus(o) return self.focus == o end
function M.HighlightText(o) o._highlighted = true end
function M.SetCursorPosition(o, at) o._cursorPosition = at end
function M.GetCursorPosition(o) return o._cursorPosition or 0 end

function M.SetOwner(o, owner, anchor) o._owner, o._anchorType, o._lines = owner, anchor, {} end
function M.GetOwner(o) return o._owner end
function M.AddLine(o, text) o._lines = o._lines or {} o._lines[#o._lines + 1] = text end
function M.AddDoubleLine(o, left, right) M.AddLine(o, tostring(left) .. "  " .. tostring(right)) end
function M.ClearLines(o) o._lines = {} end
function M.NumLines(o) return o._lines and #o._lines or 0 end

function M.SetBackdrop(o, backdrop) o._backdrop = backdrop end
function M.GetBackdrop(o) return o._backdrop end
function M.SetBackdropColor(o, r, g, b, a) o._backdropColor = { r, g, b, a } end
function M.SetBackdropBorderColor(o, r, g, b, a) o._borderColor = { r, g, b, a } end

-- Templates an add-on may inherit: each adds the children the game's template has.
local function region(parent, kind, suffix, key)
  local child = new(kind, parent._name and (parent._name .. suffix) or nil, parent)
  if kind == "FontString" then child._font, child._fontSize = "Fonts\\FRIZQT__.TTF", 12 end
  parent[key or suffix] = child
  return child
end
templates.BackdropTemplate = function(o) o._backdropTemplate = true end
templates.UIDropDownMenuTemplate = function(o)
  for _, name in ipairs({ "Left", "Middle", "Right", "Icon" }) do region(o, "Texture", name) end
  region(o, "FontString", "Text")
  region(o, "Button", "Button")
end
templates.InputBoxTemplate = function(o)
  for _, name in ipairs({ "Left", "Middle", "Right" }) do region(o, "Texture", name) end
end
templates.UICheckButtonTemplate = function(o) region(o, "FontString", "Text") end
templates.InterfaceOptionsCheckButtonTemplate = templates.UICheckButtonTemplate
templates.OptionsSliderTemplate = function(o)
  for _, name in ipairs({ "Low", "High", "Text" }) do region(o, "FontString", name) end
end
templates.UIPanelScrollFrameTemplate = function(o)
  local bar = region(o, "Slider", "ScrollBar")
  region(bar, "Button", "ScrollUpButton")
  region(bar, "Button", "ScrollDownButton")
end

-- A template of the add-on's own or one the library lacks: builder(frame) adds its children.
function self:template(name, builder) templates[name] = builder end

rawset(env, "CreateFrame", function(kind, name, parent, template, id)
  if type(kind) ~= "string" or not KINDS[kind:lower()] then
    error("CreateFrame: Unknown frame type '" .. tostring(kind) .. "'", 2)
  end
  if type(parent) == "string" then parent = env[parent] end
  local frame = new(kind, name, parent)
  frame._id = id
  if tostring(template or ""):find("Secure", 1, true) then frame._protected = true end
  for part_ in tostring(template or ""):gmatch("[^,%s]+") do
    if templates[part_] then
      templates[part_](frame)
    else
      self.unmocked["template " .. part_] = (self.unmocked["template " .. part_] or 0) + 1
    end
  end
  return frame
end)
rawset(env, "CreateFont", function(name) return new("Font", name) end)
for _, name in ipairs({ "GameFontNormal", "GameFontNormalSmall", "GameFontNormalLarge", "GameFontHighlight",
    "GameFontHighlightSmall", "GameFontDisable", "GameFontDisableSmall", "ChatFontNormal", "NumberFontNormal",
    "GameTooltipText" }) do
  local font = new("Font", name)
  font._font, font._fontSize, font._flags = "Fonts\\FRIZQT__.TTF", 12, ""
end

local parent = new("Frame", "UIParent")
parent._height = 768
parent._width = math.floor(768 * self.screen[1] / self.screen[2])
new("Frame", "WorldFrame")
local cluster = new("Frame", "MinimapCluster", parent)
cluster:SetSize(192, 192)
cluster:SetPoint("TOPRIGHT")
local minimap = new("Minimap", "Minimap", cluster)
minimap:SetSize(140, 140)
minimap:SetPoint("CENTER")
new("GameTooltip", "GameTooltip", parent)._shown = false
local chat = new("Frame", "DEFAULT_CHAT_FRAME", parent)
chat.AddMessage = function(_, text) self.printed[#self.printed + 1] = tostring(text) end

-- Blizzard's object pools (written in its Lua, so not in the function dumps' behavior).
local function pool(create, reset)
  local active, free, count = {}, {}, 0
  local out = {}
  function out:Acquire()
    local object = table.remove(free)
    local isNew = object == nil
    if isNew then object = create(self) end
    active[object], count = true, count + 1
    return object, isNew
  end
  function out:Release(object)
    if not active[object] then return false end
    active[object], count = nil, count - 1
    free[#free + 1] = object
    if reset then reset(self, object) end
    return true
  end
  function out:ReleaseAll()
    local all = {}
    for object in pairs(active) do all[#all + 1] = object end
    for _, object in ipairs(all) do self:Release(object) end
  end
  function out:IsActive(object) return active[object] == true end
  function out:GetNumActive() return count end
  function out:EnumerateActive() return pairs(active) end
  return out
end

local function hide(_, object)
  object:Hide()
  object:ClearAllPoints()
end
rawset(env, "CreateObjectPool", function(create, reset) return pool(create, reset) end)
rawset(env, "CreateFramePool", function(kind, parent, template, reset)
  return pool(function() return env.CreateFrame(kind, nil, parent, template) end, reset or hide)
end)
rawset(env, "CreateTexturePool", function(parent, layer, subLevel, template, reset)
  return pool(function() return parent:CreateTexture(nil, layer, template, subLevel) end, reset or hide)
end)
rawset(env, "CreateFontStringPool", function(parent, layer, subLevel, template, reset)
  return pool(function() return parent:CreateFontString(nil, layer, template) end, reset or hide)
end)
