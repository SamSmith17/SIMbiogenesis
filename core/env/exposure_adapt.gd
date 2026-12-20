class_name ExposureAdapt
extends RefCounted

## Exposure that follows the light, the way an eye or a camera does (look pass 2026-12).
## The tonemap exposure used to be one number for a clear noon, an overcast noon and dusk, so a
## grey day and the hour before sunset both printed as near-night. This gives a MULTIPLIER on the
## player's exposure from how much light there is. Pure; Main eases it and applies it.
##
## Scene light L = the sun's beam on level ground + the sky's own light. The numbers are the
## game's light units (the sun's light_energy, DaylightModel.sky_light), not lux, and the curve
## is an estimate tuned against screenshots:
##   - at or above L_REF (a clear mid-morning) nothing changes: 1.0;
##   - below it the exposure rises as (L_REF / L)^GAMMA: a partial correction, so dim still reads
##     dim, capped at MAX_GAIN;
##   - night is left alone: the gain fades back to 1 with night_amount, so nights stay dark.

const L_REF := 1.15
const SKY_SHARE := 0.30
const GAMMA := 0.5
const MAX_GAIN := 2.2
## Seconds (real time) to move most of the way to a new target.
const TAU_S := 1.2


static func scene_light(sun_energy: float, sun_sin_alt: float, sky_light: float) -> float:
	var se := maxf(sun_energy, 0.0) if is_finite(sun_energy) else 0.0
	var sa := clampf(sun_sin_alt, 0.0, 1.0) if is_finite(sun_sin_alt) else 0.0
	var sl := clampf(sky_light, 0.0, 1.0) if is_finite(sky_light) else 0.0
	return se * sa + SKY_SHARE * sl


## Multiplier on the exposure. `strength` 0 = off (always 1.0).
static func gain(sun_energy: float, sun_sin_alt: float, sky_light: float,
		night_amount: float, strength: float = 1.0) -> float:
	var s := clampf(strength, 0.0, 1.0) if is_finite(strength) else 0.0
	if s <= 0.0:
		return 1.0
	var l := scene_light(sun_energy, sun_sin_alt, sky_light)
	var g := clampf(pow(L_REF / maxf(l, 0.02), GAMMA), 1.0, MAX_GAIN)
	var night := clampf(night_amount, 0.0, 1.0) if is_finite(night_amount) else 0.0
	g = lerpf(g, 1.0, smoothstep(0.35, 0.95, night))
	return lerpf(1.0, g, s)


## Ease `current` toward `target` over `dt` real seconds (exact for any dt).
static func ease(current: float, target: float, dt: float) -> float:
	if not is_finite(current) or current <= 0.0:
		return target
	if dt <= 0.0:
		return current
	return lerpf(target, current, exp(-dt / TAU_S))
