-- sRGB, linear RGB and L* helpers shared by the color math: the sRGB
-- transfer functions, L* <-> Y conversion and hex formatting.
local utils = {}

function utils.sanitizeDegrees(degrees)
  degrees = degrees % 360.0
  if degrees < 0 then degrees = degrees + 360.0 end
  return degrees
end

-- 0..255 sRGB component -> 0..100 linear RGB
function utils.linearized(component)
  local normalized = component / 255.0
  if normalized <= 0.040449936 then
    return normalized / 12.92 * 100.0
  end
  return ((normalized + 0.055) / 1.055) ^ (2.4) * 100.0
end

-- 0..100 linear RGB component -> 0..255 sRGB, rounded and clamped
function utils.delinearized(component)
  local normalized = component / 100.0
  local value = 0.0
  if normalized <= 0.0031308 then
    value = normalized * 12.92
  else
    value = 1.055 * (normalized ^ (1.0 / 2.4)) - 0.055
  end
  return math.min(255, math.max(0, math.floor(value * 255.0 + 0.5)))
end

local function labF(t)
  local e = 216.0 / 24389.0
  local kappa = 24389.0 / 27.0
  if t > e then return (t) ^ (1.0 / 3.0) end
  return (kappa * t + 16) / 116
end

local function labInvf(ft)
  local e = 216.0 / 24389.0
  local kappa = 24389.0 / 27.0
  local ft3 = ft * ft * ft
  if ft3 > e then return ft3 end
  return (116 * ft - 16) / kappa
end

-- L* (CIE lightness) <-> Y (relative luminance, 0..100).
function utils.lstarFromY(y)
  return labF(y / 100.0) * 116.0 - 16.0
end

function utils.yFromLstar(lstar)
  return 100.0 * labInvf((lstar + 16.0) / 116.0)
end

-- L* of an sRGB triple.
function utils.lstarFromRgb(r, g, b)
  local red = utils.linearized(r)
  local green = utils.linearized(g)
  local blue = utils.linearized(b)
  local y = 0.2126 * red + 0.7152 * green + 0.0722 * blue
  return utils.lstarFromY(y)
end

function utils.hexToRgb(hex)
  local r, g, b = tostring(hex or ""):match("^#?(%x%x)(%x%x)(%x%x)$")
  if not r then return {0, 0, 0} end
  return {tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)}
end

function utils.rgbToHex(rgb)
  return string.format("#%02X%02X%02X", rgb[1], rgb[2], rgb[3])
end

return utils