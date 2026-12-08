class_name SunPathMath
extends RefCounted

## The way of a low sun's light to a cloud (F-047 slice 5), pure: the ray from a cloud back toward the
## sun, past the clouds out there (SunwardSky) and the mountains (FarTerrain). core/env/sun_path_map.gdshader
## is the same per pixel of a small map; the selftest reads its constants.
##
## Where the ray is d km toward the sun from a cloud h km up, over a round Earth:
##   z(d) = h + d tan(alt) + d^2 / 2R      (alt = the sun's altitude over the CLOUD's own horizontal)
## With the sun under the horizon it dips, skims the ground (R |alt| off) and rises again: for a cloud at
## 3 km just losing the light that is about 190 km away.

const EARTH_R_KM := 6371.0
const STEP_KM := 6.0
const STEPS := 64
## The bands the weather's low, mid and high cover stand for, km over the ground (what is under the low cloud is
## haze and rain, and a ray that got there has gone through the cloud or the ground).
const LOW := Vector2(-99.0, 2.4)
const MID := Vector2(3.0, 6.0)
const HIGH := Vector2(7.5, 11.0)
const BAND_SOFT_KM := 0.4
## How far light goes along a band before a third of it is left: a share `cover` of the sky closes
## cover / ((1.15 - cover) x 4) / REACH of it a km (est). With half the sky covered that is some 70 km of
## low band: a field of cumulus is closed edge-on long before it covers the sky.
const REACH_LOW_KM := 14.0
const REACH_MID_KM := 22.0
const REACH_HIGH_KM := 170.0
## The site's own clouds are in the sky already: the weather out there begins between these.
const NEAR_KM := Vector2(25.0, 75.0)
## Half the sun's width: a ridge d km off has an edge this soft.
const SUN_HALF_RAD := 0.00465
const EDGE_KM := 0.12
## The map: this far each way from the camera, km.
const MAP_HALF_KM := 200.0
const MAP_N := 64
## The rule counts with a sun under LOW1, not at all over LOW0 (the low-sun light of the clouds).
const ALT_OFF := 12.0
const ALT_FULL := 5.0
const ALT_DEAD := -8.0
## The weather's places lie on one bearing: known within this many degrees of it, unknown past the second.
const BEARING_DEG := Vector2(25.0, 50.0)
## Heights a tower's light is worked out at, km.
const TOWER_H := [1.0, 3.5, 7.0, 11.0]


static func ray_height_km(h_km: float, alt_deg: float, d_km: float) -> float:
	return h_km + d_km * tan(deg_to_rad(alt_deg)) + d_km * d_km / (2.0 * EARTH_R_KM)


static func _band(z: float, b: Vector2) -> float:
	return smoothstep(b.x - BAND_SOFT_KM, b.x + BAND_SOFT_KM, z) * (1.0 - smoothstep(b.y - BAND_SOFT_KM, b.y + BAND_SOFT_KM, z))


## Low, mid and high cover `d_km` toward the sun from the site (0 near it: those clouds are drawn).
static func cover_at(way: Array, d_km: float) -> Vector3:
	if way.is_empty() or d_km <= NEAR_KM.x:
		return Vector3.ZERO
	var a: Vector4 = way[0]
	var c := Vector3(a.y, a.z, a.w)
	for i in range(1, way.size()):
		var b: Vector4 = way[i]
		c = c.lerp(Vector3(b.y, b.z, b.w), smoothstep(0.0, 1.0, (d_km - a.x) / maxf(b.x - a.x, 1.0)))
		a = b
	return c * smoothstep(NEAR_KM.x, NEAR_KM.y, d_km)


## How much of its way is closed per km at this height.
static func _fog(cover: Vector3, z: float) -> float:
	return _band(z, LOW) * cover.x / ((1.15 - cover.x) * 4.0 * REACH_LOW_KM) \
		+ _band(z, MID) * cover.y / ((1.15 - cover.y) * 4.0 * REACH_MID_KM) \
		+ _band(z, HIGH) * cover.z / ((1.15 - cover.z) * 4.0 * REACH_HIGH_KM)


## The share of the sun's light that gets to a cloud h_km over the site's ground.
##   at_km   where the cloud is: (toward the sun, to the right of that), from the camera
##   alt_deg the sun's altitude over the camera
##   way     SunwardSky.way_at, [] = open
##   rise    func(toward_km, right_km) -> the far ground there over the site's, km; an empty Callable = flat
static func light(h_km: float, at_km: Vector2, alt_deg: float, way: Array, rise: Callable = Callable()) -> float:
	var alt := alt_deg + rad_to_deg(at_km.x / EARTH_R_KM)
	var tau := 0.0
	var open := 1.0
	for i in STEPS:
		var d := (i + 0.5) * STEP_KM
		var z := ray_height_km(h_km, alt, d)
		tau += _fog(cover_at(way, at_km.x + d), z) * STEP_KM
		if rise.is_valid():
			var g := float(rise.call(at_km.x + d, at_km.y))
			if g > 0.0:
				var w := d * SUN_HALF_RAD + EDGE_KM
				open = minf(open, smoothstep(-w, w, z - g))
		if z > 13.0 and alt > -0.5:
			break
	return exp(-tau) * open


## 0..1: how much the rule counts at this altitude of the sun.
static func weight(alt_deg: float) -> float:
	if not is_finite(alt_deg) or alt_deg < ALT_DEAD:
		return 0.0
	return 1.0 - smoothstep(ALT_FULL, ALT_OFF, alt_deg)


## How well the places of the weather lie on the sun's bearing.
static func bearing_weight(sun_bearing: float, way_bearing: float) -> float:
	return 1.0 - smoothstep(BEARING_DEG.x, BEARING_DEG.y, absf(wrapf(sun_bearing - way_bearing, -180.0, 180.0)))


## One sentence for the settings page; "" when nothing is known.
static func describe(way: Array, evening: bool, glow: float) -> String:
	if way.is_empty():
		return ""
	var low := 0.0
	for w: Vector4 in way:
		low = maxf(low, w.y)
	var what := "open sky" if low < 0.2 else "broken low cloud" if low < 0.6 else "low cloud"
	var how := "the light gets through" if glow > 0.66 else "some of the light gets through" if glow > 0.3 else "little of the light gets through"
	return "Toward the %s: %s up to %d km off, %s." % ["sunset" if evening else "sunrise", what, int((way[way.size() - 1] as Vector4).x), how]
