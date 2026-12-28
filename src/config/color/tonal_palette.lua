-- A tonal palette: constant hue and chroma, varying lightness. Lightness
-- follows the Material 3 "tone" scale: tone t is the CIE L* t lightness,
-- converted to OKLab lightness, so palettes keep M3's lightness
-- relationships while the rest of the math stays simple.
local oklab = require "src.config.color.oklab"
local utils = require "src.config.color.utils"

local tonal_palette = {}

-- M3 tone (0..100) -> OKLab lightness (0..1).
local function lightnessFromTone(tone)
  return (utils.yFromLstar(tone) / 100.0) ^ (1 / 3)
end

function tonal_palette.fromHueAndChroma(hue, chroma)
  local cache = {}
  local self = {hue = hue, chroma = chroma}

  function self:tone(tone)
    local cached = cache[tone]
    if cached then return cached end
    cached = oklab.toRgb(lightnessFromTone(tone), chroma, hue)
    cache[tone] = cached
    return cached
  end

  return self
end

return tonal_palette