-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- What a player does: look at the screen, click, type, hover, drag.
local _, self = ...

local function shownText(object)
  if object._kind ~= "FontString" and object._kind ~= "EditBox" then return nil end
  if not object._text or object._text == "" or not object:IsVisible() then return nil end
  local at = object
  while at do
    if at._alpha == 0 then return nil end
    at = at._parent
  end
  return (object._text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- Every text on screen, in creation order.
function self:texts()
  local out = {}
  for _, object in ipairs(self.objects) do
    local text = shownText(object)
    if text then out[#out + 1] = text end
  end
  return out
end

-- The visible objects matching every given field of { text =, name =, kind = }.
function self:find_all(query)
  local out = {}
  for _, object in ipairs(self.objects) do
    if (not query.kind or object._kind == query.kind) and (not query.name or object._name == query.name)
        and (not query.text or shownText(object) == query.text) and object.IsVisible and object:IsVisible() then
      out[#out + 1] = object
    end
  end
  return out
end

-- The one visible match; an error that lists what is on screen if there is none.
function self:find(query)
  local found = self:find_all(query)[1]
  if found then return found end
  local texts = self:texts()
  error("wow-addon-tester: nothing visible matches " .. (query.text or query.name or query.kind or "?")
    .. "; on screen: " .. table.concat(texts, " | ", 1, math.min(#texts, 40)), 2)
end

-- The frame a click on a region lands on: the nearest ancestor that reacts to clicks.
local function clickable(object)
  while object do
    if object._scripts.OnClick or object._scripts.OnMouseDown or object._scripts.OnMouseUp then return object end
    object = object._parent
  end
end

local function target(client, what)
  if type(what) == "string" then what = client:find({ text = what }) end
  return what
end

-- Whether the frame asked for this button's clicks: only the left one unless RegisterForClicks said otherwise.
local function takes(object, button)
  if not object._clicks then return button == "LeftButton" end
  for _, wanted in ipairs(object._clicks) do
    if wanted == "AnyUp" or wanted == "AnyDown" or wanted == button .. "Up" or wanted == button .. "Down" then
      return true
    end
  end
  return false
end

function self:click(what, button)
  button = button or "LeftButton"
  local object = clickable(target(self, what))
  if not object or not object:IsVisible() then error("wow-addon-tester: nothing there reacts to a click", 2) end
  if object._disabled then error("wow-addon-tester: that button is disabled", 2) end
  if object._scripts.OnMouseDown then self:call("OnMouseDown", object._scripts.OnMouseDown, object, button) end
  if object._scripts.OnMouseUp then self:call("OnMouseUp", object._scripts.OnMouseUp, object, button) end
  if (object._scripts.OnClick or object._kind == "CheckButton") and takes(object, button) then object:Click(button) end
end

function self:type_into(editbox, text, enter)
  if not editbox:IsVisible() then error("wow-addon-tester: that edit box is not visible", 2) end
  editbox:SetFocus()
  editbox._text = text
  if editbox._scripts.OnTextChanged then self:call("OnTextChanged", editbox._scripts.OnTextChanged, editbox, true) end
  if enter and editbox._scripts.OnEnterPressed then
    self:call("OnEnterPressed", editbox._scripts.OnEnterPressed, editbox)
  end
end

local function listener(client, what, script)
  local object = target(client, what)
  while object and not object._scripts[script] do object = object._parent end
  return object
end

function self:hover(what)
  local object = listener(self, what, "OnEnter")
  if not object then error("wow-addon-tester: nothing there has an OnEnter script", 2) end
  self:call("OnEnter", object._scripts.OnEnter, object)
  return object
end

function self:unhover(what)
  local object = listener(self, what, "OnLeave")
  if object then self:call("OnLeave", object._scripts.OnLeave, object) end
end

-- Presses on a frame, moves the cursor by (dx, dy) screen pixels and releases.
function self:drag(what, dx, dy, button)
  button = button or "LeftButton"
  local object = target(self, what)
  while object and not (object._scripts.OnDragStart or object._scripts.OnMouseDown) do object = object._parent end
  if not object then error("wow-addon-tester: nothing there can be dragged", 2) end
  local scripts = object._scripts
  local registered = false
  for _, wanted in ipairs(object._drags or {}) do registered = registered or wanted == button end
  if scripts.OnDragStart and not registered and not scripts.OnMouseDown then
    error("wow-addon-tester: that frame did not RegisterForDrag(\"" .. button .. "\")", 2)
  end
  if scripts.OnMouseDown then self:call("OnMouseDown", scripts.OnMouseDown, object, button) end
  if scripts.OnDragStart and registered then self:call("OnDragStart", scripts.OnDragStart, object, button) end
  self.cursor = { self.cursor[1] + dx, self.cursor[2] + dy }
  self:advance(0.05)
  if scripts.OnDragStop and registered then self:call("OnDragStop", scripts.OnDragStop, object) end
  if scripts.OnMouseUp then self:call("OnMouseUp", scripts.OnMouseUp, object, button) end
end
