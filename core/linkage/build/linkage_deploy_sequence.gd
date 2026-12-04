class_name LinkageDeploySequence
extends RefCounted
## How a crew deploys a Linkage Lab structure one copy at a time: each hex of a
## radial array (a Constellation's five) is opened at a clear STAGING spot
## outside the array, then lifted and walked round the outside of the array
## and in to its slot, next to the one before. A part-open hex is wider than a
## deployed one, so the copies can never open together where they stand.
##
## Two ways in (F-041):
##   - PREASSEMBLED (a scheduled deploy: festivals, the first arrival): each
##     hex arrives folded flat but assembled, a bundle in the yard. The crew
##     carries a bundle to the staging spot, opens it, and walks it home.
##   - ASSEMBLED HERE (a crew build from the Lab, a rehearsal): each hex is
##     put together at the staging spot at the crew's part-open pose
##     (LinkageStructureBuilder.crew_pose_angle), then opened and walked home.
##   - FROM HOME (the player's own Interact on a placed array): every hex
##     stands folded in its own slot. Each in turn is lifted straight out to
##     the staging ring, walked round to the staging spot, opened there and
##     walked home; stowing plays it backwards.
## A structure with no radial array is one hex whose staging spot is its own
## place (no walk).
##
## Frame: the placed structure's own (the ModelRoot's local frame: metres, the
## lowest beam on y 0). A hex is drawn by a single-copy LinkageStructureBuilder
## (radial off, centre_fixed) whose node transform `xf` comes from state_at.
## Time: build seconds. A pack-up plays the same timeline backwards. Pure.

const INCH := 0.0254
## Walking speeds (m/s): a bundle carried by four, a deployed hex walked by
## the whole crew (a slow, careful shuffle), the lift at either end.
const CARRY_MS := 0.8
const MOVE_MS := 0.45
const HANDLE_S := 30.0
const LIFT_S := 20.0
const SET_S := 20.0
## Opening one hex at the staging spot, the crew walking it open.
const UNFOLD_S := 120.0
## Putting one hex together at the staging spot, by a crew of ASSEMBLE_CREW.
const ASSEMBLE_S := 2700.0
const ASSEMBLE_CREW := 6
## Clearance kept between a hex being opened and anything already placed.
const MARGIN_M := 1.2
## How high a carried bundle and a walked hex ride off the ground.
const CARRY_LIFT_M := 0.45
const MOVE_LIFT_M := 0.15
## Path samples along a walk (metres between).
const PATH_STEP_M := 0.5
const FOLD_SAMPLES := 12
## Bundles lie side by side in the yard this far apart (centres, metres).
const BUNDLE_GAP_M := 0.4

const KIND_CARRY := "carry"
const KIND_ASSEMBLE := "assemble"
const KIND_UNFOLD := "unfold"
const KIND_MOVE := "move"
const KIND_FETCH := "fetch"


## One copy's params (the radial array off): what a hex builder draws.
static func single_params(p: LinkageParams) -> LinkageParams:
	var q := p.duplicate_params()
	var mode: Variant = q.extra.get("mode")
	if mode is Dictionary and (mode as Dictionary).get("radialArray") is Dictionary:
		var m2: Dictionary = (mode as Dictionary).duplicate(true)
		(m2["radialArray"] as Dictionary)["enabled"] = false
		q.extra["mode"] = m2
	return q


## True when the crew deploys this design copy by copy (a radial array).
static func is_array(p: LinkageParams) -> bool:
	return not LinkageRadialArray.deployed_plan(p).is_empty()


## Plan a deploy. opts: crew (int, 6), preassembled (bool, true), stage_dir
## (Vector2, the side the staging spot and the yard go; default through the
## array's open slot, else -z), assemble_s (seconds a hex takes to put
## together, ASSEMBLE_S for ASSEMBLE_CREW), from_home (bool: the hexes start
## folded in their own slots, not in the yard).
static func plan(p: LinkageParams, opts: Dictionary = {}) -> Dictionary:
	var crew := clampi(int(opts.get("crew", 6)), 1, 12)
	var from_home := bool(opts.get("from_home", false))
	var pre := bool(opts.get("preassembled", true)) or from_home
	var one := single_params(p)
	var stowed := maxf(LinkageKinematics.effective_min_fold_angle(one), LinkageKinematics.MIN_FOLD_ANGLE)
	var deployed := LinkageKinematics.optimal_closed_angle(one)
	var crew_pose := LinkageStructureBuilder.crew_pose_angle(one)
	var start_fold := stowed if pre else crew_pose
	# One hex: its middle at the deployed pose (inches) and how far it reaches
	# from its middle at any pose (a part-open hex is the widest).
	var dep_fr := LinkageSolver.solve(one, deployed)
	var c_in := LinkageStructureBuilder.plan_centre_of(dep_fr) / INCH
	var c_m := Vector3(c_in.x, 0.0, c_in.z) * INCH
	var r_dep := _reach(dep_fr.get("beams", []))
	var r_max := r_dep
	for k in FOLD_SAMPLES + 1:
		var a := lerpf(start_fold, deployed, float(k) / float(FOLD_SAMPLES))
		r_max = maxf(r_max, _reach(LinkageSolver.solve(one, a).get("beams", [])))
	# The slots (metres), in the order the crew fills them.
	var pl := LinkageRadialArray.deployed_plan(p)
	var slots: Array = []
	var anchor := Vector2.ZERO
	var gap_dir := Vector2.ZERO
	if pl.is_empty():
		slots.append({"slot": 0, "basis": Basis(), "origin": Vector3.ZERO})
		anchor = Vector2(c_m.x, c_m.z)
	else:
		var a2: Vector2 = pl["anchor"]
		anchor = a2 * INCH
		for sl in pl.get("slots", []):
			var xf := LinkageRadialArray.slot_transform(pl, sl)
			if bool(sl.get("hidden", false)):
				if gap_dir == Vector2.ZERO:
					var gm := xf * c_in * INCH
					gap_dir = (Vector2(gm.x, gm.z) - anchor).normalized()
				continue
			slots.append({"slot": int(sl["slot"]), "basis": xf.basis, "origin": xf.origin * INCH})
	for s in slots:
		var d := s as Dictionary
		var mid: Vector3 = (d["basis"] as Basis) * c_m + (d["origin"] as Vector3)
		d["mid"] = Vector2(mid.x, mid.z)
	var dir: Vector2 = opts.get("stage_dir", Vector2.ZERO)
	if dir.length() < 1e-6:
		dir = gap_dir if gap_dir.length() > 0.5 else Vector2(0.0, -1.0)
	dir = dir.normalized()
	var ring_r := 0.0
	for s in slots:
		ring_r = maxf(ring_r, ((s as Dictionary)["mid"] as Vector2).distance_to(anchor))
	var arr := slots.size() > 1
	var stage_r := ring_r + r_dep + r_max + MARGIN_M if arr else 0.0
	var stage := anchor + dir * stage_r if arr else ((slots[0] as Dictionary)["mid"] as Vector2)
	var yard := stage + dir * (r_max + 2.5) if arr else stage + dir * (r_max + 2.5)
	# Fill order: round the ring from beside the staging side, one way, each
	# next to the last.
	var th_s := dir.angle()
	slots.sort_custom(func(x, y) -> bool:
		var ax := fposmod(((x["mid"] as Vector2) - anchor).angle() - th_s, TAU)
		var ay := fposmod(((y["mid"] as Vector2) - anchor).angle() - th_s, TAU)
		return ax < ay)
	var n := slots.size()
	# The yard: the bundles side by side across the staging direction.
	var across := Vector2(-dir.y, dir.x)
	# Each bundle lies turned to its own slot, so they are spaced by how far a
	# folded hex reaches, not by its narrow side.
	var bundle_w := 2.0 * _reach(LinkageSolver.solve(one, stowed).get("beams", []))
	var steps: Array = []
	var hexes: Array = []
	var t := 0.0
	var assemble_s := float(opts.get("assemble_s", ASSEMBLE_S)) * float(ASSEMBLE_CREW) / float(maxi(crew, 1))
	for i in n:
		var s: Dictionary = slots[i]
		var basis: Basis = s["basis"]
		var home: Vector2 = s["mid"]
		var pile := yard + across * (float(i) - float(n - 1) * 0.5) * (bundle_w + BUNDLE_GAP_M)
		var hx := {"slot": int(s["slot"]), "basis": basis, "home": home, "pile": pile, "order": i}
		hexes.append(hx)
		if from_home:
			if arr:
				var out := _walk_out(home, stage, anchor, stage_r)
				var s0 := LIFT_S + _path_len(out) / MOVE_MS + SET_S
				steps.append({"hex": i, "kind": KIND_FETCH, "t0": t, "t1": t + s0,
					"path": out, "fold_a": stowed, "fold_b": stowed})
				t += s0
		elif pre:
			var d1 := pile.distance_to(stage)
			var s1 := HANDLE_S + d1 / CARRY_MS
			steps.append({"hex": i, "kind": KIND_CARRY, "t0": t, "t1": t + s1,
				"path": _line(pile, stage), "fold_a": stowed, "fold_b": stowed})
			t += s1
		else:
			steps.append({"hex": i, "kind": KIND_ASSEMBLE, "t0": t, "t1": t + assemble_s,
				"path": PackedVector2Array([stage]), "fold_a": crew_pose, "fold_b": crew_pose})
			t += assemble_s
		steps.append({"hex": i, "kind": KIND_UNFOLD, "t0": t, "t1": t + UNFOLD_S,
			"path": PackedVector2Array([stage]), "fold_a": start_fold, "fold_b": deployed})
		t += UNFOLD_S
		if arr:
			var prev: Variant = (hexes[i - 1] as Dictionary)["home"] if i > 0 else null
			var path := _walk_home(stage, home, anchor, stage_r, prev, r_dep)
			var s3 := LIFT_S + _path_len(path) / MOVE_MS + SET_S
			steps.append({"hex": i, "kind": KIND_MOVE, "t0": t, "t1": t + s3,
				"path": path, "fold_a": deployed, "fold_b": deployed})
			t += s3
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in [anchor, stage, yard]:
		lo = lo.min(q)
		hi = hi.max(q)
	for hx in hexes:
		lo = lo.min((hx as Dictionary)["home"])
		hi = hi.max((hx as Dictionary)["home"])
		lo = lo.min((hx as Dictionary)["pile"])
		hi = hi.max((hx as Dictionary)["pile"])
	lo -= Vector2.ONE * r_max
	hi += Vector2.ONE * r_max
	var h_top := 3.0
	return {"makespan": t, "crew": crew, "blocked": [], "preassembled": pre, "from_home": from_home,
		"hexes": hexes, "steps": steps, "stage": stage, "yard": yard, "anchor": anchor,
		"dir": dir, "stage_r": stage_r, "ring_r": ring_r, "r_dep": r_dep, "r_max": r_max,
		"centre": c_m, "stowed": stowed, "deployed": deployed, "crew_pose": crew_pose,
		"array": arr, "yard_side": "-z",
		"radius_m": maxf((hi - lo).length() * 0.5, 4.0),
		"bounds": AABB(Vector3(lo.x, 0.0, lo.y), Vector3(hi.x - lo.x, h_top, hi.y - lo.y))}


## The step running at build time t ({} before the first / after the last).
static func step_at(tl: Dictionary, t: float) -> Dictionary:
	var steps: Array = tl.get("steps", [])
	for s in steps:
		if t >= float(s["t0"]) and t < float(s["t1"]):
			return s
	return {}


## What is where at build time t: {hexes: [{xf, fold, reveal (-1 = none),
## visible, state}], workers: [...], stage (words), hex (index), kind}.
static func state_at(tl: Dictionary, t: float) -> Dictionary:
	var hexes: Array = tl.get("hexes", [])
	var steps: Array = tl.get("steps", [])
	var c_m: Vector3 = tl["centre"]
	var pre := bool(tl.get("preassembled", true))
	var out_h: Array = []
	for i in hexes.size():
		var hx: Dictionary = hexes[i]
		var basis: Basis = hx["basis"]
		var st := {"visible": true, "fold": float(tl["deployed"]), "reveal": -1.0, "state": "placed",
			"mid": hx["home"], "lift": 0.0}
		var first: Dictionary = {}
		var cur: Dictionary = {}
		for s in steps:
			if int(s["hex"]) != i:
				continue
			if first.is_empty():
				first = s
			if t >= float(s["t0"]) and t < float(s["t1"]):
				cur = s
		if not first.is_empty() and t < float(first["t0"]):
			if bool(tl.get("from_home", false)):
				st = {"visible": true, "fold": float(tl["stowed"]), "reveal": -1.0, "state": "folded",
					"mid": hx["home"], "lift": 0.0}
			elif pre:
				st = {"visible": true, "fold": float(tl["stowed"]), "reveal": -1.0, "state": "bundle",
					"mid": hx["pile"], "lift": 0.0}
			else:
				st = {"visible": false, "fold": float(tl["crew_pose"]), "reveal": 0.0, "state": "waiting",
					"mid": tl["stage"], "lift": 0.0}
		elif not cur.is_empty():
			var u := clampf((t - float(cur["t0"])) / maxf(float(cur["t1"]) - float(cur["t0"]), 1e-6), 0.0, 1.0)
			st = _hex_in_step(tl, cur, u)
		out_h.append({"xf": _hex_xf(basis, c_m, st["mid"], float(st["lift"])), "fold": float(st["fold"]),
			"reveal": float(st["reveal"]), "visible": bool(st["visible"]), "state": str(st["state"]),
			"mid": st["mid"]})
	var cur_step := step_at(tl, t)
	return {"hexes": out_h, "workers": _workers(tl, cur_step, t, out_h),
		"hex": int(cur_step.get("hex", -1)), "kind": str(cur_step.get("kind", "")),
		"stage": stage_words(tl, cur_step)}


## The words a progress line shows for a step.
static func stage_words(tl: Dictionary, s: Dictionary) -> String:
	if s.is_empty():
		return ""
	var n := (tl.get("hexes", []) as Array).size()
	var which := I18n.f("hex {i} of {n}", {"i": "%d" % (int(s["hex"]) + 1), "n": "%d" % n}) if n > 1 \
		else I18n.t("the frame")
	match str(s["kind"]):
		KIND_CARRY:
			return I18n.f("carry {which} out folded", {"which": which})
		KIND_ASSEMBLE:
			return I18n.f("put {which} together", {"which": which})
		KIND_UNFOLD:
			return I18n.f("open {which}", {"which": which})
		KIND_MOVE:
			return I18n.f("walk {which} into place", {"which": which})
		KIND_FETCH:
			return I18n.f("lift {which} out to open it", {"which": which})
	return ""


## The same in teardown words (a pack-up plays the timeline backwards).
static func strike_words(tl: Dictionary, s: Dictionary) -> String:
	if s.is_empty():
		return ""
	var n := (tl.get("hexes", []) as Array).size()
	var which := I18n.f("hex {i} of {n}", {"i": "%d" % (int(s["hex"]) + 1), "n": "%d" % n}) if n > 1 \
		else I18n.t("the frame")
	match str(s["kind"]):
		KIND_CARRY:
			return I18n.f("carry {which} back to the yard", {"which": which})
		KIND_ASSEMBLE:
			return I18n.f("take {which} apart", {"which": which})
		KIND_UNFOLD:
			return I18n.f("fold {which}", {"which": which})
		KIND_MOVE:
			return I18n.f("walk {which} out", {"which": which})
		KIND_FETCH:
			return I18n.f("walk {which} back folded", {"which": which})
	return ""


# ---------------------------------------------------------------------------

static func _hex_in_step(tl: Dictionary, s: Dictionary, u: float) -> Dictionary:
	var kind := str(s["kind"])
	var path: PackedVector2Array = s["path"]
	match kind:
		KIND_CARRY:
			var e := smoothstep(0.0, 1.0, u)
			var lift := CARRY_LIFT_M * _lift_ramp(u, 0.12)
			return {"visible": true, "fold": float(s["fold_a"]), "reveal": -1.0, "state": "carried",
				"mid": _along(path, e), "lift": lift}
		KIND_ASSEMBLE:
			return {"visible": true, "fold": float(s["fold_a"]), "reveal": u, "state": "assembling",
				"mid": path[0], "lift": 0.0}
		KIND_UNFOLD:
			return {"visible": true, "fold": lerpf(float(s["fold_a"]), float(s["fold_b"]), smoothstep(0.0, 1.0, u)),
				"reveal": -1.0, "state": "opening", "mid": path[0], "lift": 0.0}
		KIND_MOVE, KIND_FETCH:
			var d := float(s["t1"]) - float(s["t0"])
			var a := LIFT_S / maxf(d, 1e-6)
			var b := 1.0 - SET_S / maxf(d, 1e-6)
			var w := clampf((u - a) / maxf(b - a, 1e-6), 0.0, 1.0)
			var lift := MOVE_LIFT_M * (smoothstep(0.0, a, u) if u < a else (1.0 - smoothstep(b, 1.0, u) if u > b else 1.0))
			return {"visible": true, "fold": float(s["fold_a"]), "reveal": -1.0, "state": "walked",
				"mid": _along(path, w), "lift": lift}
	return {"visible": true, "fold": float(tl["deployed"]), "reveal": -1.0, "state": "placed",
		"mid": path[path.size() - 1], "lift": 0.0}


static func _lift_ramp(u: float, edge: float) -> float:
	if u < edge:
		return smoothstep(0.0, edge, u)
	if u > 1.0 - edge:
		return 1.0 - smoothstep(1.0 - edge, 1.0, u)
	return 1.0


## A hex builder's node transform that puts its middle at `mid` (site xz).
static func _hex_xf(basis: Basis, c_m: Vector3, mid: Vector2, lift: float) -> Transform3D:
	var m3 := Vector3(mid.x, lift, mid.y)
	return Transform3D(basis, m3 - basis * c_m)


## The crew: carriers at a bundle, the whole crew round a hex being put
## together, opened or walked; the rest wait by the staging spot.
static func _workers(tl: Dictionary, s: Dictionary, t: float, hexes: Array) -> Array:
	var n := int(tl.get("crew", 6))
	var stage: Vector2 = tl["stage"]
	var dir: Vector2 = tl["dir"]
	var out: Array = []
	var kind := str(s.get("kind", ""))
	var hx: Dictionary = hexes[int(s["hex"])] if not s.is_empty() else {}
	var mid: Vector2 = hx.get("mid", stage) if not hx.is_empty() else stage
	var r := float(tl["r_dep"])
	if kind == KIND_UNFOLD and not s.is_empty():
		var u := clampf((t - float(s["t0"])) / maxf(float(s["t1"]) - float(s["t0"]), 1e-6), 0.0, 1.0)
		r = lerpf(float(tl["r_max"]) * 0.55, float(tl["r_dep"]), smoothstep(0.0, 1.0, u))
	elif kind == KIND_ASSEMBLE:
		r = float(tl["r_max"]) * 0.75
	var busy := n
	if kind == KIND_CARRY:
		busy = mini(n, 4)
	for w in n:
		var pos: Vector2
		var face: Vector2
		var act := "idle"
		var clip := ""
		if kind.is_empty() or w >= busy:
			# Waiting off to the side of the staging spot.
			var across := Vector2(-dir.y, dir.x)
			pos = stage - dir * 1.5 + across * (float(w) - float(n - 1) * 0.5) * 1.1
			face = stage
		elif kind == KIND_CARRY:
			var along := Vector2.ZERO
			var path: PackedVector2Array = s["path"]
			if path.size() > 1:
				along = (path[path.size() - 1] - path[0]).normalized()
			var side := Vector2(-along.y, along.x)
			var fwd := 0.9 if w < 2 else -0.9
			var sd := 0.7 if w % 2 == 0 else -0.7
			pos = mid + along * fwd + side * sd
			face = pos + along
			act = "carry"
			clip = "carry_beam"
		else:
			var ang := TAU * float(w) / float(busy) + 0.3
			var rr := r + 0.45
			pos = mid + Vector2(cos(ang), sin(ang)) * rr
			face = mid
			act = "work"
			match kind:
				KIND_ASSEMBLE:
					clip = "fasten_bolt" if w % 2 == 0 else "place_beam"
				KIND_UNFOLD:
					clip = "hold_brace"
				KIND_MOVE, KIND_FETCH:
					clip = "lift_ring"
					act = "carry"
		out.append({"id": w, "pos": Vector3(pos.x, 0.0, pos.y), "face": Vector3(face.x, 0.0, face.y),
			"activity": act, "clip": clip, "u": 0.0, "rig": "", "grips": []})
	return out


## How far a hex reaches from its middle in plan (metres).
static func _reach(beams: Array) -> float:
	var c := LinkageStructureBuilder.plan_centre_of({"beams": beams})
	var m := 0.0
	for b in beams:
		for v in b["corners"]:
			var w := v as Vector3
			m = maxf(m, Vector2(w.x * INCH - c.x, w.z * INCH - c.z).length())
	return m


static func _line(a: Vector2, b: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := maxi(1, int(ceil(a.distance_to(b) / PATH_STEP_M)))
	for k in n + 1:
		out.append(a.lerp(b, float(k) / float(n)))
	return out


## From the staging spot round the outside of the array (at the staging
## radius, clear of every hex placed) to the bearing of an approach point,
## then in to the slot from the side AWAY from the hex placed before it (out
## from the array and away from that neighbour): it slides in beside its
## neighbour and only meets it when it is home. Each hex has at most that one
## neighbour home when it arrives (the ring is filled in order from beside
## the gap).
static func _walk_home(stage: Vector2, home: Vector2, anchor: Vector2, stage_r: float,
		prev: Variant = null, r_dep: float = 2.0) -> PackedVector2Array:
	var out_dir := (home - anchor).normalized()
	var app_dir := out_dir
	if prev is Vector2:
		app_dir = ((home - (prev as Vector2)).normalized() + out_dir).normalized()
	var app := home + app_dir * (2.0 * r_dep + MARGIN_M)
	var a0 := (stage - anchor).angle()
	var a1 := (app - anchor).angle()
	var da := wrapf(a1 - a0, -PI, PI)
	var out := PackedVector2Array()
	var arc_n := maxi(1, int(ceil(absf(da) * stage_r / PATH_STEP_M)))
	for k in arc_n + 1:
		var a := a0 + da * float(k) / float(arc_n)
		out.append(anchor + Vector2(cos(a), sin(a)) * stage_r)
	for leg in [_line(out[out.size() - 1], app), _line(app, home)]:
		for k in range(1, (leg as PackedVector2Array).size()):
			out.append((leg as PackedVector2Array)[k])
	return out


## A folded hex out of its slot: straight out from the array's middle to the
## staging ring (a folded hex is smaller than its slot, so going straight out
## never meets a neighbour), then round the ring to the staging spot.
static func _walk_out(home: Vector2, stage: Vector2, anchor: Vector2, stage_r: float) -> PackedVector2Array:
	var out_dir := (home - anchor).normalized()
	var ring_pt := anchor + out_dir * stage_r
	var out := _line(home, ring_pt)
	var a0 := out_dir.angle()
	var a1 := (stage - anchor).angle()
	var da := wrapf(a1 - a0, -PI, PI)
	var arc_n := maxi(1, int(ceil(absf(da) * stage_r / PATH_STEP_M)))
	for k in range(1, arc_n + 1):
		var a := a0 + da * float(k) / float(arc_n)
		out.append(anchor + Vector2(cos(a), sin(a)) * stage_r)
	return out


static func _path_len(path: PackedVector2Array) -> float:
	var l := 0.0
	for k in range(1, path.size()):
		l += path[k - 1].distance_to(path[k])
	return l


## The point `f` (0..1) of the way along a path, by length.
static func _along(path: PackedVector2Array, f: float) -> Vector2:
	if path.size() == 1:
		return path[0]
	var total := _path_len(path)
	var want := clampf(f, 0.0, 1.0) * total
	var acc := 0.0
	for k in range(1, path.size()):
		var seg := path[k - 1].distance_to(path[k])
		if acc + seg >= want:
			return path[k - 1].lerp(path[k], (want - acc) / maxf(seg, 1e-9))
		acc += seg
	return path[path.size() - 1]
