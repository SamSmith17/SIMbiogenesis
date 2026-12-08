class_name StormLightning
extends RefCounted
## The rules of lightning (pure, no scene, no autoload): how often a storm flashes, where, how a flash
## flickers, what a bolt looks like, how bright it is from here and what the thunder sounds like.
## LightningVfx (core/lightning_vfx.gd) draws what this says.
##
## Only a cumulonimbus has lightning, and only as much as the weather gives it: a cell's `thunder`
## (CloudDeck.thunder_level: the model's or a station's thunderstorm report, the instability, the rain) and its
## stage of life. Two kinds:
##   CLOUD   inside the storm (about three in four, Boccippio et al. 2001 for the US plains): the tower lights
##           up from within in a ragged flicker; at night and far off this is "heat lightning".
##   GROUND  a bolt from the base to the ground: a stepped leader, then one to five return strokes 30 to 90 ms
##           apart in the same channel (Rakov & Uman 2003).
## The numbers below marked (est) are set for the look.

enum Kind { CLOUD, GROUND }

const GROUND_SHARE := 0.27
## Flashes a minute of one cell at full strength (est; ordinary storms make a few, severe ones tens).
const CELL_PER_MIN := 7.0
## A fast clock does not turn the sky into a strobe: flashes come at most this much faster than at real time,
## and never closer together than MIN_GAP_S.
const RATE_CAP := 3.0
const MIN_GAP_S := 0.9

const LEADER_S := 0.05
const SOUND_MPS := 343.0
## Thunder is not heard further than this (the sound bends up and over).
const THUNDER_MAX_M := 22000.0
## A bolt is not drawn further than this: haze.
const BOLT_MAX_M := 60000.0
const EARTH_R_M := 6371000.0


## How much of a cell's lightning it is making now, 0..1. `cell` as CloudDeck makes them.
static func cell_strength(cell: Dictionary) -> float:
	if int(cell.get("genus", 0)) != CloudDeck.Genus.CB:
		return 0.0
	var m := clampf(_fin(cell.get("maturity", 0.0)), 0.0, 1.0)
	var anvil := clampf(_fin(cell.get("anvil_radius_m", 0.0)) / 9000.0, 0.0, 1.0)
	# It starts when the tower has frozen at the top and an anvil begins to spread; while the tower dies a
	# few flashes still crawl through the anvil.
	var alive := smoothstep(0.35, 0.95, m) * (0.35 + 0.65 * anvil)
	var dying := 0.12 * anvil * (1.0 - smoothstep(0.6, 1.1, _fin(cell.get("decay", 0.0)))) * smoothstep(0.9, 1.0, _fin(cell.get("growth", 1.0)))
	return maxf(alive, dying) * clampf(_fin(cell.get("thunder", 0.0)), 0.0, 1.0)


## Flashes a second over all `cells`, at real-time speed.
static func rate_hz(cells: Array) -> float:
	var sum := 0.0
	for c in cells:
		sum += cell_strength(c)
	return sum * CELL_PER_MIN / 60.0


## Seconds to the next flash for a uniform draw `u` (an exponential wait), at `speed` times real time.
static func next_wait_s(hz: float, u: float, speed: float) -> float:
	var r := hz * clampf(speed, 0.0, RATE_CAP)
	if r <= 0.0:
		return INF
	return maxf(-log(maxf(1.0 - clampf(u, 0.0, 1.0), 1e-6)) / r, MIN_GAP_S)


## Which cell flashes: its index for a uniform draw, by strength. -1 with no storm.
static func pick_cell(cells: Array, u: float) -> int:
	var sum := 0.0
	for c in cells:
		sum += cell_strength(c)
	if sum <= 0.0:
		return -1
	var at := clampf(u, 0.0, 0.999999) * sum
	for i in cells.size():
		at -= cell_strength(cells[i])
		if at < 0.0:
			return i
	return cells.size() - 1


## One flash of a cell, worked out whole from `seed`. Positions are world metres with the ground at `ground_y`:
## {kind, seed, dur, pos, to (where its light moves to), strokes [[t, strength, decay_s]], power 0..1}.
static func make_flash(cell: Dictionary, ground_y: float, seed: int, force_kind: int = -1) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var kind: int = Kind.GROUND if rng.randf() < GROUND_SHARE else Kind.CLOUD
	if force_kind >= 0:
		kind = force_kind
	var c := Vector3(_fin(cell.get("x_m", 0.0)), 0.0, _fin(cell.get("z_m", 0.0)))
	var base := ground_y + _fin(cell.get("base_m", 1200.0))
	var top := maxf(ground_y + _fin(cell.get("top_m", 9000.0)), base + 1500.0)
	var r := maxf(_fin(cell.get("radius_m", 3000.0)), 800.0)
	var ang := rng.randf() * TAU
	var off := Vector3(cos(ang), 0.0, sin(ang)) * r * sqrt(rng.randf())
	var out := {"kind": kind, "seed": seed, "power": rng.randf_range(0.45, 1.0)}
	var strokes: Array = []
	if kind == Kind.GROUND:
		# Not only straight down: a bolt comes out of the base and can land well outside it.
		var foot := c + off * rng.randf_range(0.6, 1.35)
		foot.y = ground_y
		out["foot"] = foot
		out["pos"] = Vector3(c.x + off.x * 0.5, base + 400.0, c.z + off.z * 0.5)
		out["to"] = out["pos"]
		var t := LEADER_S
		for i in 1 + int(4.99 * rng.randf() * rng.randf()):
			strokes.append([t, rng.randf_range(0.55, 1.0) if i > 0 else 1.0, rng.randf_range(0.025, 0.05)])
			t += rng.randf_range(0.04, 0.1)
		# In about a third of them a current goes on flowing: the channel stays lit.
		if rng.randf() < 0.35:
			strokes.append([t - 0.02, 0.35, rng.randf_range(0.12, 0.25)])
			t += 0.2
		out["dur"] = t + 0.15
	else:
		# Between the charge in the middle of the tower and the ice above; a third of them run out along the anvil.
		var h := lerpf(base, top, rng.randf_range(0.3, 0.8))
		var p := Vector3(c.x + off.x * 0.6, h, c.z + off.z * 0.6)
		var reach := rng.randf_range(0.2, 0.8) * r
		var anvil := _fin(cell.get("anvil_radius_m", 0.0))
		var q := p + Vector3(cos(ang + 1.9), 0.0, sin(ang + 1.9)) * reach
		if anvil > 4000.0 and rng.randf() < 0.33:
			p.y = ground_y + _fin(cell.get("anvil_base_m", 9000.0)) + 500.0
			q = p + Vector3(cos(ang), 0.0, sin(ang)) * anvil * rng.randf_range(0.25, 0.6)
		out["pos"] = p
		out["to"] = q
		var t := 0.0
		var dur := rng.randf_range(0.3, 1.0)
		while t < dur:
			strokes.append([t, rng.randf_range(0.25, 1.0), rng.randf_range(0.03, 0.12)])
			t += rng.randf_range(0.03, 0.2)
		out["dur"] = dur + 0.35
	out["strokes"] = strokes
	return out


## How bright a flash is `t` seconds after it began, 0..~1: the sum of its strokes, each up at once and dying away.
static func level(flash: Dictionary, t: float) -> float:
	var sum := 0.0
	for s in flash.get("strokes", []):
		var dt := t - float(s[0])
		if dt >= 0.0:
			sum += float(s[1]) * exp(-dt / float(s[2]))
	return minf(sum, 1.3) * float(flash.get("power", 1.0))


## The same averaged over the `dt` seconds before t: what a frame that long sees, so that a stroke between two
## frames is not missed.
static func level_over(flash: Dictionary, t: float, dt: float) -> float:
	if dt <= 0.0:
		return level(flash, t)
	var n := clampi(ceili(dt / 0.008), 1, 8)
	var best := 0.0
	for i in n:
		best = maxf(best, level(flash, t - dt * float(i) / float(n)))
	return best


## Where in the cloud its light is at t.
static func light_pos(flash: Dictionary, t: float) -> Vector3:
	var a: Vector3 = flash["pos"]
	return a.lerp(flash["to"], clampf(t / maxf(float(flash["dur"]), 0.01), 0.0, 1.0))


## How far below the flat world a thing `dist_m` away stands: the sky draws its storms that much lower.
static func drop_m(dist_m: float) -> float:
	return dist_m * dist_m / (2.0 * EARTH_R_M)


## A bolt's shape from `top` to `foot`: segments [a, b, width 0..1, brightness 0..1, place 0..1 down the bolt].
## A midpoint walk (each half displaced sideways, the displacement shrinking by half), with branches that leave it
## downward and die in the air.
static func bolt(top: Vector3, foot: Vector3, seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var pts := _walk(top, foot, 0.21, 6, rng)
	var out: Array = []
	_add(out, pts, 1.0, 1.0, 0.0, 1.0)
	var length := top.distance_to(foot)
	var n := rng.randi_range(4, 8)
	for i in n:
		var k := rng.randi_range(4, pts.size() - 12)
		var at := float(k) / float(pts.size() - 1)
		var down := (foot - top).normalized()
		var side := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.2, 0.1), rng.randf_range(-1.0, 1.0)).normalized()
		var reach := length * rng.randf_range(0.16, 0.48) * (1.0 - 0.6 * at)
		var b := _walk(pts[k], pts[k] + (down * 0.75 + side * 0.75) * reach, 0.2, 4, rng)
		_add(out, b, 0.6, rng.randf_range(0.45, 0.9), at, minf(at + reach / length, 1.0))
		if rng.randf() < 0.5:
			var k2 := rng.randi_range(3, b.size() - 4)
			var c := _walk(b[k2], b[k2] + (down * 0.6 + side.rotated(Vector3.UP, 1.3) * 0.8) * reach * 0.4, 0.22, 3, rng)
			_add(out, c, 0.4, 0.35, at, minf(at + reach / length, 1.0))
	return out


static func _walk(a: Vector3, b: Vector3, jag: float, depth: int, rng: RandomNumberGenerator) -> PackedVector3Array:
	var pts := PackedVector3Array([a, b])
	var amp := a.distance_to(b) * jag
	for d in depth:
		var next := PackedVector3Array()
		for i in pts.size() - 1:
			var p := pts[i]
			var q := pts[i + 1]
			next.append(p)
			next.append((p + q) * 0.5 + Vector3(rng.randfn(), rng.randfn() * 0.35, rng.randfn()) * amp * 0.42)
		next.append(pts[pts.size() - 1])
		pts = next
		amp *= 0.56
	return pts


static func _add(out: Array, pts: PackedVector3Array, width: float, bright: float, at0: float, at1: float) -> void:
	var n := pts.size() - 1
	for i in n:
		var f := float(i) / float(n)
		# A branch thins out to nothing; the main channel does not.
		var tail := 1.0 if width >= 1.0 else 1.0 - f
		out.append([pts[i], pts[i + 1], width * (0.5 + 0.5 * tail), bright * tail, lerpf(at0, at1, f)])


## What a flash `dist_m` away puts on the land here, as a light's energy (est): close by it is a second of day,
## ten kilometres off a flicker.
static func ground_energy(dist_m: float, lvl: float) -> float:
	var d := maxf(dist_m, 300.0) / 1800.0
	return lvl * 3.2 / (1.0 + d * d)


## The thunder of a flash `dist_m` away: {} when it is not heard, else {delay_s, db, pitch, cutoff_hz, claps}.
## Near: a sharp crack. Far: what is left is the low end, drawn out, because the far end of the channel is heard later.
static func thunder(dist_m: float, kind: int, power: float) -> Dictionary:
	if not is_finite(dist_m) or dist_m > THUNDER_MAX_M * (1.0 if kind == Kind.GROUND else 0.7):
		return {}
	var d := maxf(dist_m, 250.0)
	var far := clampf(log(d / 400.0) / log(THUNDER_MAX_M / 400.0), 0.0, 1.0)
	return {
		"delay_s": dist_m / SOUND_MPS,
		"db": lerpf(8.0, -24.0, far) + lerpf(-4.0, 0.0, clampf(power, 0.0, 1.0)) - (5.0 if kind == Kind.CLOUD else 0.0),
		"pitch": lerpf(1.05, 0.55, far),
		"cutoff_hz": 12000.0 * pow(0.035, far),
		"claps": 1 + roundi(2.0 * far),
	}


static func _fin(x: Variant, d: float = 0.0) -> float:
	var v := float(x)
	return v if is_finite(v) else d
