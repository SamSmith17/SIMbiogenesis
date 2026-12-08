class_name SkyRayMath
extends RefCounted

## Sun rays (F-047 slice 4), the pure half: the polar map round the sun (a mirror of
## core/env/sky_ray_polar.gdshaderinc), how strong the rays are, and when the map is drawn again.

## The map: x = the angle round the sun, y = the distance from it out to MAX_DEG.
const TEX_W := 256
const TEX_H := 64
const MAX_DEG := 62.0
## The rays by the sun's height, degrees: none under LOW0, whole from LOW1 to HIGH0, none over HIGH1.
const LOW0 := -5.0
const LOW1 := -2.0
const HIGH0 := 3.0
const HIGH1 := 28.0
## Dry air has little to light up; damp air glows.
const DRY := 0.6
const DAMP := 1.15
## Redraw: at most this often, and when the sun, the camera or the clouds moved this much.
const MIN_PERIOD_S := 0.05
const SUN_MOVE_DEG := 0.12
const CAM_MOVE_M := 12.0
const DRIFT_MOVE_M := 8.0
## How closed a way that ends on a mountain is, as the rays count it (the haze before the mountain still glows).
const RIDGE := 0.6


static func frame(sun: Vector3) -> Array[Vector3]:
	var up := (Vector3.UP - sun * sun.y + Vector3(0.0, 0.0, 1e-5)).normalized()
	return [up, sun.cross(up)]


static func dir_of(uv: Vector2, sun: Vector3) -> Vector3:
	var f := frame(sun)
	var a := uv.x * TAU
	var r := deg_to_rad(uv.y * MAX_DEG)
	return (sun * cos(r) + (f[0] * cos(a) + f[1] * sin(a)) * sin(r)).normalized()


static func uv_of(eye: Vector3, sun: Vector3) -> Vector2:
	var f := frame(sun)
	var a := atan2(eye.dot(f[1]), eye.dot(f[0])) / TAU
	return Vector2(a + 1.0 if a < 0.0 else a, rad_to_deg(acos(clampf(eye.dot(sun), -1.0, 1.0))) / MAX_DEG)


## How strong the rays are, 0 = the sky reads nothing. `humid` 0..1 (HorizonModel), `amount` = the player's.
static func strength(sun_alt_deg: float, cloud_detail: int, clear_sky: bool, humid: float, amount: float) -> float:
	if cloud_detail < 1 or clear_sky or amount <= 0.0 or not is_finite(sun_alt_deg) or not is_finite(amount):
		return 0.0
	var h := smoothstep(LOW0, LOW1, sun_alt_deg) * (1.0 - smoothstep(HIGH0, HIGH1, sun_alt_deg))
	return clampf(amount, 0.0, 2.0) * h * lerpf(DRY, DAMP, clampf(humid if is_finite(humid) else 0.0, 0.0, 1.0))


## Do the mountains toward the sun throw rays of their own: is the sun behind them, and is their line uneven?
## `sky` = FarTerrain.skyline_of.
static func ridges_matter(sky: PackedFloat32Array, sun: Vector3) -> bool:
	if sky.is_empty():
		return false
	var mid := fposmod(atan2(sun.x, -sun.z) / TAU, 1.0) * sky.size()
	var lo := INF
	var hi := -INF
	for k in range(-int(sky.size() / 18.0), int(sky.size() / 18.0) + 1):
		var a := sky[posmod(int(mid) + k, sky.size())]
		lo = minf(lo, a)
		hi = maxf(hi, a)
	return hi - lo > 0.5 and rad_to_deg(asin(clampf(sun.y, -1.0, 1.0))) < hi


## `prev` / `now` = {skyline (Texture2D or null), t (s), sun, cam (Vector3), drift (PackedVector2Array), deck (Dictionary)}.
static func needs_update(prev: Dictionary, now: Dictionary) -> bool:
	if prev.is_empty():
		return true
	if float(now["t"]) - float(prev["t"]) < MIN_PERIOD_S:
		return false
	if CloudShadowMath.angle_deg(now["sun"], prev["sun"]) > SUN_MOVE_DEG:
		return true
	if (now["cam"] as Vector3).distance_to(prev["cam"]) > CAM_MOVE_M:
		return true
	var a: PackedVector2Array = prev["drift"]
	var b: PackedVector2Array = now["drift"]
	if a.size() != b.size():
		return true
	for i in a.size():
		if a[i].distance_to(b[i]) > DRIFT_MOVE_M:
			return true
	if prev.get("skyline", null) != now.get("skyline", null):
		return true
	return not CloudShadowMath.deck_same(prev["deck"], now["deck"])
