class_name CloudShadowMath
extends RefCounted

## The pure rules of the cloud shadow map (F-042 slices 6a / 6b, plans/CLOUD_TYPES_PLAN.md).
## Autoload-free, so a selftest loads it under --script. The node is core/env/cloud_shadow_map.gd;
## the shaders are core/env/cloud_shadow_map.gdshader (draws the map) and
## core/env/cloud_shadow.gdshaderinc (reads it): the constants they mirror are pinned by
## cloud_shadow_selftest, which reads those files.

## The map is TEX_PX x TEX_PX texels over a square window WINDOW_M metres on a side.
## Mirrored by CLS_TEX_PX in cloud_shadow_map.gdshader.
const TEX_PX := 256
const WINDOW_M := 8000.0
const TEXEL_M := WINDOW_M / float(TEX_PX)
## The map is redrawn at most this often (4 Hz).
const MIN_PERIOD_S := 0.25
## A redraw when the sun has moved this far (degrees), or the drift half a texel.
const SUN_MOVE_DEG := 0.5
## The sun's height is never taken lower than this when projecting (the shadow of a cloud at
## 1.5 km under a sun 1 degree up is 86 km away: well off the window anyway). Mirrored by
## CLS_MIN_SUN_Y in cloud_shadow_map.gdshader.
const MIN_SUN_Y := 0.03
## The shadow fades in between these two sun altitudes (degrees): none at 2, full at 6.
const SUN_FADE_LO_DEG := 2.0
const SUN_FADE_HI_DEG := 6.0
## The window's outer edge fades to nothing between these two distances from its centre (as a
## share of the window, 0.5 = the edge). Mirrored by CLOUD_SHADOW_EDGE0 / _EDGE1 in
## cloud_shadow.gdshaderinc.
const EDGE_FADE_FROM := 0.45
const EDGE_FADE_TO := 0.5

## The player's "Cloud shadow depth" (Main.cloud_shadow_strength, 0.6 by default) times this is
## the share of its light a spot under a fully blocking cloud loses (0.6 -> 0.81).
const MAP_DEPTH := 1.35
## The light lost under a closed cloud, by its depth: 1 - exp( -BLOCK_K x km ), held between
## BLOCK_MIN and BLOCK_MAX (a thin sheet passes most of the light as diffuse light, a kilometre
## of cumulus about a fifth; cf. cloud transmittance against optical depth, Stephens 1978).
## Estimates. Mirrored by CLS_BLOCK_* in cloud_shadow_map.gdshader.
const BLOCK_K := 1.6
const BLOCK_MIN := 0.35
const BLOCK_MAX := 0.9
## Sheets that pass more light than their depth says (the sun stays a disc through altostratus).
const BLOCK_AS := 0.65
const BLOCK_AC := 0.75
const BLOCK_ST := 0.8
## A convective column, and its ice anvil.
const BLOCK_TOWER := 0.9
const BLOCK_ANVIL := 0.6
## The sun's angular diameter (0.533 degrees), radians. A cloud edge at height h casts a
## penumbra h x SUN_RAD / sin( altitude ) wide; PEN_GAIN widens it for the look (a cloud's thin
## edge is itself soft), PEN_MAX_M caps it, PEN_MIN_SUN_Y is the lowest sun height used.
## Mirrored by CLS_SUN_RAD / CLS_PEN_* in cloud_shadow_map.gdshader.
const SUN_RAD := 0.0093
const PEN_GAIN := 2.0
const PEN_MAX_M := 400.0
const PEN_MIN_SUN_Y := 0.1
## The sunlit ground between clouds is never brightened past this.
const GAIN_MAX := 1.6

## The deck uniforms the map reads (what CloudSkyDriver.pushed_uniforms() holds).
const DECK_KEYS: Array[String] = ["cloud_layers_a", "cloud_layers_b", "cloud_cells_a", "cloud_cells_b",
	"cloud_cells_c", "cloud_cell_count", "cloud_ground_y"]


## The window's centre: the camera's x, z snapped to whole texels, so the map's texels stay on the
## same ground spots as the camera moves (no shimmer).
static func snap_centre(cam_xz: Vector2) -> Vector2:
	if not (is_finite(cam_xz.x) and is_finite(cam_xz.y)):
		return Vector2.ZERO
	return Vector2(roundf(cam_xz.x / TEXEL_M), roundf(cam_xz.y / TEXEL_M)) * TEXEL_M


## Where a world x, z lands in the map ( 0..1 inside the window, row 0 = the north edge ).
## The same arithmetic as cloud_light_at() in cloud_shadow.gdshaderinc.
static func world_to_uv(xz: Vector2, centre: Vector2, extent_m: float) -> Vector2:
	return (xz - centre) / extent_m + Vector2(0.5, 0.5)


## The world spot a texel's CENTRE stands for (the map's own texel -> world, the reverse of the
## above): what cloud_shadow_map.gdshader computes from the rect's UV.
static func texel_to_world(ix: int, iz: int, centre: Vector2) -> Vector2:
	var uv := (Vector2(float(ix) + 0.5, float(iz) + 0.5)) / float(TEX_PX)
	return centre + (uv - Vector2(0.5, 0.5)) * WINDOW_M


## 1 inside the window, falling to 0 at its edge: the share of a shadow kept at `uv`.
static func edge_fade(uv: Vector2) -> float:
	var m := maxf(absf(uv.x - 0.5), absf(uv.y - 0.5))
	return 1.0 - smoothstep(EDGE_FADE_FROM, EDGE_FADE_TO, m)


## How far (world x, z, metres) the cloud that shades a ground spot is from it: along the sun's
## ray, L.xz / L.y * height, with L.y held to MIN_SUN_Y. `sun_dir` points TO the sun.
static func projection_offset(sun_dir: Vector3, height_m: float) -> Vector2:
	if not (is_finite(sun_dir.x) and is_finite(sun_dir.y) and is_finite(sun_dir.z) and is_finite(height_m)):
		return Vector2.ZERO
	return Vector2(sun_dir.x, sun_dir.z) / maxf(sun_dir.y, MIN_SUN_Y) * height_m


## The strength the readers get (0..1). 0 whenever the map does not apply: cloud detail 0, the
## player's shadows off, the clear-sky override, no renderer (headless), a sun under the
## horizon; the player's strength setting scales it, and the sun fades it out between 6 and 2
## degrees of altitude.
static func strength(sun_alt_deg: float, detail: int, enabled: bool, clear_override: bool,
		user_strength: float, headless: bool) -> float:
	if headless or detail < 1 or not enabled or clear_override:
		return 0.0
	if not is_finite(sun_alt_deg) or not is_finite(user_strength):
		return 0.0
	var fade := smoothstep(SUN_FADE_LO_DEG, SUN_FADE_HI_DEG, sun_alt_deg)
	return clampf(user_strength * MAP_DEPTH, 0.0, 1.0) * fade


## The share of its light the ground loses under a closed cloud of this genus and depth
## (cls_block in cloud_shadow_map.gdshader).
static func block(genus: int, thick_km: float) -> float:
	var t := thick_km if is_finite(thick_km) else 0.05
	var b := clampf(1.0 - exp(-BLOCK_K * maxf(t, 0.0)), BLOCK_MIN, BLOCK_MAX)
	match genus:
		CloudDeck.Genus.AS:
			b *= BLOCK_AS
		CloudDeck.Genus.AC:
			b *= BLOCK_AC
		CloudDeck.Genus.ST:
			b *= BLOCK_ST
	return b


## The penumbra a cloud edge at this height casts, metres (cls_penumbra_m in the map shader).
static func penumbra_m(height_m: float, sun_y: float) -> float:
	if not (is_finite(height_m) and is_finite(sun_y)):
		return 0.0
	return clampf(maxf(height_m, 0.0) * SUN_RAD * PEN_GAIN / maxf(sun_y, PEN_MIN_SUN_Y), 0.0, PEN_MAX_M)


## The mean of the map over the ground for this deck (the driver's uniforms): what share of its
## light the ground loses on average. Low and mid layers, overlapped at random; the convective
## cells are left out (a few columns in an 8 km window).
static func mean_shadow(deck: Dictionary) -> float:
	var la = deck.get("cloud_layers_a", [])
	if not (la is Array or la is PackedVector4Array):
		return 0.0
	var cells := int(deck.get("cloud_cell_count", 0))
	var open := 1.0
	for slot in la.size():
		if not (la[slot] is Vector4):
			continue
		var v: Vector4 = la[slot]
		var genus := int(round(v.x))
		var cover := clampf(v.w, 0.0, 1.0)
		if cover < 0.01 or genus == CloudDeck.Genus.NONE or CloudDeck.etage_of(genus) > 1:
			continue
		if genus in [CloudDeck.Genus.TCU, CloudDeck.Genus.CB] and cells > 0:
			cover *= lerpf(HorizonModel.TOWER_FIELD_COVER, 1.0, smoothstep(0.75, 1.0, cover))
		var thick_km := maxf((v.z - v.y) * 0.001, 0.05)
		open *= 1.0 - cover * float(HorizonModel.OPACITY.get(genus, 1.0)) * block(genus, thick_km)
	return clampf(1.0 - open, 0.0, 1.0)


## The strength the readers get for this deck: the asked strength, lowered where the mean shadow
## is so large that the sunlit ground between clouds would be brightened past GAIN_MAX. Under a
## closed deck that leaves little contrast to show, which is right: there is none.
static func balanced_strength(strength_now: float, mean: float) -> float:
	if not (is_finite(strength_now) and is_finite(mean)):
		return 0.0
	var s := clampf(strength_now, 0.0, 1.0)
	var m := clampf(mean, 0.0, 1.0)
	if m <= 1e-6:
		return s
	return minf(s, (1.0 - 1.0 / GAIN_MAX) / m)


## What the readers multiply by so the map only MOVES light: 1 / ( 1 - strength x mean ) for the
## balanced strength, from 1 (no deck, or strength 0) to GAIN_MAX. The weather's own dimming of
## the sun already carries the mean; with this the map's factor averages 1 over the ground.
static func gain(strength_now: float, mean: float) -> float:
	if not (is_finite(strength_now) and is_finite(mean)):
		return 1.0
	var lost := balanced_strength(strength_now, mean) * clampf(mean, 0.0, 1.0)
	return clampf(1.0 / (1.0 - lost), 1.0, GAIN_MAX)


## The factor a reader applies at a spot whose map value is `s` (cloud_light_at in
## cloud_shadow.gdshaderinc, inside the window).
static func light_factor(s: float, strength_now: float, gain_now: float) -> float:
	return (1.0 - clampf(strength_now, 0.0, 1.0) * clampf(s, 0.0, 1.0)) * maxf(gain_now, 1.0)


## True where the map is in use (the shadow factor of Main then stays 1.0): cloud detail 1 or
## more, the player's shadows on, no clear-sky override.
static func is_active(detail: int, enabled: bool, clear_override: bool) -> bool:
	return detail >= 1 and enabled and not clear_override


## The angle between two directions, in degrees (0 for a zero vector).
static func angle_deg(a: Vector3, b: Vector3) -> float:
	if a.length_squared() < 1e-12 or b.length_squared() < 1e-12:
		return 0.0
	return rad_to_deg(a.normalized().angle_to(b.normalized()))


## The state a redraw is judged on: {t (seconds), centre (Vector2), sun (Vector3), drift
## (PackedVector2Array of 3, metres), deck (Dictionary of the DECK_KEYS values)}.
## True when the map should be drawn again: at least MIN_PERIOD_S since the last one AND the
## deck, the drift (half a texel), the sun (SUN_MOVE_DEG) or the window's centre changed.
## No earlier state = draw.
static func needs_update(prev: Dictionary, now: Dictionary) -> bool:
	if prev.is_empty():
		return true
	if float(now.get("t", 0.0)) - float(prev.get("t", 0.0)) < MIN_PERIOD_S:
		return false
	if (now.get("centre", Vector2.ZERO) as Vector2) != (prev.get("centre", Vector2.ZERO) as Vector2):
		return true
	if angle_deg(now.get("sun", Vector3.UP) as Vector3, prev.get("sun", Vector3.UP) as Vector3) > SUN_MOVE_DEG:
		return true
	if drift_moved(prev.get("drift", PackedVector2Array()) as PackedVector2Array,
			now.get("drift", PackedVector2Array()) as PackedVector2Array):
		return true
	return not deck_same(prev.get("deck", {}) as Dictionary, now.get("deck", {}) as Dictionary)


## Any etage's drift moved by more than half a texel.
static func drift_moved(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	if a.size() != b.size():
		return true
	for i in a.size():
		if a[i].distance_to(b[i]) > TEXEL_M * 0.5:
			return true
	return false


## The deck uniforms are equal (every DECK_KEYS entry).
static func deck_same(a: Dictionary, b: Dictionary) -> bool:
	for k in DECK_KEYS:
		if a.get(k) != b.get(k):
			return false
	return true
