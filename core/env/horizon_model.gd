class_name HorizonModel
## What the air at the horizon looks like in today's weather (F-042 slice 6b).
##
## The colour of the horizon is AIRLIGHT: light scattered toward the eye by the air along a
## long, nearly level line of sight. Under a clear sky that air is lit by the sun and by
## the blue sky, and reads pale blue-white. Under a cloud deck it is lit only by the grey
## light that comes through the deck, so it reads the grey of the deck's underside: light
## under thin stratus, dark under nimbostratus. Damp air scatters more (whiter, thicker),
## rain thickens it further.
##
## One answer for three readers, so they cannot disagree:
##   * the distance fog (Environment.fog_light_color and fog_density),
##   * the sky below the horizon line and the haze band above it (sky.gdshader HORIZON),
##   * what distant cloud fades into (clouds_layered's far colour).
##
## Pure and autoload-free. `amount` 0 returns the clear-air values untouched (the identity).
## Display only: nothing the simulation reads comes from here.

## How dark a thick underside of each genus is, as a share of the cloud underside colour.
## MIRROR of the `grey` values in clouds_layered() (core/env/sky_clouds.gdshaderinc); the
## horizon model selftest reads that file and compares.
const GREY := {
	CloudDeck.Genus.ST: 0.62, CloudDeck.Genus.SC: 0.68, CloudDeck.Genus.CU: 0.76,
	CloudDeck.Genus.TCU: 0.46, CloudDeck.Genus.CB: 0.46, CloudDeck.Genus.NS: 0.36,
	CloudDeck.Genus.AC: 0.82, CloudDeck.Genus.AS: 0.66,
}
## MIRROR of cl_opacity() (core/env/sky_clouds_cover.gdshaderinc), low and mid genera.
const OPACITY := {
	CloudDeck.Genus.ST: 0.97, CloudDeck.Genus.SC: 0.98, CloudDeck.Genus.CU: 1.0,
	CloudDeck.Genus.TCU: 1.0, CloudDeck.Genus.CB: 1.0, CloudDeck.Genus.NS: 1.0,
	CloudDeck.Genus.AC: 0.9, CloudDeck.Genus.AS: 0.92,
}
## MIRROR of CL_TW_FIELD_COVER: a broken TCu / Cb deck with cells keeps this share of its cover.
const TOWER_FIELD_COVER := 0.25

## The share of the horizon's air a deck shades, from its opaque cover: little under fair
## cumulus, nearly all from six oktas up.
const SHADE_FROM := 0.1
const SHADE_TO := 0.9
## Rain greys the horizon whatever the cover says (a shower hides the far ground).
const RAIN_SHADE_FROM := 0.2
const RAIN_SHADE_TO := 2.5
## Humidity: the haze whitens and thickens between these relative humidities (aerosol
## swelling takes off above about 60 % RH; Hänel 1976).
const HUMID_FROM := 0.5
const HUMID_TO := 0.95
const HUMID_UNKNOWN := 0.55
## What damp clear air's haze goes toward, and how far.
const HUMID_WHITE := Color(0.90, 0.92, 0.94)
const HUMID_WHITEN := 0.5
## Fog density: x this at full humidity, and x (1 + RAIN_K * mm/h ^ RAIN_P) in rain, capped.
## Visibility in rain falls roughly as R^-0.6..0.7 (Atlas 1953); 13 km clear air here gives
## about 7 km at 4 mm/h and 5 km at 10 mm/h.
const HUMID_DENSITY := 1.3
const DRY_DENSITY := 0.9
const RAIN_K := 0.3
const RAIN_P := 0.7
const DENSITY_CAP := 3.0
## The band of horizon colour above the line: stronger and taller in thick or shaded air.
const BAND_GAIN := 0.6
const BAND_MAX := 0.95
const BAND_HEIGHT_GAIN := 1.0
## The deck's far colour is this share of the cloud underside colour x its grey.
const DECK_AIR := 0.95
## Dusk: the shaded underside's tint (clouds_layered's dusk_shade).
const DUSK_TINT := Color(0.80, 0.72, 0.90)
const NIGHT_HAZE := Color(0.02, 0.015, 0.04)


## How much of its cover a TCu / Cb deck keeps once its towers are drawn as themselves
## (`towers` 0..1). Mirrors cl_tower_field (core/env/sky_clouds_cover.gdshaderinc).
static func tower_field_share(cover: float, towers: float) -> float:
	var closed := smoothstep(0.75, 1.0, cover)
	return lerpf(1.0, lerpf(TOWER_FIELD_COVER, 1.0, closed), clampf(towers, 0.0, 1.0))


## What a deck (CloudDeck.to_uniforms' shape) means for the horizon:
## {cover: opaque cover of the low and mid layers 0..1, grey: underside brightness as a share
## of the underside colour (1 = no deck), high: cover of thin ice cloud above}.
static func deck_summary(uniforms: Dictionary) -> Dictionary:
	# One entry per TYPE in the sky (a layer changing type gives two), lowest first.
	var types := CloudDeck.unpack_layers(uniforms)
	var open := 1.0
	var grey_sum := 0.0
	var w_sum := 0.0
	var high := 0.0
	var lit_above := 1.0
	# From the top slot down, so each layer knows what the layers above take.
	for slot in range(types.size() - 1, -1, -1):
		var ty: Dictionary = types[slot]
		var genus := int(ty["genus"])
		var cover := float(ty["cover"])
		if cover < 0.01 or genus == CloudDeck.Genus.NONE:
			continue
		if not OPACITY.has(genus):
			high = maxf(high, cover)
			lit_above *= 1.0 - cover * 0.3
			continue
		var thick_km := maxf((float(ty["top"]) - float(ty["base"])) * 0.001, 0.05)
		var cellular: bool = genus in [CloudDeck.Genus.CU, CloudDeck.Genus.TCU, CloudDeck.Genus.CB,
			CloudDeck.Genus.SC, CloudDeck.Genus.AC]
		var c := cover
		if genus in [CloudDeck.Genus.TCU, CloudDeck.Genus.CB]:
			c = cover * tower_field_share(cover, float(ty["towers"]))
		# clouds_layered: depth = thick x (cover, or 0.5 + 0.5 cover for cells) x thin.
		var depth := thick_km * (0.5 + 0.5 * c if cellular else c)
		if genus == CloudDeck.Genus.AC:
			depth *= 0.4
		var dark := 1.0 - exp(-2.0 * depth)
		var under := lerpf(1.0, float(GREY[genus]), dark) * (0.8 + 0.2 * lit_above)
		var a := c * float(OPACITY[genus])
		grey_sum += under * a
		w_sum += a
		open *= 1.0 - a
		lit_above *= 1.0 - a * 0.6
	return {
		"cover": clampf(1.0 - open, 0.0, 1.0),
		"grey": clampf(grey_sum / w_sum, 0.0, 1.0) if w_sum > 1e-4 else 1.0,
		"high": clampf(high, 0.0, 1.0),
	}


## 0..1: how damp the air reads (0 at 50 % RH, 1 at 95 %). NAN = unknown = a middling day.
static func humid_amount(rh01: float) -> float:
	var rh := rh01 if is_finite(rh01) else HUMID_UNKNOWN
	return smoothstep(HUMID_FROM, HUMID_TO, clampf(rh, 0.0, 1.0))


## The share of the horizon's air in shade: from the opaque cover, or from rain.
static func shade_amount(cover: float, rain_mmh: float) -> float:
	var s := smoothstep(SHADE_FROM, SHADE_TO, clampf(cover, 0.0, 1.0))
	var r := rain_mmh if is_finite(rain_mmh) else 0.0
	return maxf(s, smoothstep(RAIN_SHADE_FROM, RAIN_SHADE_TO, maxf(r, 0.0)))


static func density_mult(humid: float, rain_mmh: float) -> float:
	var r := maxf(rain_mmh, 0.0) if is_finite(rain_mmh) else 0.0
	var m := lerpf(DRY_DENSITY, HUMID_DENSITY, clampf(humid, 0.0, 1.0))
	m *= 1.0 + RAIN_K * pow(r, RAIN_P)
	return clampf(m, DRY_DENSITY, DENSITY_CAP)


## How far the deck's air is pulled from the cloud underside's colour toward neutral grey.
const DECK_NEUTRAL := 0.45


## The grey of the air under a deck, in the game's display (sRGB) colours.
## `under_color` = the sky material's cloud underside colour; grey = deck_summary's.
static func deck_air_color(under_color: Color, grey: float, twilight: float, night: float) -> Color:
	var lin := under_color.srgb_to_linear()
	var k := clampf(grey, 0.0, 1.0) * DECK_AIR
	# The air under a deck is greyer than the cloud's own underside (the underside colour is a
	# little lavender): pulled DECK_NEUTRAL of the way to neutral at the same brightness.
	var lum := lin.get_luminance()
	lin = Color(lerpf(lin.r, lum, DECK_NEUTRAL), lerpf(lin.g, lum, DECK_NEUTRAL), lerpf(lin.b, lum, DECK_NEUTRAL))
	var c := Color(lin.r * k, lin.g * k, lin.b * k).linear_to_srgb()
	# A deck the sun has left goes grey-violet, then takes the night.
	c = c.lerp(Color(c.r * DUSK_TINT.r, c.g * DUSK_TINT.g, c.b * DUSK_TINT.b), clampf(twilight, 0.0, 1.0) * 0.8)
	c = c.lerp(NIGHT_HAZE, clampf(night, 0.0, 1.0))
	c.a = 1.0
	return c


## The horizon for these conditions. Input keys:
##   clear_haze  Color  the clean-air haze for this hour (day / twilight / night already in it)
##   under_color Color  the cloud underside colour the sky draws with
##   deck        Dictionary  CloudDeck.to_uniforms' shape ({} = no deck known)
##   rh          float  relative humidity 0..1 (NAN = unknown)
##   rain_mmh    float  rain rate
##   twilight    float  0..1, night float 0..1
##   amount      float  0..1, the player's "Horizon follows the weather"
## Output: {haze_color, air (0..1: how far distant cloud and the low sky take haze_color),
##   density_mult, band_mult, band_height_mult, shade, grey, humid}.
static func resolve(inp: Dictionary) -> Dictionary:
	var clear: Color = inp.get("clear_haze", Color(0.68, 0.78, 0.94))
	var amount := clampf(float(inp.get("amount", 1.0)), 0.0, 1.0)
	var out := {
		"haze_color": clear, "air": 0.0, "density_mult": 1.0, "band_mult": 1.0,
		"band_height_mult": 1.0, "shade": 0.0, "grey": 1.0, "humid": 0.0,
	}
	if amount <= 0.0:
		return out
	var twilight := clampf(float(inp.get("twilight", 0.0)), 0.0, 1.0)
	var night := clampf(float(inp.get("night", 0.0)), 0.0, 1.0)
	var rain := float(inp.get("rain_mmh", 0.0))
	if not is_finite(rain):
		rain = 0.0
	var deck: Dictionary = inp.get("deck", {})
	var ds := deck_summary(deck)
	var shade := shade_amount(float(ds["cover"]), rain)
	var grey := float(ds["grey"])
	if float(ds["cover"]) < 0.05 and shade > 0.0:
		# Rain with no deck known: an ordinary rain-cloud grey.
		grey = 0.55
	var humid := humid_amount(float(inp.get("rh", NAN)))
	var day := 1.0 - night
	# Clear air: damp air's haze is whiter; a thin ice veil above whitens it a little too.
	var whiten := clampf(HUMID_WHITEN * humid + 0.25 * float(ds["high"]), 0.0, 0.7) * day * (1.0 - 0.6 * twilight)
	var clear_wx := clear.lerp(HUMID_WHITE, whiten)
	var under: Color = inp.get("under_color", Color(0.83, 0.83, 0.94))
	var deck_air := deck_air_color(under, grey, twilight, night)
	var haze := clear_wx.lerp(deck_air, shade)
	out["haze_color"] = clear.lerp(haze, amount)
	out["air"] = shade * amount
	out["density_mult"] = lerpf(1.0, density_mult(humid, rain), amount)
	var thick := maxf(humid * 0.7, shade)
	out["band_mult"] = lerpf(1.0, 1.0 + BAND_GAIN * thick, amount)
	out["band_height_mult"] = lerpf(1.0, 1.0 + BAND_HEIGHT_GAIN * thick, amount)
	out["shade"] = shade
	out["grey"] = grey
	out["humid"] = humid
	return out


## The band's strength once the weather has had its say (never past BAND_MAX, and never
## conjured from a band the player switched off).
static func band_strength(user_band: float, mult: float) -> float:
	if user_band <= 0.001:
		return 0.0
	return clampf(user_band * mult, 0.0, BAND_MAX)
