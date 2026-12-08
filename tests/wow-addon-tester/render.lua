-- Copyright 2018-2026 Preston A. Elder <prez@neuromancy.net>. Released under a modified MIT license (MIT + Attribution); see the LICENSE file for details.

-- Where frames are, and a drawing of them (SVG). Sizes of text are estimates; no game art is drawn. For pictures
-- with the game's fonts and textures, use Addon Mockery Forever.
local _, self = ...

local X = { LEFT = 0, CENTER = 0.5, RIGHT = 1 }
local Y = { BOTTOM = 0, CENTER = 0.5, TOP = 1 }

local function parts(point)
  local x, y = "CENTER", "CENTER"
  if point:find("LEFT") then x = "LEFT" elseif point:find("RIGHT") then x = "RIGHT" end
  if point:find("TOP") then y = "TOP" elseif point:find("BOTTOM") then y = "BOTTOM" end
  return X[x], Y[y]
end

-- { left, bottom, width, height } with a bottom-left origin, or nil when the anchors do not place the object.
function self:rect(object, seen, memo)
  if object == self.env.UIParent or object == self.env.WorldFrame then
    local screen = self.env.UIParent
    return { left = 0, bottom = 0, width = screen._width, height = screen._height }
  end
  if #object._points == 0 then return nil end
  seen, memo = seen or {}, memo or {}
  -- Anchored by two corners, a frame asks for its parent twice: without the memo that doubles at every level.
  if memo[object] ~= nil then return memo[object] or nil end
  if seen[object] then return nil end
  seen[object] = true
  local across, up = {}, {}
  for _, anchor in ipairs(object._points) do
    local point, relative, relativePoint, x, y = unpack(anchor)
    local base = relative and self:rect(relative, seen, memo) or (not relative and self:rect(self.env.UIParent))
    if not base then
      seen[object], memo[object] = nil, false
      return nil
    end
    local fx, fy = parts(point)
    local rx, ry = parts(relativePoint)
    across[fx] = base.left + base.width * rx + x
    up[fy] = base.bottom + base.height * ry + y
  end
  seen[object] = nil
  local isText = object._kind == "FontString"
  local function axis(known, size, fallback)
    if known[0] and known[1] then return known[0], known[1] - known[0] end
    size = size or (isText and fallback) or 0
    if known[0] then
      if known[0.5] then return known[0], (known[0.5] - known[0]) * 2 end
      return known[0], size
    end
    if known[1] then
      if known[0.5] then return known[0.5] * 2 - known[1], (known[1] - known[0.5]) * 2 end
      return known[1] - size, size
    end
    return known[0.5] - size / 2, size
  end
  local left, width = axis(across, object._width, isText and object:GetStringWidth())
  local bottom, height = axis(up, object._height, isText and (object._fontSize or 12))
  memo[object] = { left = left, bottom = bottom, width = width, height = height }
  return memo[object]
end

local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7,
  TOOLTIP = 8 }

local function color(c, fallback)
  if not c then return fallback, 1 end
  local function byte(v) return math.floor(math.max(0, math.min(v or 0, 1)) * 255 + 0.5) end
  return string.format("rgb(%d,%d,%d)", byte(c[1]), byte(c[2]), byte(c[3])), c[4] or 1
end

local function escape(text)
  return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-- The visible screen as an SVG string. options: background (color), crop (false for the whole screen).
function self:svg(options)
  options = options or {}
  local items = {}
  for index, object in ipairs(self.objects) do
    if object ~= self.env.UIParent and object.IsVisible and object:IsVisible() then
      local r = self:rect(object)
      if r and r.width > 0 and r.height > 0 then
        local frame = object
        while frame._parent and (frame._kind == "Texture" or frame._kind == "FontString") do frame = frame._parent end
        local layer = object._kind == "FontString" and 2 or object._kind == "Texture" and 1 or 0
        items[#items + 1] = { object = object, rect = r, index = index,
          key = (STRATA[frame:GetFrameStrata()] or 3) * 1e6 + frame:GetFrameLevel() * 10 + layer }
      end
    end
  end
  table.sort(items, function(a, b)
    if a.key ~= b.key then return a.key < b.key end
    return a.index < b.index
  end)
  local screen = self.env.UIParent
  local left, top, right, bottom = screen._width, screen._height, 0, 0
  local body = {}
  for _, item in ipairs(items) do
    local object, r = item.object, item.rect
    local x, y = r.left, screen._height - r.bottom - r.height
    -- Regions have no GetEffectiveAlpha of their own.
    local alpha, at = 1, object
    while at do alpha, at = alpha * at._alpha, at._parent end
    local drawn
    local function add(line, ...)
      body[#body + 1] = string.format(line, ...)
      drawn = true
    end
    if object._backdrop then
      local fill, fillAlpha = color(object._backdropColor, "rgb(20,20,28)")
      local edge, edgeAlpha = color(object._borderColor, "rgb(150,150,160)")
      add('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" fill-opacity="%.2f" stroke="%s" stroke-opacity="%.2f"/>',
        x, y, r.width, r.height, fill, fillAlpha * alpha, edge, edgeAlpha * alpha)
    elseif object._kind == "Texture" and object._colorTexture then
      local fill, fillAlpha = color(object._colorTexture)
      add('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" fill-opacity="%.2f"/>',
        x, y, r.width, r.height, fill, fillAlpha * alpha)
    elseif object._kind == "Texture" and (object._texture or object._atlas) then
      local fill, fillAlpha = color(object._vertex, "rgb(90,100,130)")
      add('<rect x="%.1f" y="%.1f" width="%.1f" height="%.1f" fill="%s" fill-opacity="%.2f"><title>%s</title></rect>',
        x, y, r.width, r.height, fill, 0.6 * fillAlpha * alpha, escape(tostring(object._texture or object._atlas)))
    elseif object._kind == "FontString" or object._kind == "EditBox" then
      local text = object._text
      if text and text ~= "" then
        local size = object._fontSize or 12
        local fill, fillAlpha = color(object._color, "rgb(255,255,255)")
        add('<text x="%.1f" y="%.1f" font-family="sans-serif" font-size="%d" fill="%s" fill-opacity="%.2f">%s</text>',
          x, y + r.height / 2 + size * 0.35, size, fill, fillAlpha * alpha,
          escape((text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))))
      end
    end
    if drawn then
      left, top = math.min(left, x), math.min(top, y)
      right, bottom = math.max(right, x + r.width), math.max(bottom, y + r.height)
    end
  end
  if options.crop == false or right <= left then left, top, right, bottom = 0, 0, screen._width, screen._height end
  left, top, right, bottom = left - 8, top - 8, right + 8, bottom + 8
  return string.format('<svg xmlns="http://www.w3.org/2000/svg" viewBox="%.1f %.1f %.1f %.1f" width="%.0f" height="%.0f">'
    .. '<rect x="%.1f" y="%.1f" width="100%%" height="100%%" fill="%s"/>\n%s\n</svg>\n',
    left, top, right - left, bottom - top, right - left, bottom - top, left, top,
    options.background or "#3b4a33", table.concat(body, "\n"))
end

function self:screenshot(path, options)
  local handle = assert(io.open(path, "wb"))
  handle:write(self:svg(options))
  handle:close()
  return path
end
