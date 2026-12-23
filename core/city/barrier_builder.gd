class_name BarrierBuilder
extends RefCounted

## What keeps a vehicle or a walker on a bridge (F-058 phase 5c), pure and worker-safe:
## a concrete barrier on motorways, a steel W-beam on ramps, main roads and high banks,
## a pipe rail on small bridges. Only where there is a drop, never across the mouth of
## a ramp. Draws into a DeckBuilder.Geo; the collider is the deck's own and knows
## nothing of this. Every size is an estimate after the usual road furniture.

const CONCRETE := "concrete"
const WBEAM := "wbeam"
const PIPE := "pipe"
## A bank this high beside the road gets a W-beam (m).
const EMBANK_M := 2.0
## How high each stands over what it stands on (m).
const HEIGHT := {CONCRETE: 0.81, WBEAM: 0.75, PIPE: 1.05}
## Posts stand this far apart (m).
const POST_STEP := {CONCRETE: 0.0, WBEAM: 3.8, PIPE: 2.0}
## Past this it is not drawn (m): a rail is a pixel wide long before, a wall is not.
const FAR_M := {CONCRETE: 420.0, WBEAM: 220.0, PIPE: 150.0}
## Half the foot of the concrete barrier (m): it fills the deck's edge strip.
const CONCRETE_HALF := 0.25


static func kind_for(cls: String, foot := false) -> String:
	if foot:
		return PIPE
	if cls in ["motorway", "trunk"]:
		return CONCRETE
	if cls.ends_with("_link") or cls in ["primary", "secondary"]:
		return WBEAM
	return PIPE


## True where a bank beside the road is high enough to be guarded.
static func bank_asks(drop_m: float) -> bool:
	return drop_m >= EMBANK_M


## The stretches of an edge that get a barrier: [[first segment, one past the last]].
## `open` = a byte a segment, 1 where another street joins the deck there.
static func runs(open: PackedByteArray) -> Array:
	var out: Array = []
	var from := -1
	for i in open.size() + 1:
		var shut := i < open.size() and open[i] == 0
		if shut and from < 0:
			from = i
		elif not shut and from >= 0:
			out.append([from, i])
			from = -1
	return out


## One stretch along `line` (points on what it stands on, at its middle); `out` = at each
## point the level unit vector away from the road.
static func emit(g: DeckBuilder.Geo, kind: String, line: PackedVector3Array, out: PackedVector3Array, tint_seed: float) -> void:
	if line.size() < 2:
		return
	match kind:
		CONCRETE:
			_concrete(g, line, out, tint_seed)
		WBEAM:
			_wbeam(g, line, out, tint_seed)
		_:
			_pipe(g, line, out, tint_seed)


## The section of a concrete barrier: [m toward the outside, m up], from the road's side over the top.
static func concrete_section() -> Array:
	var h: float = HEIGHT[CONCRETE]
	return [Vector2(-CONCRETE_HALF, 0.0), Vector2(-CONCRETE_HALF, 0.08), Vector2(-0.12, 0.33), Vector2(-0.08, h),
		Vector2(0.08, h), Vector2(CONCRETE_HALF, 0.0)]


static func _concrete(g: DeckBuilder.Geo, line: PackedVector3Array, out: PackedVector3Array, tint_seed: float) -> void:
	g.tint = DeckBuilder.tint(DeckBuilder.K_OPEN, tint_seed)
	var sec := concrete_section()
	var at := func(i: int, k: int) -> Vector3:
		return line[i] + out[i] * (sec[k] as Vector2).x + Vector3.UP * (sec[k] as Vector2).y
	for i in line.size() - 1:
		for k in sec.size() - 1:
			var face := Vector3.UP
			if k < 3:
				face = -out[i] + Vector3.UP * 0.2
			elif k > 3:
				face = out[i] + Vector3.UP * 0.1
			g.quad(at.call(i, k), at.call(i + 1, k), at.call(i + 1, k + 1), at.call(i, k + 1), face)
	for en in 2:    # its two cut ends
		var i := 0 if en == 0 else line.size() - 1
		var away := line[i] - line[1 if en == 0 else i - 1]
		g.quad(at.call(i, 0), at.call(i, 1), at.call(i, 2), at.call(i, 5), away)
		g.quad(at.call(i, 2), at.call(i, 3), at.call(i, 4), at.call(i, 5), away)


## Where posts stand along a line: indices and how far between two points [[i, f]].
static func posts(line: PackedVector3Array, step: float) -> Array:
	var ln := 0.0
	for i in line.size() - 1:
		ln += line[i].distance_to(line[i + 1])
	var n := maxi(1, roundi(ln / step))
	var out: Array = []
	var i := 0
	var done := 0.0
	for k in n + 1:
		var want := ln * float(k) / float(n)
		while i < line.size() - 2 and done + line[i].distance_to(line[i + 1]) < want:
			done += line[i].distance_to(line[i + 1])
			i += 1
		var seg := line[i].distance_to(line[i + 1])
		out.append([i, clampf((want - done) / maxf(seg, 1e-4), 0.0, 1.0)])
	return out


static func _wbeam(g: DeckBuilder.Geo, line: PackedVector3Array, out: PackedVector3Array, tint_seed: float) -> void:
	g.tint = DeckBuilder.tint(DeckBuilder.K_GALV, tint_seed)
	# The beam's two waves, seen from the road: [m toward the outside, m up].
	var sec := [Vector2(-0.1, 0.71), Vector2(-0.18, 0.63), Vector2(-0.11, 0.55), Vector2(-0.18, 0.47), Vector2(-0.1, 0.39)]
	var at := func(i: int, k: int) -> Vector3:
		return line[i] + out[i] * (sec[k] as Vector2).x + Vector3.UP * (sec[k] as Vector2).y
	for i in line.size() - 1:
		for k in sec.size() - 1:
			g.quad(at.call(i, k), at.call(i + 1, k), at.call(i + 1, k + 1), at.call(i, k + 1), -out[i])
		# Its back, flat: seen only from outside the road.
		g.quad(at.call(i, 0), at.call(i + 1, 0), at.call(i + 1, 4), at.call(i, 4), out[i])
	for q: Array in posts(line, POST_STEP[WBEAM]):
		var i := int(q[0])
		var p := line[i].lerp(line[i + 1], float(q[1]))
		var o := out[i].lerp(out[i + 1], float(q[1])).normalized()
		var along := Vector3(-o.z, 0.0, o.x)
		g.beam(p - o * 0.04 - Vector3.UP * 0.1, p - o * 0.04 + Vector3.UP * HEIGHT[WBEAM], o * 0.06, along * 0.04, true)


static func _pipe(g: DeckBuilder.Geo, line: PackedVector3Array, out: PackedVector3Array, tint_seed: float) -> void:
	g.tint = DeckBuilder.tint(DeckBuilder.K_GALV, tint_seed)
	var h: float = HEIGHT[PIPE]
	for i in line.size() - 1:
		var side := out[i] * 0.03
		g.beam(line[i] + Vector3.UP * h, line[i + 1] + Vector3.UP * h, side, Vector3.UP * 0.03)
		g.beam(line[i] + Vector3.UP * h * 0.55, line[i + 1] + Vector3.UP * h * 0.55, side * 0.7, Vector3.UP * 0.02)
		g.beam(line[i] + Vector3.UP * 0.14, line[i + 1] + Vector3.UP * 0.14, side * 0.7, Vector3.UP * 0.02)
	for q: Array in posts(line, POST_STEP[PIPE]):
		var i := int(q[0])
		var p := line[i].lerp(line[i + 1], float(q[1]))
		var o := out[i].lerp(out[i + 1], float(q[1])).normalized()
		var along := Vector3(-o.z, 0.0, o.x)
		g.beam(p - Vector3.UP * 0.02, p + Vector3.UP * h, o * 0.03, along * 0.03)
