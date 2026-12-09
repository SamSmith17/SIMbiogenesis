class_name WaterLook
extends RefCounted

## The look of inland water (F-044 slice 6): which shader each water surface
## draws with at each Water quality tier, every water material made so far (so
## a tier change swaps them all at once, cheaply), and the few numbers the
## shaders take from the world as globals (the sky to reflect, wind, rain).
##
## Shaders: one body include per surface (vertex stage + inputs) over the
## shared look (core/water/water_look.gdshaderinc), compiled twice:
##   <name>_simple.gdshader   Simple: no screen or depth read
##   <name>.gdshader          Clear / Reflective / Full (screen reads; the two
##                            upper tiers branch on the `water_quality` global)
## Reading the screen or the depth texture costs a buffer copy whatever branch
## runs, which is why Simple is its own compiled shader. Swapping a material's
## shader keeps its parameters (they are stored by name).
##
## Static and autoload-free (WaterBuilder and WaterNetwork load under --script).

const STILL := 0
const RIVER := 1
const STREAM := 2
const FLOOD := 3
const SURFACES := ["still", "river", "stream", "flood"]

const TIER_SIMPLE := 0
const TIER_CLEAR := 1
const TIER_REFLECTIVE := 2
const TIER_FULL := 3

## Body include per surface.
const BODIES := [
	"res://core/terrain/terrain_water.gdshaderinc",
	"res://core/terrain/terrain_river.gdshaderinc",
	"res://core/water/stream_water.gdshaderinc",
	"res://core/water/flood_water.gdshaderinc",
]
## [Simple, screen-reading] per surface.
const SHADER_PATHS := [
	["res://core/terrain/terrain_water_simple.gdshader", "res://core/terrain/terrain_water.gdshader"],
	["res://core/terrain/terrain_river_simple.gdshader", "res://core/terrain/terrain_river.gdshader"],
	["res://core/water/stream_water_simple.gdshader", "res://core/water/stream_water.gdshader"],
	["res://core/water/flood_water_simple.gdshader", "res://core/water/flood_water.gdshader"],
]
const LOOK_INCLUDE := "res://core/water/water_look.gdshaderinc"

## Globals the look reads (declared in project.godot [shader_globals]; never
## added at runtime).
const G_ZENITH := "water_sky_zenith"
const G_HORIZON := "water_sky_horizon"
const G_WIND := "water_wind"

## The integrated wind drift is wrapped here (m): shader floats stay precise.
const DRIFT_WRAP_M := 4096.0
## Ripples travel far slower than the wind that makes them: this share of the
## wind speed, plus a little on a windless day (an estimate, for the look).
const DRIFT_WIND_SHARE := 0.035
const DRIFT_CALM_MS := 0.04
## Wind speed (m/s) at which the surface is fully ruffled.
const WIND_FULL_MS := 9.0
## Rain rate (mm/h) at which every ring cell has a drop in flight.
const RAIN_FULL_MMH := 12.0
## Starlight on water at full night (linear radiance): never pitch black.
const NIGHT_SKY := Color(0.0030, 0.0042, 0.0080)

static var _tier := TIER_REFLECTIVE
## [WeakRef to a ShaderMaterial, surface].
static var _mats: Array = []
static var _shaders: Dictionary = {}
static var _drift := Vector2.ZERO
## Checks and look shots: a rain rate (mm/h) used for the rings instead of the
## weather's when >= 0.
static var rain_override_mmh := -1.0
## Mapped areas draw after stream strips (both write opaque colour, the last
## one wins), so where a stream runs into a lake the join is the lake's own
## outline. The SoI glass shell (RENDER_PRIORITY_MAX) still draws last.
## Flood water (F-048 slice 9) draws over all of them: it is what stands on the land.
const PRIORITY := [2, 2, 0, 3]


static func tier() -> int:
	return _tier


## 0 for Simple, 1 for every screen-reading tier.
static func variant_of(p_tier: int) -> int:
	return 0 if p_tier <= TIER_SIMPLE else 1


static func shader_path(surface: int, p_tier: int) -> String:
	var row: Array = SHADER_PATHS[clampi(surface, 0, SHADER_PATHS.size() - 1)]
	return str(row[variant_of(p_tier)])


static func shader_for(surface: int, p_tier: int) -> Shader:
	var path := shader_path(surface, p_tier)
	var sh: Variant = _shaders.get(path, null)
	if sh == null:
		sh = load(path)
		_shaders[path] = sh
	return sh as Shader


## A material for a water surface at the tier in force. It is remembered, so
## set_tier reaches it later.
static func make_material(surface: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader_for(surface, _tier)
	mat.render_priority = int(PRIORITY[clampi(surface, 0, PRIORITY.size() - 1)])
	_prune()
	_mats.append([weakref(mat), surface])
	return mat


## Swaps every living water material to the tier's shader. Returns how many
## materials changed shader (0 when the variant is the same: Clear, Reflective
## and Full share one and differ by the `water_quality` global).
static func set_tier(p_tier: int) -> int:
	_tier = clampi(p_tier, TIER_SIMPLE, TIER_FULL)
	var changed := 0
	var kept: Array = []
	for e_v in _mats:
		var e: Array = e_v
		var mat := (e[0] as WeakRef).get_ref() as ShaderMaterial
		if mat == null:
			continue
		kept.append(e)
		var want := shader_for(int(e[1]), _tier)
		if mat.shader != want:
			mat.shader = want
			changed += 1
	_mats = kept
	return changed


## Living materials (checks).
static func material_count() -> int:
	_prune()
	return _mats.size()


static func _prune() -> void:
	if _mats.size() < 64:
		return
	var kept: Array = []
	for e_v in _mats:
		if ((e_v as Array)[0] as WeakRef).get_ref() != null:
			kept.append(e_v)
	_mats = kept


## The two sky colours water reflects where the real sky is not on screen, as
## LINEAR radiance. `zenith_day` and `haze` are the sky material's day zenith
## and the final fog / horizon colour (sRGB, as Godot stores colours),
## `sky_light` DaylightModel's skylight 0..1, `cloud` the sky cover 0..1.
## Returns {zenith: Color, horizon: Color, daylight: float}.
static func sky_colors(zenith_day: Color, haze: Color, sky_light: float, cloud: float) -> Dictionary:
	var sl := clampf(sky_light, 0.0, 1.0)
	var c := clampf(cloud, 0.0, 1.0)
	var hz := haze.srgb_to_linear()
	var zen := zenith_day.srgb_to_linear() * sl
	# Under a deck the sky overhead is the cloud's grey, close to the haze.
	var deck := smoothstep(0.35, 0.95, c)
	zen = zen.lerp(hz * 0.9, deck)
	var night := 1.0 - sl
	zen += NIGHT_SKY * night
	hz += NIGHT_SKY * night
	return {
		"zenith": Color(zen.r, zen.g, zen.b, 1.0),
		"horizon": Color(hz.r, hz.g, hz.b, 1.0),
		# Direct sun on the water (caustics): none at dusk or under a deck.
		"daylight": smoothstep(0.55, 0.8, sl) * (1.0 - deck),
	}


## Rain rate (mm/h) to the 0..1 the rings take.
static func rain01(rate_mmh: float) -> float:
	if rain_override_mmh >= 0.0:
		rate_mmh = rain_override_mmh
	if not is_finite(rate_mmh) or rate_mmh <= 0.0:
		return 0.0
	return clampf(sqrt(rate_mmh / RAIN_FULL_MMH), 0.0, 1.0)


## Advances the wind drift by `dt_fx` seconds of the water clock (0 while
## paused) under a downwind vector `wind_xz` (m/s), and returns the vec4 the
## shaders take: (drift x, drift z, strength 0..1, downwind angle).
static func step_wind(wind_xz: Vector2, dt_fx: float) -> Vector4:
	var speed := wind_xz.length()
	var dir := wind_xz / speed if speed > 0.05 else Vector2(1.0, 0.0)
	_drift += dir * ((DRIFT_CALM_MS + DRIFT_WIND_SHARE * speed) * maxf(dt_fx, 0.0))
	_drift.x = fposmod(_drift.x, DRIFT_WRAP_M)
	_drift.y = fposmod(_drift.y, DRIFT_WRAP_M)
	return Vector4(_drift.x, _drift.y, clampf(speed / WIND_FULL_MS, 0.0, 1.0), atan2(dir.y, dir.x))


## Publishes the sky, the rain and the wind to the water shaders.
static func push_globals(sky: Dictionary, rain: float, wind: Vector4) -> void:
	var z: Color = sky.get("zenith", Color(0.2, 0.3, 0.5))
	var h: Color = sky.get("horizon", Color(0.5, 0.6, 0.7))
	RenderingServer.global_shader_parameter_set(G_ZENITH,
		Vector4(z.r, z.g, z.b, float(sky.get("daylight", 1.0))))
	RenderingServer.global_shader_parameter_set(G_HORIZON, Vector4(h.r, h.g, h.b, clampf(rain, 0.0, 1.0)))
	RenderingServer.global_shader_parameter_set(G_WIND, wind)


## Selftests: forget the drift.
static func reset_drift() -> void:
	_drift = Vector2.ZERO
