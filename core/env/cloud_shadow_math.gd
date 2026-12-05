class_name CloudShadowMath
extends RefCounted

## The pure rules of the cloud shadow map (F-042 slice 6a, plans/CLOUD_TYPES_PLAN.md).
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
## The same arithmetic as cloud_shadow_at() in cloud_shadow.gdshaderinc.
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
	return clampf(user_strength, 0.0, 1.0) * fade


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
