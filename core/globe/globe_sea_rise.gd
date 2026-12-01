class_name GlobeSeaRise
extends RefCounted

## Sea-level rise on the globe (F-005 Phase 5): which coasts a scenario puts
## under the sea. Pure static.
##
## The LAYER is core/globe/data/sea_rise.png, built offline by
## tools/globe/sea_rise_build.py from AWS Terrain Tiles (Terrarium, zoom 5,
## ~5 km): equirect, north up, lon -180 at the left; for each low land cell
## R = the sea's rise (m) at which ocean water can first reach it /
## MAX_RISE_M, G = 255 where that is under MAX_RISE_M, B = 255 for the sea.
## A bathtub WITH connectivity (walled-off basins such as the Caspian stay
## dry), on a 5 km grid, ignoring dikes, levees and land motion: schematic.
## The rise is a scenario's global mean (IPCC AR6) for a year, relative to
## ~2005, the elevation data's own epoch.

const LAYER_PATH := "res://core/globe/data/sea_rise.png"
const MAX_RISE_M := 10.0
## The shader's threshold mode (globe_surface.gdshader overlay_mode 2).
const MODE_FLOOD := 2
## Water depth over the flooded ground (m): light to deep blue.
const COLORS := [Color("#bfe3f2"), Color("#8cc8e6"), Color("#58a6d6"), Color("#2f7fbf"),
	Color("#1d5a9e"), Color("#123a73")]
const STEPS := [0.25, 0.5, 1.0, 2.0, 4.0]
const FADE_FAR := 0.09
const FADE_NEAR := 0.012
const ATTRIBUTION := "Sea-level rise: IPCC AR6 (CC BY 4.0) over AWS Terrain Tiles (Terrarium)"
const YEARS := [2030, 2050, 2070, 2090, 2100, 2120, 2150]

static var _tex: Texture2D
static var _img: Image


static func layer() -> Texture2D:
	if _tex == null and ResourceLoader.exists(LAYER_PATH):
		_tex = load(LAYER_PATH) as Texture2D
	return _tex


## The global mean rise (m) of an AR6 scenario in a year, relative to 2005.
static func rise_m(ar6_key: String, year: float) -> float:
	var c := SeaLevelScenarios.curve("ar6:" + ar6_key, {})
	if c.is_empty():
		return 0.0
	return SeaLevelScenarios.value_at(c["years"], c["med"], year)


## {state: sea | floods | high | none, rise_m} at a point (nearest pixel).
static func sample(img: Image, lat: float, lon: float) -> Dictionary:
	if img == null:
		return {"state": "none", "rise_m": NAN}
	var w := img.get_width()
	var h := img.get_height()
	var x := clampi(int(floorf((wrapf(lon, -180.0, 180.0) + 180.0) / 360.0 * w)), 0, w - 1)
	var y := clampi(int(floorf((90.0 - lat) / 180.0 * h)), 0, h - 1)
	var c := img.get_pixel(x, y)
	if c.b > 0.5:
		return {"state": "sea", "rise_m": 0.0}
	if c.g > 0.5:
		return {"state": "floods", "rise_m": c.r * MAX_RISE_M}
	return {"state": "high", "rise_m": NAN}


static func layer_sample(lat: float, lon: float) -> Dictionary:
	if _img == null:
		var t := layer()
		if t == null:
			return {"state": "none", "rise_m": NAN}
		_img = t.get_image()
		if _img != null and _img.is_compressed():
			_img.decompress()
	return sample(_img, lat, lon)
