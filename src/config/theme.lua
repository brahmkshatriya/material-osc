local utils = require "src.config.color.utils"
local oklab = require "src.config.color.oklab"
local tonal_palette = require "src.config.color.tonal_palette"

local theme = {}

theme.accent_default = "#00bbff"
theme.primary_chroma, theme.neutral_chroma, theme.variant_chroma =
  0.060, 0.022, 0.032
theme.tint_threshold = 0.02
theme.error_hue, theme.error_chroma = 25.0, 0.102
theme.warning_hue, theme.warning_chroma = 60.0, 0.16
theme.warning_tone = 70.0

theme.colors = {}

local function seedRgb(value)
  local hex = type(value) == "string" and value:match("^#?(%x%x%x%x%x%x)$")
  if not hex then return nil end
  return utils.hexToRgb(hex)
end

function theme.refresh(opts)
  local seed = seedRgb(opts and opts.accent_color) or
    utils.hexToRgb(theme.accent_default)
  local hue, seedChroma = oklab.fromRgbToHueChroma(
    seed[1], seed[2], seed[3])
  local tone = utils.lstarFromRgb(seed[1], seed[2], seed[3])
  local primaryChroma, neutralChroma, variantChroma = 0.0, 0.0, 0.0
  if seedChroma >= theme.tint_threshold then
    primaryChroma = theme.primary_chroma
    neutralChroma = theme.neutral_chroma
    variantChroma = theme.variant_chroma
  end
  local primary = tonal_palette.fromHueAndChroma(hue, primaryChroma)
  local neutral = tonal_palette.fromHueAndChroma(hue, neutralChroma)
  local variant = tonal_palette.fromHueAndChroma(hue, variantChroma)
  local error =
    tonal_palette.fromHueAndChroma(theme.error_hue, theme.error_chroma)
  local warning =
    tonal_palette.fromHueAndChroma(theme.warning_hue, theme.warning_chroma)
  -- Content on top of the accent follows whichever ink contrasts with it.
  local onAccent = tone > 60 and primary:tone(20) or primary:tone(90)

  theme.colors.accent = utils.rgbToHex(seed)
  theme.colors.on_accent = utils.rgbToHex(onAccent)
  -- M3 dark surfaces: background and surface share tone 10, elevated panels
  -- step up to 16, secondary containers come from the variant palette.
  theme.colors.background = utils.rgbToHex(neutral:tone(10))
  theme.colors.surface = utils.rgbToHex(neutral:tone(10))
  theme.colors.surface_1 = utils.rgbToHex(neutral:tone(16))
  theme.colors.surface_variant = utils.rgbToHex(variant:tone(30))
  theme.colors.text = utils.rgbToHex(neutral:tone(90))
  theme.colors.secondary_text = utils.rgbToHex(variant:tone(80))
  theme.colors.track = utils.rgbToHex(neutral:tone(20))
  theme.colors.warning = utils.rgbToHex(warning:tone(theme.warning_tone))
  theme.colors.error = utils.rgbToHex(error:tone(80))
  return theme.colors
end

return theme
