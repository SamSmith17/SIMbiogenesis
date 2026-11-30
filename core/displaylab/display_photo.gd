class_name DisplayPhoto
extends RefCounted

## F-032 Display Lab: how a screen's nits, a projector's lumens and the lux on
## a wall become the engine's numbers (shader emission, Light3D energy). Pure,
## autoload-free.
##
## These are ARTISTIC mappings, not photometry: Godot's Light3D energy is not
## in lumens and the game has no auto-exposure. Each map is monotonic, finite
## for any input (never NaN) and passes through one anchor:
##   - a 250-nit desktop monitor draws at emission 1.0 (NITS_REF). Main's glow
##     threshold is 0.6 at night and 1.5 by day (main.gd _update_glow), so a
##     350-nit TV blooms softly at night and not at noon, and a 2500-nit
##     outdoor panel blooms in daylight too. Emission stops at ENERGY_MAX
##     (Main caps glow luminance at 8).
##   - an 800-lumen source lights like the J studio's 9 W bulb (Light3D
##     energy 1.4): energy = 1.4 * sqrt(lumens / 800).
##   - light on a matte wall: nits = lux * WALL_ALBEDO / pi, then the screen map.

const NITS_REF := 250.0
const ENERGY_MAX := 16.0
const BULB_LUMENS := 800.0
const BULB_ENERGY := 1.4
const LIGHT_ENERGY_MAX := 8.0
const WALL_ALBEDO := 0.8
## By day the eye (and the game's fixed exposure) is set for sunlight: a
## screen reads dimmer and a projected picture all but washes out.
const DAY_SCREEN := 0.6
const DAY_PATCH := 0.2


static func _clean(v: float) -> float:
	return v if is_finite(v) else 0.0


## Shader emission of a panel at `nits` and brightness b (0..1).
static func screen_energy(nits: float, b: float) -> float:
	var n := maxf(_clean(nits), 0.0)
	var bb := clampf(_clean(b), 0.0, 1.0)
	return clampf(n * bb / NITS_REF, 0.0, ENERGY_MAX)


## Light3D energy for a source of `lumens` (artistic: sqrt, anchored on the
## 800 lm bulb at 1.4).
static func light_energy(lumens: float) -> float:
	var lm := maxf(_clean(lumens), 0.0)
	return clampf(BULB_ENERGY * sqrt(lm / BULB_LUMENS), 0.0, LIGHT_ENERGY_MAX)


## How far such a light reaches before it is not worth drawing (metres).
static func light_range_m(lumens: float) -> float:
	var lm := maxf(_clean(lumens), 0.0)
	return clampf(1.5 * sqrt(lm / 100.0), 1.5, 30.0)


## Emission of a projected picture where `lux` falls on a matte wall.
static func patch_emission(lux: float) -> float:
	var e := maxf(_clean(lux), 0.0)
	return clampf(e * WALL_ALBEDO / PI / NITS_REF, 0.0, ENERGY_MAX)


## What the time of day does to a screen (`night` 0 = noon, 1 = night).
static func screen_exposure(night: float) -> float:
	return lerpf(DAY_SCREEN, 1.0, clampf(_clean(night), 0.0, 1.0))


## The same for a projected picture (it washes out in daylight).
static func patch_exposure(night: float) -> float:
	return lerpf(DAY_PATCH, 1.0, clampf(_clean(night), 0.0, 1.0))
