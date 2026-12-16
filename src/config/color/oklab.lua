local utils = require "src.config.color.utils"

local oklab = {}

local function cbrt(value)
  if value >= 0 then return value ^ (1 / 3) end
  return -(math.abs(value) ^ (1 / 3))
end

-- sRGB triple (0..255) -> {L, a, b} in OKLab, L in 0..1.
function oklab.fromRgb(r, g, b)
  local red = utils.linearized(r) / 100.0
  local green = utils.linearized(g) / 100.0
  local blue = utils.linearized(b) / 100.0
  local l = cbrt(0.4122214708 * red + 0.5363325363 * green +
    0.0514459929 * blue)
  local m = cbrt(0.2119034982 * red + 0.6806995451 * green +
    0.1073969566 * blue)
  local s = cbrt(0.0883024619 * red + 0.2817188376 * green +
    0.6299787005 * blue)
  return {
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
  }
end

-- sRGB triple -> OKLCH: hue in degrees and chroma.
function oklab.fromRgbToHueChroma(r, g, b)
  local lab = oklab.fromRgb(r, g, b)
  local hue = utils.sanitizeDegrees((math.atan2(lab[3], lab[2]) * 180.0) / math.pi)
  local chroma = math.sqrt(lab[2] * lab[2] + lab[3] * lab[3])
  return hue, chroma
end

-- Linear RGB (0..1) inside the sRGB gamut?
local function inGamut(linear)
  return linear[1] >= 0 and linear[1] <= 1 and linear[2] >= 0 and
    linear[2] <= 1 and linear[3] >= 0 and linear[3] <= 1
end

-- OKLCH (L in 0..1, chroma >= 0, hue in degrees) -> sRGB triple, or nil when
-- the color leaves the sRGB gamut.
local function oklchToLinrgb(lightness, chroma, hueDegrees)
  local hueRadians = (hueDegrees * math.pi) / 180.0
  local a = math.cos(hueRadians) * chroma
  local b = math.sin(hueRadians) * chroma
  -- Undo the Lab mixing, then the cube root from the forward direction.
  local l = lightness + 0.3963377774 * a + 0.2158037573 * b
  local m = lightness - 0.1055613458 * a - 0.0638541728 * b
  local s = lightness - 0.0894841775 * a - 1.2914855480 * b
  l, m, s = l * l * l, m * m * m, s * s * s
  return {
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
  }
end

-- OKLCH -> clamped sRGB triple. Chroma above the gamut limit is reduced
-- (bisected) until the color fits, keeping hue and lightness exact.
function oklab.toRgb(lightness, chroma, hueDegrees)
  local linear = oklchToLinrgb(lightness, chroma, hueDegrees)
  if not inGamut(linear) then
    local low, high = 0.0, chroma
    for _ = 1, 20 do
      local mid = (low + high) / 2.0
      if inGamut(oklchToLinrgb(lightness, mid, hueDegrees)) then
        low = mid
      else
        high = mid
      end
    end
    linear = oklchToLinrgb(lightness, low, hueDegrees)
  end
  return {
    utils.delinearized(linear[1] * 100.0),
    utils.delinearized(linear[2] * 100.0),
    utils.delinearized(linear[3] * 100.0)
  }
end

return oklab
