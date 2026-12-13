class_name AquaticLife
extends RefCounted

## Algae and water plants as a property of WATER (not props, not scatter).
## A water body carries one record:
##   {algae 0..1, tint "green" | "bluegreen", mat <kind>, cover 0..1, seasonal}
## `algae` is the phytoplankton in the water itself (it tints the water and
## shortens how far you see into it); `mat` is what floats on top (duckweed,
## azolla, water lettuce, lily pads, filamentous algae) and `cover` the share
## of the surface it covers at the height of its season. The water shaders
## draw both (core/water/water_life.gdshaderinc, the mirror of this file);
## AquaticRuntime paints the records into one world-space map they read.
##
## The amounts are PEAK values: `seasonal` scales them by the time of year
## (season_vec) and the latitude (SeasonModel.seasonality_strength: none in
## the tropics, full by 35 degrees). Nothing here moves water or makes mass:
## a culture node on the graph (an Azolla pond) owns its growth; this only
## says what the water looks like.
##
## Pure and static (loads under --script).

const KIND_NONE := "none"
const KIND_DUCKWEED := "duckweed"
const KIND_AZOLLA := "azolla"
const KIND_LETTUCE := "water_lettuce"
const KIND_LILY := "lily_pads"
const KIND_FILAMENT := "filamentous"
## Shader index = position here (water_life.gdshaderinc LIFE_* constants).
const KINDS := [KIND_NONE, KIND_DUCKWEED, KIND_AZOLLA, KIND_LETTUCE, KIND_LILY, KIND_FILAMENT]
const KIND_LABELS := {
	KIND_NONE: "Nothing floating",
	KIND_DUCKWEED: "Duckweed (Lemna)",
	KIND_AZOLLA: "Azolla (water fern)",
	KIND_LETTUCE: "Water lettuce (Pistia)",
	KIND_LILY: "Water lilies (Nymphaea)",
	KIND_FILAMENT: "Filamentous algae (blanket weed)",
}
## Which season curve a kind follows: 1 floating plants, 2 lilies, 3 filamentous.
const KIND_SEASON := {
	KIND_NONE: 1, KIND_DUCKWEED: 1, KIND_AZOLLA: 1, KIND_LETTUCE: 1,
	KIND_LILY: 2, KIND_FILAMENT: 3,
}

const TINT_GREEN := "green"
const TINT_BLUEGREEN := "bluegreen"
const TINTS := [TINT_GREEN, TINT_BLUEGREEN]

## Named algae levels for the UI: [algae, words].
const ALGAE_LEVELS := [
	[0.0, "Clear (no bloom)"],
	[0.25, "A little green"],
	[0.5, "Green"],
	[0.75, "Algal bloom"],
	[1.0, "Pea soup"],
]

## Chlorophyll-a scale: algae 0 = 2 ug/L (oligotrophic), 1 = 200 ug/L
## (a hypertrophic bloom), geometric between. Mirrored by the shader.
const CHL_MIN_UGL := 2.0
const CHL_SPAN := 100.0

## Carlson 1977 trophic state index (Limnol. Oceanogr. 22:361):
##   TSI(Chl) = 9.81 ln(Chl) + 30.6,  TSI(SD) = 60 - 14.41 ln(SD).
const TSI_CHL_A := 9.81
const TSI_CHL_B := 30.6
const TSI_SD_A := 14.41
const TSI_SD_B := 60.0
## Poole & Atkins 1929: diffuse attenuation Kd ~ 1.7 / Secchi depth.
const POOLE_ATKINS := 1.7

## Map texel layout (RGBA8): R algae, G cover,
## B (kind + 8 * tint + 16 * fixed + 0.5) / 32 (fixed = not seasonal),
## A 1 where a body is painted.
const KIND_SLOTS := 8.0
const B_SLOTS := 32.0


static func kind_index(kind: String) -> int:
	var i := KINDS.find(str(kind))
	return maxi(i, 0)


static func kind_of_index(i: int) -> String:
	return str(KINDS[clampi(i, 0, KINDS.size() - 1)])


static func tint_index(tint: String) -> int:
	return 1 if str(tint) == TINT_BLUEGREEN else 0


## A record with every key, clamped. Unknown kinds are "none".
static func resolve(rec: Variant) -> Dictionary:
	var r: Dictionary = rec if rec is Dictionary else {}
	var kind := str(r.get("mat", KIND_NONE))
	if not KINDS.has(kind):
		kind = KIND_NONE
	var tint := str(r.get("tint", TINT_GREEN))
	if not TINTS.has(tint):
		tint = TINT_GREEN
	var algae := clampf(_num(r.get("algae", 0.0)), 0.0, 1.0)
	var cover := clampf(_num(r.get("cover", 0.0)), 0.0, 1.0)
	if kind == KIND_NONE:
		cover = 0.0
	return {"algae": algae, "tint": tint, "mat": kind, "cover": cover,
		"seasonal": bool(r.get("seasonal", true))}


## True when the record changes nothing (clear water, nothing floating).
static func is_blank(rec: Variant) -> bool:
	var r := resolve(rec)
	return float(r["algae"]) <= 0.0005 and float(r["cover"]) <= 0.0005


static func _num(v: Variant) -> float:
	var f := float(v) if (v is float or v is int) else 0.0
	return f if is_finite(f) else 0.0


# --- optics -----------------------------------------------------------------

## Chlorophyll-a (ug/L) for an algae level 0..1.
static func chlorophyll_ugl(algae: float) -> float:
	return CHL_MIN_UGL * pow(CHL_SPAN, clampf(algae, 0.0, 1.0))


## Secchi depth (m) for a chlorophyll (Carlson's two indices set equal).
static func secchi_m(chl_ugl: float) -> float:
	var tsi := TSI_CHL_A * log(maxf(chl_ugl, 0.01)) + TSI_CHL_B
	return exp((TSI_SD_B - tsi) / TSI_SD_A)


## The extra attenuation (1/m) the algae add over the clearest water: 0 at
## algae 0. The shader spreads it over r, g, b (chlorophyll absorbs blue and
## red, passes green).
static func extra_kd(algae: float) -> float:
	var kd := POOLE_ATKINS / secchi_m(chlorophyll_ugl(algae))
	var kd0 := POOLE_ATKINS / secchi_m(CHL_MIN_UGL)
	return maxf(kd - kd0, 0.0)


# --- seasons ----------------------------------------------------------------

## 0..1 warmth of the water through the year in the northern frame (doy as
## SeasonModel.to_nh_doy gives it): coldest late January, warmest mid August
## (water lags the air by about three weeks).
static func water_warmth(nh_doy: float) -> float:
	return 0.5 - 0.5 * cos(TAU * (nh_doy - 40.0) / 365.0)


## Season multipliers (x algae, y floating plants, z lilies, w filamentous),
## each 1 in the tropics and in high summer. Estimates for the look:
## - algae: a quarter of the summer bloom in winter;
## - duckweed, azolla, water lettuce: about an eighth in winter (they sink
##   as turions or die back), full from early summer;
## - lily pads: none in winter, leaves up from late spring;
## - filamentous algae: a late-spring peak (late May), a fifth otherwise.
static func season_vec(doy: int, latitude: float) -> Vector4:
	var s := SeasonModel.seasonality_strength(latitude)
	var d := SeasonModel.to_nh_doy(doy, latitude)
	var w := water_warmth(d)
	var algae := 0.25 + 0.75 * w
	var floating := 0.12 + 0.88 * smoothstep(0.15, 0.6, w)
	var lily := smoothstep(0.25, 0.65, w)
	var dd := fposmod(d - 145.0 + 182.5, 365.0) - 182.5
	var fil := 0.2 + 0.8 * exp(-pow(dd / 45.0, 2.0))
	return Vector4(lerpf(1.0, algae, s), lerpf(1.0, floating, s), lerpf(1.0, lily, s), lerpf(1.0, fil, s))


## The amounts drawn on a day: {algae, cover, mat, tint}.
static func effective(rec: Variant, doy: int, latitude: float) -> Dictionary:
	var r := resolve(rec)
	var a := float(r["algae"])
	var c := float(r["cover"])
	if bool(r["seasonal"]):
		var sv := season_vec(doy, latitude)
		a *= sv.x
		var grp := int(KIND_SEASON.get(str(r["mat"]), 1))
		c *= sv.y if grp == 1 else (sv.z if grp == 2 else sv.w)
	return {"algae": a, "cover": c, "mat": r["mat"], "tint": r["tint"]}


# --- packing ----------------------------------------------------------------

## The map texel for a record (peak amounts; the shader applies the season
## unless the record's `seasonal` is off).
static func texel(rec: Variant) -> Color:
	var r := resolve(rec)
	var fixed := 0.0 if bool(r["seasonal"]) else 1.0
	var b := (float(kind_index(r["mat"])) + KIND_SLOTS * float(tint_index(r["tint"]))
		+ 2.0 * KIND_SLOTS * fixed + 0.5) / B_SLOTS
	return Color(float(r["algae"]), float(r["cover"]), b, 1.0)


## The inverse of texel()'s B channel: [kind index, tint index, fixed 0|1].
static func unpack_b(b: float) -> Array:
	var v := int(floor(clampf(b, 0.0, 0.9999) * B_SLOTS))
	var k := int(KIND_SLOTS)
	return [v % k, (v / k) % 2, v / (2 * k)]


## A record as the vec4 the shader's defaults take: (algae, cover, B, 1 = on).
static func default_vec(rec: Variant) -> Vector4:
	var t := texel(rec)
	return Vector4(t.r, t.g, t.b, 0.0 if is_blank(rec) else 1.0)


# --- cultures on a pond -----------------------------------------------------

## A floating culture node on the graph (an Azolla pond's `culture` spec)
## grown on a real pond: the kind it shows as, "" for one that does not float
## (Chlorella and Spirulina live in photobioreactors).
static func culture_kind(culture: String) -> String:
	match str(culture).strip_edges().to_lower():
		"azolla":
			return KIND_AZOLLA
		"duckweed", "lemna":
			return KIND_DUCKWEED
		"water_lettuce", "pistia":
			return KIND_LETTUCE
	return ""


## The share of a pond a culture node covers: its density (0..1) times its
## area over the pond's, at most all of it.
static func culture_cover(density: float, culture_area_m2: float, pond_area_m2: float) -> float:
	if pond_area_m2 <= 0.0:
		return clampf(density, 0.0, 1.0)
	return clampf(clampf(density, 0.0, 1.0) * maxf(culture_area_m2, 0.0) / pond_area_m2, 0.0, 1.0)


## A body's record with a culture laid over it: the larger cover wins, and
## the culture's kind with it.
static func with_culture(rec: Variant, kind: String, cover: float) -> Dictionary:
	var r := resolve(rec)
	if kind.is_empty() or cover <= float(r["cover"]):
		return r
	r["mat"] = kind
	r["cover"] = clampf(cover, 0.0, 1.0)
	return r
