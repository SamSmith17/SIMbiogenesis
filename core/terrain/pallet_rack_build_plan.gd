class_name PalletRackBuildPlan
extends RefCounted
## A crew building a pallet rack, piece by piece, as the Mars College build
## lab does it (Gene's "build-bay" sequence, engine/scenarios/build-bay.ts):
## people carry uprights and beams from the material piles, two raise each
## upright frame and HOLD it while two more seat the beams, the frames are let
## go once the bay is stable, then joists are fixed, sheets laid, steps,
## walls and the design's elements set, and at the end a visitor climbs
## onto the new deck.
##
## The plan is a job graph scheduled onto NAMED workers (the fabrication
## swarm's pattern, LinkageBuildTimeline): each worker walks to a job
## (1.3 m/s; 0.9 m/s loaded), waits for the crew, works and walks on.
## `state_at(plan, t)` is a pure function of build time — where every worker
## is and what they do, and where every piece of the rack is (in the pile,
## carried, lying staged, being raised / lifted in, installed) — so a build
## site (PalletRackBuildSite) poses its figures and pieces from it and the
## whole build scrubs with the clock.
##
## Verbs (the web engine's, scaled to whole racks):
##   carry     1–2 people take one piece (frames, beams) or a bundle (a cell's
##             joists, its sheets, an element's parts) from its pile to where
##             it is staged: walk to the pile, lift, carry, set down.
##   raise     two people stand a lying frame up about its base and keep
##             holding it ("hold") until the bay's release.
##   seat      two people seat a beam into both frames from the ground (up to
##             REACH_M); higher beams take four: two givers on the ground and
##             two installers up on the frames' bracing, after the release.
##   release   the bay's frames are let go once the beams within reach are
##             seated on both sides (the bay stands on its own).
##   fix / lay / hang / set   joists, deck sheets, wall sheets and step
##             treads go in one after another; "assemble" an element's parts.
##   visit     one person walks up onto the highest deck (by the stairs when
##             the design has some).
## Frames go up one at a time, bay after bay, rack row after rack row, so at
## most two frames are held at once: six people build any rack (the web
## scenario's crew), more build it faster.
##
## Units are BUILD UNITS (PalletRackBuilder.build_units_node): metres in the
## rack's build frame, ids = part ids ("post:r,bx", "beam:li,r,b,side",
## "joist:<cell>:i", "ply:<cell>:ix,iz", "tread:<key>:i", "wall:<face>,ia,iv",
## "el:<id>…"), a fused rack's prefixed "m<i>|".

const WALK_MPS := 1.3
const CARRY_MPS := 0.9
const T_LIFT_S := 4.0
const T_SET_S := 4.0
const T_RAISE_S := 40.0
const T_SEAT_S := 30.0
const T_SEAT_HIGH_S := 60.0
const T_RELEASE_S := 2.0
const T_JOIST_S := 25.0
const T_SHEET_S := 40.0
const T_TREAD_S := 20.0
const T_WALL_S := 45.0
const T_ELEMENT_S := 30.0
## A beam seated from the ground at most this high (m); higher: climbers.
const REACH_M := 2.0
## Pieces are carried this high (m).
const CARRY_H := 1.0
## Piles stand this far outside the rack's front.
const PILE_GAP_M := 3.0
## The material yard: each pile is stacks of one shape of piece, lying flat
## on timber bearers this tall, at most this high, at most this wide a row of
## pieces side by side, stacks this far apart, piles this far apart, a second
## row of piles this far behind the first.
const DUNNAGE_H := 0.09
const STACK_H := 1.1
const STACK_ROW_W := 1.25
const LAYER_GAP := 0.004
const STACK_GAP := 0.5
const PILE_SPACING := 1.2
const YARD_AISLE := 1.6
const PILE_ORDER := ["frames", "beams", "lumber", "sheets", "walls", "parts"]
## plan_units (any other structure): pieces per carry + fit, what fitting
## one looks like, seconds per piece, and the words for the progress line.
const PIECES_PER_JOB := {"frames": 1, "beams": 3, "sheets": 2, "parts": 4}
const PIECE_ACT := {"frames": "seat", "beams": "seat", "sheets": "lay", "parts": "assemble"}
const PIECE_S := {"frames": 30.0, "beams": 25.0, "sheets": 35.0, "parts": 20.0}
const PIECE_WORDS := {"frames": ["an upright", "uprights"], "beams": ["a strut", "struts"],
	"sheets": ["a panel", "panels"], "parts": ["a part", "parts"]}
## A pitched roof goes on in runs: rafters and sheets per job.
const ROOF_RAFTERS_PER_JOB := 5
const ROOF_SHEETS_PER_JOB := 6
## A carried bundle's underside, about hand height.
const CARRY_LOW := 0.8
## A bundle set down by the rack keeps this far clear of it.
const DROP_CLEAR := 0.3
## Workers stand this far off a piece.
const STAND_OFF_M := 0.6
## A carried bundle at least this wide (half-width, m) is carried by its two
## long sides; a narrower one is carried end to end along its length.
const CARRY_WIDE_M := 0.35
## How far a carrier's feet stand off the bundle's edge.
const CARRY_STAND_M := 0.22
## Hands go this far under the bundle's bottom edge.
const GRIP_UNDER_M := 0.015

## Activity -> clip (core/population/anims/) and the FabContextRig kind its
## tool / hands follow.
const CLIP_FOR := {"carry": "carry_beam", "lift": "place_beam", "set": "place_beam",
	"raise": "lift_ring", "hold": "hold_brace", "seat": "place_beam", "fix": "fasten_bolt",
	"lay": "place_beam", "hang": "fasten_bolt", "assemble": "fasten_bolt", "give": "place_beam"}
const RIG_FOR := {"carry": "carry", "lift": "place", "set": "place", "raise": "lift",
	"hold": "", "seat": "place", "fix": "fasten", "lay": "place", "hang": "fasten",
	"assemble": "fasten", "give": "place"}
## A clip the player picks for a process -> the rig its tool / hands follow.
const CLIP_RIG := {"place_beam": "place", "lift_ring": "lift", "carry_beam": "carry", "hold_brace": "",
	"fasten_bolt": "fasten", "wrench_nut": "fasten", "drill_hole": "drill", "saw_cut": "cut"}

## The fit-out's phases in their default order. with_prev: starts with the
## phase before it instead of after it; free: nothing waits for it.
const FITOUT_ORDER := [
	{"group": "decks", "with_prev": false},
	{"group": "steps", "with_prev": true, "free": true},
	{"group": "roof", "with_prev": false},
	{"group": "walls", "with_prev": true},
	{"group": "elements", "with_prev": true},
	{"group": "misc", "with_prev": true},
]
const FITOUT_GROUP_LABELS := {"decks": "Decks", "steps": "Steps", "roof": "Roof", "walls": "Walls",
	"elements": "Doors, slopes and fittings", "misc": "Everything else"}
## A process = a job's `proc` (else its kind): what the player tunes.
const PROC_LABELS := {
	"carry_frames": "Carry uprights", "carry_beams": "Carry beams", "carry_lumber": "Carry lumber",
	"carry_sheets": "Carry sheets", "carry_walls": "Carry wall sheets", "carry_parts": "Carry parts",
	"raise": "Raise and hold frames", "seat": "Seat low beams", "seat_high": "Seat high beams (from the frames)",
	"fix": "Fix joists, rafters and steps", "lay": "Lay deck and roof sheets", "hang": "Hang walls",
	"assemble": "Assemble fittings",
}
## Tuned offsets are clamped to this (m).
const TUNE_OFFSET_MAX_M := 2.0


# ---------------------------------------------------------------------------
# Planning
# ---------------------------------------------------------------------------

## Plan the build of `spec` (resolved or not) with `crew_n` people. `units` =
## the build units' meta (PalletRackBuilder.build_units_node(...).get_meta(
## "units")); {} builds them here. opts: {visit: bool (default true),
## yard_side: "-z" (in front, the default) | "+z" | "-x" | "+x" — the side of
## the rack the yard stands on (yard_side() picks the flattest)}.
static func plan(spec: Dictionary, crew_n: int, units: Dictionary = {}, opts: Dictionary = {}) -> Dictionary:
	crew_n = maxi(1, crew_n)
	var s := PalletRackBuilder.resolve_spec(spec)
	if units.is_empty():
		var n := PalletRackBuilder.build_units_node(s)
		units = n.get_meta("units", {})
		n.free()
	var bounds := AABB()
	var first := true
	for id in units:
		var bb: AABB = units[id]["aabb"]
		bounds = bb if first else bounds.merge(bb)
		first = false
	var P := {"jobs": [], "unit": {}, "units": units, "bounds": bounds, "piles": {},
		"stacks": [], "rec_order": [], "rests": {}, "spec": s,
		"yard_side": str(opts.get("yard_side", "-z")),
		"tuning": opts.get("tuning", {}) as Dictionary, "order_used": [], "group_labels": {}}
	# Modules in order: a fused rack's racks go up one after another.
	var mods := {}
	for id in units:
		var pre := (str(id).get_slice("|", 0) + "|") if str(id).contains("|") else ""
		if not mods.has(pre):
			mods[pre] = []
		(mods[pre] as Array).append(str(id))
	var keys: Array = mods.keys()
	keys.sort()
	var mod_specs := PalletRackBuilder.rack_modules(s)
	# The racking first: every rack's frames and beams go up (one rack after
	# another), and only then the decks, roof, walls and the design's elements
	# of every rack — a crew does not deck a bay while the next frames are
	# still lying in the yard.
	var prev_end: Array = []
	var mods_planned: Array = []
	P["group"] = "racking"
	for pre in keys:
		var mi := 0 if str(pre).is_empty() else int(str(pre).trim_prefix("m").trim_suffix("|"))
		var ms: Dictionary = mod_specs[mini(mi, mod_specs.size() - 1)]["spec"]
		var m := _plan_racking(P, mods[pre], prev_end)
		m["cols"] = int(ms.get("column_count", 1))
		mods_planned.append(m)
		prev_end = m["done"]
	var racking: Array = []
	for m in mods_planned:
		racking.append_array(m["done"])
	if not mods_planned.is_empty():
		prev_end = []
		for m in mods_planned:
			prev_end.append_array(_plan_fitout(P, m, racking))
	if bool(opts.get("visit", true)) and bool((P["tuning"] as Dictionary).get("visit", true)):
		P["group"] = "visit"
		_plan_visit(P, prev_end)
	_apply_tuning_pre(P, crew_n)
	_layout_yard(P)
	_finish_carries(P)
	_apply_tuning_post(P)
	var sched := _schedule(P["jobs"], crew_n)
	var tl := {"jobs": P["jobs"], "unit": P["unit"], "workers": sched["workers"],
		"makespan": sched["makespan"], "blocked": sched["blocked"], "crew": crew_n,
		"bounds": bounds, "piles": P["piles"], "stacks": P["stacks"], "rests": P["rests"], "yard_side": P["yard_side"], "radius_m": bounds.size.length() * 0.5}
	_tuning_summary(P, tl)
	return tl


static func _unit_rec(P: Dictionary, id: String, pile_kind: String) -> Dictionary:
	var r := {"pile": Transform3D(), "staged": Transform3D(), "carry": -1, "install": -1, "i": 0, "n": 1,
		"raise": false, "pivot": Vector3.ZERO, "lie": 0.0, "kind": pile_kind, "fixed": false}
	P["unit"][id] = r
	(P["rec_order"] as Array).append(id)
	return r


## A staged pose the plan sets itself (a beam by its frames, a frame lying
## at its feet), not a bundle laid out at the drop.
static func _fix_staged(u: Dictionary, xf: Transform3D, at: Vector3) -> void:
	u["staged"] = xf
	u["fixed"] = true
	u["gxz_staged"] = Vector2(at.x, at.z)


static func _at(bas: Basis, c: Vector3, p: Vector3) -> Transform3D:
	return Transform3D(bas, p - bas * c)


static func _job(P: Dictionary, kind: String, units: Array, deps: Array, crew_min: int, crew_max: int,
		work_s: float, stands: Array, opts: Dictionary = {}) -> int:
	var jobs: Array = P["jobs"]
	var id := jobs.size()
	var j := {"id": id, "kind": kind, "units": units, "deps": deps.filter(func(d): return int(d) >= 0),
		"min": crew_min, "max": maxi(crew_min, crew_max), "work_s": work_s, "stands": stands,
		"t0": -1.0, "t1": -1.0, "crew": [], "hold": false, "release_of": [], "face": Vector3.ZERO,
		"group": str(P.get("group", ""))}
	j.merge(opts, true)
	jobs.append(j)
	return id


## Stand points round a piece: the two ends of its long horizontal axis, set
## out sideways; more people fill in along it.
static func _stands_round(bb: AABB, k: int, y: float = 0.0, away: Vector3 = Vector3.ZERO) -> Array:
	var c := bb.get_center()
	var along := Vector3.RIGHT if bb.size.x >= bb.size.z else Vector3.BACK
	var side := along.cross(Vector3.UP).normalized()
	if away.length() > 0.01 and side.dot(away) < 0.0:
		side = -side
	var half := maxf(bb.size.x, bb.size.z) * 0.5
	var off := (bb.size.z if along == Vector3.RIGHT else bb.size.x) * 0.5 + STAND_OFF_M
	var out: Array = []
	for i in k:
		var f := 0.0 if k == 1 else lerpf(-0.8, 0.8, float(i) / float(k - 1))
		var p := c + along * half * f + side * off
		out.append(Vector3(p.x, y, p.z))
	return out


## A carry job taking `ids` (one piece or a bundle) from the yard to `drop`
## (ground). Where they are picked up, the crew's stands, the bundle as it is
## set down and how high it is carried are worked out once the yard is laid
## out (_finish_carries). Returns the job id.
static func _carry(P: Dictionary, ids: Array, crew: int, drop: Vector3, deps: Array, label: String) -> int:
	var jid := _job(P, "carry", ids, deps, crew, crew, T_LIFT_S + T_SET_S, [],
		{"pick": Vector3.ZERO, "drop": Vector3(drop.x, 0.0, drop.z), "label": label,
		"proc": "carry_" + str(P["unit"][ids[0]]["kind"]) if P["unit"].has(ids[0]) else "carry_parts"})
	for id in ids:
		(P["unit"][id] as Dictionary)["carry"] = jid
	return jid


## One installing job over `ids`, one after another (sequential reveal).
static func _install(P: Dictionary, kind: String, ids: Array, crew_min: int, crew_max: int, per_s: float,
		deps: Array, stands: Array, label: String) -> int:
	var bb: AABB = P["units"][ids[0]]["aabb"]
	for id in ids:
		bb = bb.merge(P["units"][id]["aabb"])
	var jid := _job(P, kind, ids, deps, crew_min, crew_max, per_s * float(ids.size()) * float(crew_min),
		stands, {"label": label, "face": bb.get_center()})
	for i in ids.size():
		var u: Dictionary = P["unit"][ids[i]]
		u["install"] = jid
		u["i"] = i
		u["n"] = ids.size()
	return jid


## Job labels in words (the build site's progress line shows them).
static func _frame_name(fk: String) -> String:
	var b := fk.split(",")
	return I18n.f("upright frame {b}", {"b": "%d" % ((int(b[1]) + 1))}) if int(b[0]) == 0 		else I18n.f("upright frame {b} of row {b_2}", {"b": "%d" % (int(b[1]) + 1), "b_2": "%d" % (int(b[0]) + 1)})


static func _beam_name(bid: String) -> String:
	var k := (_parse(bid)[1] as String).get_slice(":", 1).split(",")
	if k.size() < 3:
		return "a beam"
	return I18n.f("a level-{k} beam of bay {k_2}", {"k": "%d" % (int(k[0]) + 1), "k_2": "%d" % (int(k[2]) + 1)})


static func _cell_name(ck: String) -> String:
	var b := ck.split(",")
	if b.size() < 3:
		return "a bay"
	return I18n.f("bay {b}, level {b_2}", {"b": "%d" % (int(b[0]) + 1), "b_2": "%d" % (int(b[2]) + 1)}) if b[1] == "0" 		else I18n.f("bay {b}, column {b_2}, level {b_3}", {"b": "%d" % (int(b[0]) + 1), "b_2": "%d" % (int(b[1]) + 1), "b_3": "%d" % (int(b[2]) + 1)})


static func _wall_name(wk: String) -> String:
	var b := wk.split(",")
	return I18n.f("the {b} wall", {"b": b[0]}) if b.size() < 2 or b[1] == "0" else I18n.f("the {b} wall, panel {b_2}", {"b": b[0], "b_2": "%d" % (int(b[1]) + 1)})


const _ELEMENT_WORDS := {"door": "the door", "window": "the window", "stair": "the stairs",
	"lean_to": "the slope", "railing": "the railing", "ladder": "the ladder", "stepped": "the big steps",
	"courtyard": "the courtyard"}


static func _element_name(P: Dictionary, eid: String) -> String:
	for m in PalletRackBuilder.rack_modules(P["spec"]):
		for e in ((m["spec"] as Dictionary).get("elements", []) as Array):
			if str((e as Dictionary).get("id", "")) == eid:
				return str(_ELEMENT_WORDS.get(str(e.get("type", "")), "a fitting"))
	return "a fitting"


static func _parse(id: String) -> Array:
	var leaf := id.get_slice("|", 1) if id.contains("|") else id
	return [leaf.get_slice(":", 0), leaf]


## A rack's pieces sorted by what they are; its frames raised and beams
## seated (the racking), chained after `prev_end`. Returns the buckets the
## fit-out needs and `done` = the jobs the racking ends with.
static func _plan_racking(P: Dictionary, ids: Array, prev_end: Array) -> Dictionary:
	var units: Dictionary = P["units"]
	var frames := {}      # "r,bx" -> id
	var beams := {}       # "r,b" -> [ids]
	var joists := {}      # cell -> [ids]
	var sheets := {}      # cell -> [ids]
	var treads := {}      # key -> [ids]
	var walls := {}       # "face,ia" -> [ids]
	var elems := {}       # eid -> [ids]
	var roof_joists: Array = []   # a pitched roof's rafters
	var roof_sheets: Array = []
	var roof_packing: Array = []
	var misc: Array = []
	ids.sort()
	for id in ids:
		var pr := _parse(id)
		var head: String = pr[0]
		var leaf: String = pr[1]
		match head:
			"post":
				frames[leaf.get_slice(":", 1)] = id
			"beam":
				var k := leaf.get_slice(":", 1).split(",")
				var rb := "%s,%s" % [k[1], k[2]]
				if not beams.has(rb):
					beams[rb] = []
				(beams[rb] as Array).append(id)
			"joist", "ply", "tread":
				var key := leaf.get_slice(":", 1)
				# A pitched roof's rafters and sheets ("joist:roof:3",
				# "ply:roof:2,5") are not deck cells.
				if key == "roof":
					(roof_joists if head == "joist" else roof_sheets).append(id)
					continue
				var d: Dictionary = joists if head == "joist" else (sheets if head == "ply" else treads)
				if not d.has(key):
					d[key] = []
				(d[key] as Array).append(id)
			"wall":
				var w := leaf.get_slice(":", 1).split(",")
				var wk := "%s,%s" % [w[0], w[1]]
				if not walls.has(wk):
					walls[wk] = []
				(walls[wk] as Array).append(id)
			"el":
				var eid := leaf.get_slice(":", 1)
				if not elems.has(eid):
					elems[eid] = []
				(elems[eid] as Array).append(id)
			"packing":
				roof_packing.append(id)
			_:
				misc.append(id)
	# ---- Frames and beams: row by row, bay by bay ----
	var rows := {}
	var max_bx := -1
	for fk in frames:
		rows[int(str(fk).get_slice(",", 0))] = true
		max_bx = maxi(max_bx, int(str(fk).get_slice(",", 1)))
	for rb in beams:
		rows[int(str(rb).get_slice(",", 0))] = true
		max_bx = maxi(max_bx, int(str(rb).get_slice(",", 1)) + 1)
	var row_list: Array = rows.keys()
	row_list.sort()
	var seat_of := {}     # beam id -> seat job
	var all_seats: Array = []
	var chain: Array = prev_end.duplicate()     # what the next raise waits for
	var raise_of := {}    # frame key -> raise job
	for r in row_list:
		for b in range(max_bx):
			var bay_beams: Array = beams.get("%d,%d" % [r, b], [])
			var fa := "%d,%d" % [r, b]
			var fb := "%d,%d" % [r, b + 1]
			if bay_beams.is_empty() and not frames.has(fa) and not frames.has(fb):
				continue
			var raised: Array = []
			for fk in [fa, fb]:
				if not frames.has(fk) or raise_of.has(fk):
					continue
				var fid: String = frames[fk]
				var fbb: AABB = units[fid]["aabb"]
				var u := _unit_rec(P, fid, "frames")
				# Lying with its base on its own base line, top away from the
				# frames already up (-X for the first, +X after).
				var sgn := -1.0 if int(str(fk).get_slice(",", 1)) == 0 else 1.0
				# It tips over the foot edge on that side, so lying it rests on
				# the ground rather than half in it.
				var pivot := Vector3(fbb.get_center().x + sgn * fbb.size.x * 0.5, 0.0, fbb.get_center().z)
				u["raise"] = true
				u["pivot"] = pivot
				u["lie"] = sgn * PI * 0.5
				var lie_xf := _pivot_xf(pivot, sgn * PI * 0.5)
				u["lie_xf"] = lie_xf
				var lie_c := lie_xf * fbb.get_center()
				var cj := _carry(P, [fid], 2, Vector3(lie_c.x, 0.0, lie_c.z), chain, "carry " + _frame_name(fk))
				_fix_staged(u, lie_xf, lie_c)
				var base := Vector3(pivot.x, 0.0, pivot.z)
				var top := lie_xf * Vector3(fbb.get_center().x, fbb.end.y - 0.3, fbb.get_center().z)
				var stands := [Vector3(base.x + sgn * 0.5, 0.0, fbb.get_center().z + fbb.size.z * 0.5 + 0.4),
					Vector3(top.x, 0.0, top.z + 0.6)]
				var rj := _job(P, "raise", [fid], [cj] + chain, 2, 2, T_RAISE_S * 2.0, stands,
					{"hold": true, "label": "raise and hold " + _frame_name(fk), "face": base})
				u["install"] = rj
				raise_of[fk] = rj
				raised.append(rj)
			# Beams of the bay: within reach from the ground, then a release,
			# then the high ones from the frames.
			bay_beams.sort_custom(func(a, c): return (units[a]["aabb"] as AABB).get_center().y < (units[c]["aabb"] as AABB).get_center().y)
			var seat_deps: Array = []
			for fk in [fa, fb]:
				if raise_of.has(fk):
					seat_deps.append(raise_of[fk])
			var low_chain: Array = seat_deps.duplicate()
			var high: Array = []
			var low_jobs: Array = []
			for bid in bay_beams:
				var bbb: AABB = units[bid]["aabb"]
				var bu := _unit_rec(P, bid, "beams")
				var c := bbb.get_center()
				var out := Vector3(0, 0, 1) if c.z > 0.0 else Vector3(0, 0, -1)
				var stage := Vector3(c.x, 0.06, c.z) + out * 0.46
				var cj := _carry(P, [bid], 2, stage, [], "carry " + _beam_name(bid))
				_fix_staged(bu, _at(Basis(), c, Vector3(stage.x, bbb.size.y * 0.5 + 0.003, stage.z)), stage)
				if c.y <= REACH_M:
					var sj := _install(P, "seat", [bid], 2, 2, T_SEAT_S, [cj] + low_chain,
						_stands_round(bbb, 2, 0.0, out), "seat " + _beam_name(bid))
					seat_of[bid] = sj
					low_chain = [sj]
					low_jobs.append(sj)
				else:
					high.append([bid, cj])
			var rel := _job(P, "release", [], low_jobs + seat_deps, 0, 0, T_RELEASE_S, [],
				{"release_of": raised, "label": I18n.f("release the frames of bay {b}, row {r}", {"b": "%d" % (b + 1), "r": "%d" % (r + 1)})})
			var hi_chain: Array = [rel]
			for h in high:
				var hid: String = h[0]
				var hbb: AABB = units[hid]["aabb"]
				var hc := hbb.get_center()
				var out2 := Vector3(0, 0, 1) if hc.z > 0.0 else Vector3(0, 0, -1)
				var climb := maxf(0.0, hc.y - 1.5)
				var st: Array = _stands_round(hbb, 2, climb, -out2) + _stands_round(hbb, 2, 0.0, out2)
				var sj2 := _install(P, "seat", [hid], 4, 4, T_SEAT_HIGH_S, [h[1]] + hi_chain, st, "seat " + _beam_name(hid) + " from the frames")
				P["jobs"][sj2]["proc"] = "seat_high"
				seat_of[hid] = sj2
				hi_chain = [sj2]
			all_seats.append_array(low_jobs)
			all_seats.append(hi_chain[0])
			chain = [rel]
	var structure_done: Array = chain.duplicate() + all_seats
	if structure_done.is_empty():
		structure_done = prev_end.duplicate()
	return {"done": structure_done, "seat_of": seat_of, "joists": joists, "sheets": sheets,
		"treads": treads, "walls": walls, "elems": elems, "misc": misc,
		"roof_joists": roof_joists, "roof_sheets": roof_sheets, "roof_packing": roof_packing}


## The rest of a rack once ALL the racking stands (`racking`): decks per
## cell, low levels first, then the pitched roof, the steps, the walls, the
## elements and anything left. Returns the jobs it ends with.
static func _plan_fitout(P: Dictionary, m: Dictionary, racking: Array) -> Array:
	var units: Dictionary = P["units"]
	var cols := int(m.get("cols", 1))
	var seat_of: Dictionary = m["seat_of"]
	var joists: Dictionary = m["joists"]
	var sheets: Dictionary = m["sheets"]
	var treads: Dictionary = m["treads"]
	var walls: Dictionary = m["walls"]
	var elems: Dictionary = m["elems"]
	var misc: Array = m["misc"]
	var structure_done: Array = racking.duplicate()
	var first_id: int = (P["jobs"] as Array).size()
	# Every phase's jobs depend on the racking only; the ORDER of the phases
	# (decks before the roof, walls and elements) is laid on afterwards by
	# _apply_order, which the player can change (crew_tuning.order).
	# ---- Decks: per cell, low levels first ----
	P["group"] = "decks"
	var cells := {}
	for k in joists:
		cells[k] = true
	for k in sheets:
		cells[k] = true
	var cell_list: Array = cells.keys()
	cell_list.sort_custom(func(a, c):
		var la := int(str(a).get_slice(",", 2))
		var lc := int(str(c).get_slice(",", 2))
		if la != lc:
			return la < lc
		return str(a) < str(c))
	var deck_jobs: Array = []
	for ck in cell_list:
		var bits := str(ck).split(",")
		# Every frame and beam of every rack first, then the beams carrying
		# the cell: its level, its bay, and the cell the beam's side faces.
		var deps: Array = structure_done.duplicate()
		if bits.size() >= 3:
			for bid in seat_of:
				var bk := (_parse(bid)[1] as String).get_slice(":", 1).split(",")
				if bk.size() >= 4 and bk[0] == bits[2] and bk[2] == bits[0] \
						and PalletRackBuilder._beam_cell(int(bk[1]), int(bk[3]), cols) == int(bits[1]):
					deps.append(seat_of[bid])
		var js: Array = joists.get(ck, [])
		var ss: Array = sheets.get(ck, [])
		var cbb := AABB()
		var cf := true
		for id in js + ss:
			cbb = units[id]["aabb"] if cf else cbb.merge(units[id]["aabb"])
			cf = false
		var y := cbb.get_center().y
		var stand_y := maxf(0.0, y - 1.5)
		var last := -1
		if not js.is_empty():
			for id in js:
				_unit_rec(P, id, "lumber")
			var cj := _carry(P, js, 2, Vector3(cbb.get_center().x, 0, cbb.position.z - 0.8), deps, "carry the joists for " + _cell_name(ck))
			last = _install(P, "fix", js, 1, 2, T_JOIST_S, [cj] + deps, _stands_round(cbb, 2, stand_y),
				"fix the joists of " + _cell_name(ck))
		if not ss.is_empty():
			for id in ss:
				_unit_rec(P, id, "sheets")
			var cj2 := _carry(P, ss, 2, Vector3(cbb.get_center().x + 0.4, 0, cbb.position.z - 1.6), deps, "carry the deck sheets for " + _cell_name(ck))
			last = _install(P, "lay", ss, 2, 2, T_SHEET_S, [cj2, last] + deps, _stands_round(cbb, 2, stand_y),
				"deck " + _cell_name(ck))
		deck_jobs.append(last)
	# ---- A pitched roof: the packing on the top beams, the rafters, then
	# the sheets a run at a time ----
	P["group"] = "roof"
	var finish: Array = []
	var roof_dep: Array = structure_done.duplicate()
	var packing: Array = m["roof_packing"]
	packing.sort_custom(func(a, c): return str(a).naturalnocasecmp_to(str(c)) < 0)
	if not packing.is_empty():
		var pbb := _bounds_of(P, packing)
		for id in packing:
			_unit_rec(P, id, "lumber")
		var cjp := _carry(P, packing, 2, Vector3(pbb.get_center().x, 0, pbb.position.z - 0.8), structure_done, "carry the roof packing")
		roof_dep = [_install(P, "fix", packing, 2, 2, T_JOIST_S, [cjp] + structure_done,
			_stands_round(pbb, 2, maxf(0.0, pbb.get_center().y - 1.5)), "fix the roof packing")]
	var rafters: Array = m["roof_joists"]
	rafters.sort_custom(func(a, c): return _leaf_num(a) < _leaf_num(c))
	var raft_jobs: Array = []
	for g in _chunks(rafters, ROOF_RAFTERS_PER_JOB):
		var rbb := _bounds_of(P, g)
		for id in g:
			_unit_rec(P, id, "lumber")
		var cjr := _carry(P, g, 2, Vector3(rbb.get_center().x, 0, rbb.position.z - 0.8), roof_dep, "carry rafters")
		raft_jobs.append(_install(P, "fix", g, 2, 2, T_JOIST_S, [cjr] + roof_dep,
			_stands_round(rbb, 2, maxf(0.0, rbb.get_center().y - 1.5)), "fix the rafters"))
	var rsheets: Array = m["roof_sheets"]
	rsheets.sort_custom(func(a, c): return str(a).naturalnocasecmp_to(str(c)) < 0)
	var sheet_dep: Array = raft_jobs if not raft_jobs.is_empty() else roof_dep
	for g in _chunks(rsheets, ROOF_SHEETS_PER_JOB):
		var sbb := _bounds_of(P, g)
		for id in g:
			_unit_rec(P, id, "sheets")
		var cjs := _carry(P, g, 2, Vector3(sbb.get_center().x, 0, sbb.position.z - 1.6), sheet_dep, "carry roof sheets")
		finish.append(_install(P, "lay", g, 2, 2, T_SHEET_S, [cjs] + sheet_dep,
			_stands_round(sbb, 2, maxf(0.0, sbb.get_center().y - 1.5)), "sheet the roof"))
	finish.append_array(raft_jobs)
	finish.append_array(roof_dep)
	# ---- Steps, walls, elements, the rest ----
	P["group"] = "steps"
	var tk: Array = treads.keys()
	tk.sort()
	for k in tk:
		var ts: Array = treads[k]
		var tbb := AABB()
		var tf := true
		for id in ts:
			_unit_rec(P, id, "lumber")
			tbb = units[id]["aabb"] if tf else tbb.merge(units[id]["aabb"])
			tf = false
		var cj := _carry(P, ts, 2, Vector3(tbb.get_center().x, 0, tbb.position.z - 0.8), structure_done, "carry the steps")
		finish.append(_install(P, "fix", ts, 1, 2, T_TREAD_S, [cj] + structure_done,
			_stands_round(tbb, 2, maxf(0.0, tbb.get_center().y - 1.5)), "set the steps"))
	P["group"] = "walls"
	var wk: Array = walls.keys()
	wk.sort()
	for k in wk:
		var ws: Array = walls[k]
		ws.sort()
		var wbb := AABB()
		var wf := true
		for id in ws:
			_unit_rec(P, id, "walls")
			wbb = units[id]["aabb"] if wf else wbb.merge(units[id]["aabb"])
			wf = false
		var outw := wbb.get_center() * Vector3(1, 0, 1)
		var cj := _carry(P, ws, 2, Vector3(wbb.get_center().x, 0, wbb.get_center().z) + outw.normalized() * 1.2,
			structure_done, "carry the sheets for " + _wall_name(k))
		finish.append(_install(P, "hang", ws, 2, 2, T_WALL_S, [cj] + structure_done,
			_stands_round(wbb, 2, 0.0, outw), "hang " + _wall_name(k)))
	P["group"] = "elements"
	var ek: Array = elems.keys()
	ek.sort()
	for k in ek:
		# An element in the order it is built: a slope's rafters (and the
		# joists back to the structure), its purlins, its cover, then the
		# sheets closing its ends — one job each, chained, so taking it
		# down runs the other way round.
		var by_stage := {}
		for id in elems[k]:
			var st := _el_stage(str(_parse(id)[1]))
			if not by_stage.has(st):
				by_stage[st] = []
			(by_stage[st] as Array).append(id)
		var stages: Array = by_stage.keys()
		stages.sort()
		var prev_el: Array = structure_done
		for st in stages:
			var es: Array = by_stage[st]
			es.sort_custom(func(a, c): return str(a).naturalnocasecmp_to(str(c)) < 0)
			var ebb := _bounds_of(P, es)
			for id in es:
				_unit_rec(P, id, "lumber" if int(st) <= 1 else ("sheets" if int(st) == 3 else "parts"))
			var oute := ebb.get_center() * Vector3(1, 0, 1)
			var drop := Vector3(ebb.get_center().x, 0, ebb.get_center().z) + oute.normalized() * 1.0
			var what := _element_name(P, k)
			var words: Array = EL_STAGE_WORDS.get(int(st), ["carry the parts of %s", "put up %s"]) \
				if stages.size() > 1 else ["carry the parts of %s", "put up %s"]
			var cj := _carry(P, es, 2, drop, prev_el, str(words[0]) % what)
			var ij := _install(P, "assemble" if int(st) == 2 else ("hang" if int(st) == 3 else "fix"), es, 2, 2,
				T_ELEMENT_S, [cj] + prev_el, _stands_round(ebb, 2, 0.0, oute), str(words[1]) % what)
			finish.append(ij)
			prev_el = [ij] + structure_done
	P["group"] = "misc"
	if not misc.is_empty():
		var mbb := AABB()
		var mf := true
		for id in misc:
			_unit_rec(P, id, "parts")
			mbb = units[id]["aabb"] if mf else mbb.merge(units[id]["aabb"])
			mf = false
		var cjm := _carry(P, misc, 2, mbb.get_center() * Vector3(1, 0, 1), structure_done, "carry the rest")
		finish.append(_install(P, "assemble", misc, 2, 2, T_ELEMENT_S, [cjm] + structure_done,
			_stands_round(mbb, 2), "finish"))
	var tuned_order: Array = (P["tuning"] as Dictionary).get("order", []) if P.has("tuning") else []
	_add_order_used(P, _apply_order(P, first_id, resolve_order(FITOUT_ORDER, tuned_order)))
	var labels: Dictionary = P.get("group_labels", {})
	labels.merge(FITOUT_GROUP_LABELS)
	P["group_labels"] = labels
	return finish + deck_jobs + structure_done


# ---------------------------------------------------------------------------
# Tuning (a placed record's crew_tuning): phase order, crew, clip, stands
# ---------------------------------------------------------------------------

## The phase order to plan with: the player's entries for groups this build
## has, in their order, then any group they did not list in its default place.
static func resolve_order(defaults: Array, tuned: Array) -> Array:
	var known := {}
	for e in defaults:
		known[str(e["group"])] = e
	var out: Array = []
	var seen := {}
	for e in tuned:
		if not e is Dictionary:
			continue
		var g := str((e as Dictionary).get("group", ""))
		if not known.has(g) or seen.has(g):
			continue
		out.append({"group": g, "with_prev": bool(e.get("with_prev", false)), "free": bool(e.get("free", false))})
		seen[g] = true
	for e in defaults:
		if not seen.has(str(e["group"])):
			out.append((e as Dictionary).duplicate())
	return out


## Lay the phase order onto the jobs from `first_id` on: each phase waits for
## the phases before it (with_prev: starts with the one before; free: nothing
## waits for it). Returns the entries for the groups that have jobs.
static func _apply_order(P: Dictionary, first_id: int, entries: Array) -> Array:
	var by := {}
	for j in P["jobs"]:
		if int(j["id"]) < first_id:
			continue
		var g := str(j.get("group", ""))
		if not by.has(g):
			by[g] = []
		(by[g] as Array).append(j)
	var used: Array = []
	var gate: Array = []
	var phase_sinks: Array = []
	for e in entries:
		var g := str(e["group"])
		if not by.has(g):
			continue
		if not bool(e.get("with_prev", false)) and not phase_sinks.is_empty():
			gate = phase_sinks
			phase_sinks = []
		for j in by[g]:
			var deps: Array = j["deps"]
			for d in gate:
				if not deps.has(d):
					deps.append(d)
		if not bool(e.get("free", false)):
			phase_sinks.append_array(_group_sinks(by[g]))
		used.append(e)
	return used


## The jobs of a group no other job of it waits for.
static func _group_sinks(jobs: Array) -> Array:
	var ids := {}
	for j in jobs:
		ids[int(j["id"])] = true
	var waited := {}
	for j in jobs:
		for d in j["deps"]:
			if ids.has(int(d)):
				waited[int(d)] = true
	var out: Array = []
	for j in jobs:
		if not waited.has(int(j["id"])):
			out.append(int(j["id"]))
	return out


static func _add_order_used(P: Dictionary, used: Array) -> void:
	var acc: Array = P["order_used"]
	for e in used:
		var g := str(e["group"])
		if not acc.any(func(x): return str(x["group"]) == g):
			acc.append(e)


## The process a job is tuned under.
static func _proc_of(j: Dictionary) -> String:
	return str(j.get("proc", j["kind"]))


static func _tunable(j: Dictionary) -> bool:
	return not str(j["kind"]) in ["release", "visit"]


## Crew sizes and times, before the yard is laid out (carry stands are
## worked out from the crew there). An install keeps its time at the new crew.
static func _apply_tuning_pre(P: Dictionary, crew_n: int) -> void:
	var procs: Dictionary = (P.get("tuning", {}) as Dictionary).get("process", {})
	for j in P["jobs"]:
		if not _tunable(j):
			continue
		j["crew_auto"] = int(j["min"])
		var t: Dictionary = procs.get(_proc_of(j), {})
		if t.is_empty():
			continue
		var n := int(t.get("crew", 0))
		if n > 0:
			n = clampi(n, 1, maxi(crew_n, 1))
			if str(j["kind"]) != "carry":
				j["work_s"] = float(j["work_s"]) * float(n) / float(maxi(int(j["min"]), 1))
			j["min"] = n
			j["max"] = n
			j["stands"] = _widen_stands(j["stands"], n)
		var tx := clampf(float(t.get("time_x", 1.0)), 0.25, 4.0)
		if not is_equal_approx(tx, 1.0):
			j["time_x"] = tx
			if str(j["kind"]) != "carry":
				j["work_s"] = float(j["work_s"]) * tx


## n stand points from `stands`: the ends kept, the rest spaced between them
## (one point: side by side round it).
static func _widen_stands(stands: Array, n: int) -> Array:
	if stands.size() >= n or stands.is_empty():
		return stands
	if stands.size() == 1:
		var p: Vector3 = stands[0]
		var out: Array = []
		for i in n:
			out.append(p + Vector3.RIGHT * 0.7 * ceilf(i / 2.0) * (1.0 if i % 2 == 1 else -1.0))
		return out
	var a: Vector3 = stands[0]
	var b: Vector3 = stands[-1]
	var out2: Array = []
	for i in n:
		out2.append(a.lerp(b, float(i) / float(n - 1)))
	return out2


## The clip and where the crew stand, once every job's stands are known.
static func _apply_tuning_post(P: Dictionary) -> void:
	var procs: Dictionary = (P.get("tuning", {}) as Dictionary).get("process", {})
	if procs.is_empty():
		return
	for j in P["jobs"]:
		if not _tunable(j):
			continue
		var t: Dictionary = procs.get(_proc_of(j), {})
		if t.is_empty():
			continue
		var clip := str(t.get("clip", ""))
		if not clip.is_empty() and str(j["kind"]) != "carry":
			j["clip"] = clip
			j["rig"] = str(CLIP_RIG.get(clip, ""))
		var out_m := clampf(float(t.get("out_m", 0.0)), -TUNE_OFFSET_MAX_M, TUNE_OFFSET_MAX_M)
		var side_m := clampf(float(t.get("side_m", 0.0)), -TUNE_OFFSET_MAX_M, TUNE_OFFSET_MAX_M)
		var height_m := clampf(float(t.get("height_m", 0.0)), -TUNE_OFFSET_MAX_M, TUNE_OFFSET_MAX_M)
		if is_zero_approx(out_m) and is_zero_approx(side_m) and is_zero_approx(height_m):
			continue
		var cf: Dictionary = j.get("cframe", {})
		if not cf.is_empty():
			cf["stand_m"] = maxf(0.02, CARRY_STAND_M + out_m)
			cf["along_m"] = side_m
			j["lift_y"] = maxf(0.2, float(j.get("lift_y", CARRY_H)) + height_m)
			j["stands"] = _cf_stands(j, int(j["min"]))
			continue
		j["stands"] = _shift_stands(j["stands"], j.get("pick", j["face"]) if str(j["kind"]) == "carry" else j["face"],
			out_m, side_m, height_m)


## Stands moved out from (or in toward) `focus`, along the crew's line and up.
static func _shift_stands(stands: Array, focus: Vector3, out_m: float, side_m: float, height_m: float) -> Array:
	if stands.is_empty():
		return stands
	var c := Vector3.ZERO
	for p in stands:
		c += p as Vector3
	c /= float(stands.size())
	if focus == Vector3.ZERO:
		focus = c
	var axis := _flat((stands[-1] as Vector3) - (stands[0] as Vector3))
	if axis.length() < 0.05:
		var o := _flat(c - focus)
		axis = Vector3.UP.cross(o) if o.length() > 0.05 else Vector3.RIGHT
	axis = axis.normalized()
	var out: Array = []
	for p: Vector3 in stands:
		var d := _flat(p - focus)
		d = d.normalized() if d.length() > 0.05 else axis.cross(Vector3.UP).normalized()
		var q := p + d * out_m + axis * side_m
		q.y = maxf(0.0, p.y + height_m)
		out.append(q)
	return out


## What the tuning panel lists: tl.procs {key: {label, count, crew, auto,
## kind}}, tl.order (the phases, in the order used) and tl.group_labels.
static func _tuning_summary(P: Dictionary, tl: Dictionary) -> void:
	var procs := {}
	for j in P["jobs"]:
		if not _tunable(j):
			continue
		var k := _proc_of(j)
		if not procs.has(k):
			procs[k] = {"label": str(PROC_LABELS.get(k, k.capitalize())), "count": 0,
				"crew": int(j["min"]), "auto": int(j.get("crew_auto", j["min"])), "kind": str(j["kind"])}
		procs[k]["count"] = int(procs[k]["count"]) + 1
	tl["procs"] = procs
	tl["order"] = (P.get("order_used", []) as Array).duplicate(true)
	tl["group_labels"] = (P.get("group_labels", {}) as Dictionary).duplicate()


## An element's part in its build order: 0 a slope's rafters, legs and the
## joists back to the structure; 1 its purlins; 2 its cover (sheets,
## modules, gap seals) and any other element's parts; 3 the sheets and door
## closing a slope's ends.
static func _el_stage(leaf: String) -> int:
	var bits := leaf.split(":")
	if bits.size() < 3:
		return 2
	match str(bits[2]):
		"frame", "bridge":
			return 0
		"ends":
			return 3
	if bits.size() >= 4 and str(bits[3]) == "purlins":
		return 1
	return 2


const EL_STAGE_WORDS := {
	0: ["carry the rafters for %s", "put up the rafters of %s"],
	1: ["carry the purlins for %s", "fix the purlins of %s"],
	2: ["carry the cover for %s", "cover %s"],
	3: ["carry the end sheets for %s", "close the ends of %s"],
}


static func _bounds_of(P: Dictionary, ids: Array) -> AABB:
	var bb: AABB = P["units"][ids[0]]["aabb"]
	for id in ids:
		bb = bb.merge(P["units"][id]["aabb"])
	return bb


static func _chunks(ids: Array, n: int) -> Array:
	var out: Array = []
	var i := 0
	while i < ids.size():
		out.append(ids.slice(i, mini(i + n, ids.size())))
		i += n
	return out


## The last number in a unit id ("m1|joist:roof:12" -> 12).
static func _leaf_num(id: Variant) -> int:
	var t := str(id)
	var k := t.length() - 1
	while k >= 0 and t[k] >= "0" and t[k] <= "9":
		k -= 1
	return int(t.substr(k + 1)) if k < t.length() - 1 else 0


## Any OTHER structure cut into pieces (StructureUnits: a dome, a toroid, a
## Linkage Lab frame, a gantry, flat-pack furniture, a GLB): `units` = {id:
## {aabb, kind (pile), flat, stage}}. Stage by stage, bottom up, the pieces
## are carried from the yard in small bundles (round the structure in turn)
## and fitted one by one; a stage starts once the one below is in. Same
## timeline as plan() (state_at, unit_pose, the yard), no visitor.
static func plan_units(units: Dictionary, crew_n: int, opts: Dictionary = {}) -> Dictionary:
	crew_n = maxi(1, crew_n)
	var bounds := AABB()
	var first := true
	for id in units:
		var bb: AABB = units[id]["aabb"]
		bounds = bb if first else bounds.merge(bb)
		first = false
	var P := {"jobs": [], "unit": {}, "units": units, "bounds": bounds, "piles": {},
		"stacks": [], "rec_order": [], "rests": {}, "spec": {},
		"yard_side": str(opts.get("yard_side", "-z")),
		"tuning": opts.get("tuning", {}) as Dictionary, "order_used": [], "group_labels": {}}
	var stages := {}
	var ids_all: Array = units.keys()
	ids_all.sort()
	for id in ids_all:
		var sk := int(units[id].get("stage", 0))
		if not stages.has(sk):
			stages[sk] = []
		(stages[sk] as Array).append(id)
	var keys: Array = stages.keys()
	keys.sort()
	var c := bounds.get_center()
	# Each stage is a phase group; _apply_order makes a stage wait for the
	# one before (or not, as the player orders them).
	var defaults: Array = []
	var labels: Dictionary = P["group_labels"]
	for si in keys.size():
		var sk: int = keys[si]
		var ids: Array = stages[sk]
		var kind := str(units[ids[0]].get("kind", "parts"))
		var per := int(PIECES_PER_JOB.get(kind, 4))
		var crew_min := 1 if kind == "parts" else 2
		var act := str(PIECE_ACT.get(kind, "assemble"))
		var per_s := float(PIECE_S.get(kind, T_ELEMENT_S))
		var group := "stage:%d" % sk
		P["group"] = group
		defaults.append({"group": group, "with_prev": false})
		labels[group] = I18n.f("Stage {si} · {words}", {"si": "%d" % (si + 1), "words": _piece_words(kind, ids.size(), units[ids[0]].get("words", []))})
		for g in _chunks(ids, per):
			for id in g:
				_unit_rec(P, id, kind)
			var bb := _bounds_of(P, g)
			var out := Vector3(bb.get_center().x - c.x, 0.0, bb.get_center().z - c.z)
			out = out.normalized() if out.length() > 0.1 else Vector3.BACK
			var drop := Vector3(bb.get_center().x, 0.0, bb.get_center().z) \
				+ out * (maxf(bb.size.x, bb.size.z) * 0.5 + 1.0)
			var words := _piece_words(kind, g.size(), units[g[0]].get("words", []))
			var cj := _carry(P, g, 2 if kind != "parts" else 1, drop, [], "carry " + words)
			_install(P, act, g, crew_min, 2, per_s, [cj],
				_stands_round(bb, crew_min, 0.0, out), "fit " + words)
	var tuned_order: Array = (P["tuning"] as Dictionary).get("order", [])
	_add_order_used(P, _apply_order(P, 0, resolve_order(defaults, tuned_order)))
	_apply_tuning_pre(P, crew_n)
	_layout_yard(P)
	_finish_carries(P)
	_apply_tuning_post(P)
	var sched := _schedule(P["jobs"], crew_n)
	var tl := {"jobs": P["jobs"], "unit": P["unit"], "workers": sched["workers"],
		"makespan": sched["makespan"], "blocked": sched["blocked"], "crew": crew_n,
		"bounds": bounds, "piles": P["piles"], "stacks": P["stacks"], "rests": P["rests"],
		"yard_side": P["yard_side"], "radius_m": bounds.size.length() * 0.5}
	_tuning_summary(P, tl)
	return tl


## `own` = the piece's own [singular, plural] (a builder's tag), else the
## pile kind's.
## A build job's label as the crew taking it down reads it (a pack-up plays
## the build backwards; its jobs keep the build's words): "raise and hold
## upright frame 2" -> "lower upright frame 2".
const STRIKE_VERBS := [
	["raise and hold ", "lower "], ["release the frames of ", "hold the frames of "],
	["seat ", "take out "], ["fix the ", "take off the "], ["deck ", "lift the deck sheets of "],
	["sheet the roof", "strip the roof"], ["set the steps", "take out the steps"],
	["hang ", "take down "], ["put up ", "take down "], ["cover ", "uncover "],
	["close the ends of ", "take the end sheets off "], ["fit ", "take off "],
	["finish", "strip the rest"], ["the visitor climbs onto the new deck", "a last look from the deck"],
]


static func strike_label(label: String) -> String:
	if label.begins_with("carry "):
		return I18n.f("carry {trim_prefix} back to the yard", {"trim_prefix": label.trim_prefix("carry ")})
	for pr in STRIKE_VERBS:
		if label.begins_with(str(pr[0])):
			return str(pr[1]) + label.trim_prefix(str(pr[0]))
	return label


static func _piece_words(kind: String, n: int, own: Array = []) -> String:
	var w: Array = own if own.size() == 2 else PIECE_WORDS.get(kind, ["a part", "parts"])
	return str(w[0]) if n == 1 else "%d %s" % [n, str(w[1])]


## The visitor's climb onto the highest deck: by the first stairs of the
## design when it has any, else straight to the deck's edge.
static func _plan_visit(P: Dictionary, deps: Array) -> void:
	var s: Dictionary = P["spec"]
	var L := PalletRackBuilder._layout(s, PalletRackBuilder._metrics(s))
	var levels: Array = L.levels
	if levels.is_empty():
		return
	var path: Array = []
	for e in (s.get("elements", []) as Array):
		if str(e.get("type", "")) != "stair":
			continue
		var G := PalletRackBuilder._stair_geo(L, e)
		if G.is_empty():
			continue
		path.append_array(PalletRackBuilder.stair_walk_path(G))
		# Onto the deck.
		var fr: Dictionary = G.fr
		var top: Vector3 = path[-1]
		path.append(top - (fr.out as Vector3) * (float(G.o0) + 1.2))
		break
	if path.is_empty():
		var top_li := levels.size() - 1
		var y := PalletRackBuilder._floor_y(L, top_li)
		var b: AABB = P["bounds"]
		path = [Vector3(b.get_center().x, 0.0, b.position.z - 1.0), Vector3(b.get_center().x, y, b.position.z + 1.0)]
	_job(P, "visit", [], deps, 1, 1, 0.0, [path[0]], {"path": path, "label": "the visitor climbs onto the new deck"})


static func _pivot_xf(pivot: Vector3, ang: float) -> Transform3D:
	var r := Transform3D(Basis(Vector3.BACK, -ang), Vector3.ZERO)
	return Transform3D(Basis(), pivot) * r * Transform3D(Basis(), -pivot)


# ---------------------------------------------------------------------------
# The material yard: piles of flat stacks, and where bundles are set down
# ---------------------------------------------------------------------------

## A piece's own frame (PalletRackBuilder.flat_frame, in the units meta), or
## one from its box for units made without it.
static func _flat_of(P: Dictionary, id: String) -> Dictionary:
	var info: Dictionary = P["units"][id]
	var f: Variant = info.get("flat", {})
	if f is Dictionary and (f as Dictionary).has("basis"):
		return f
	var bb: AABB = info["aabb"]
	var dims := [bb.size.x, bb.size.y, bb.size.z]
	var ax := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	var thin := 0
	var long := 2
	for i in 3:
		if float(dims[i]) < float(dims[thin]) - 1e-6:
			thin = i
	for i in 3:
		if i != thin and (long == thin or float(dims[i]) > float(dims[long]) + 1e-6):
			long = i
	if long == thin:
		long = (thin + 1) % 3
	var n: Vector3 = ax[thin]
	var l: Vector3 = ax[long]
	var across := n.cross(l)
	var bas := Basis(across, n, l)
	var sz := Vector3(absf(across.dot(bb.size)), float(dims[thin]), float(dims[long]))
	return {"basis": bas, "size": sz, "centre": bb.get_center()}


## The rotation laying a piece flat: across -> X, thin -> up, long -> Z.
static func _lay(f: Dictionary) -> Basis:
	return (f["basis"] as Basis).transposed()


## The bottom of a piece under `xf` (build frame, metres).
static func _bottom_y(u: Dictionary, xf: Transform3D) -> float:
	var f: Dictionary = u["flat"]
	var bas: Basis = f["basis"]
	var c: Vector3 = f["centre"]
	var h: Vector3 = (f["size"] as Vector3) * 0.5
	var lo := INF
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				lo = minf(lo, (xf * (c + bas * Vector3(h.x * sx, h.y * sy, h.z * sz))).y)
	return lo


## Pieces side by side in a stack: snug for timber, a little apart for steel.
static func _side_gap(kind: String) -> float:
	return 0.012 if kind in ["lumber", "sheets", "walls"] else 0.03


## The yard: every piece in a pile by kind, a pile = stacks of one shape of
## piece lying flat (thinnest way up, long way pointing from the rack), a few
## side by side a layer as a bundle is, layers up to STACK_H, each stack on
## bearers. The piece used first is on top. Stacks run along the rack's front
## and wrap to a row behind. Fills P.stacks, P.piles and each unit's pile.
static func _layout_yard(P: Dictionary) -> void:
	var groups := {}
	var gorder: Array = []
	for id in P["rec_order"]:
		var u: Dictionary = P["unit"][id]
		var f := _flat_of(P, id)
		u["flat"] = f
		var sz: Vector3 = f["size"]
		var key := "%s|%d|%d|%d" % [u["kind"], roundi(sz.x * 50.0), roundi(sz.y * 200.0), roundi(sz.z * 50.0)]
		if not groups.has(key):
			groups[key] = {"kind": u["kind"], "size": sz, "ids": []}
			gorder.append(key)
		(groups[key]["ids"] as Array).append(id)
	# Each shape's stacks.
	for key in gorder:
		var gr: Dictionary = groups[key]
		var sz: Vector3 = gr["size"]
		var n := (gr["ids"] as Array).size()
		var gap := _side_gap(str(gr["kind"]))
		var w := maxf(sz.x, 0.01)
		var t := maxf(sz.y, 0.003)
		var row_max := clampi(floori((STACK_ROW_W + gap) / (w + gap)), 1, 10)
		var layers_max := clampi(floori(STACK_H / (t + LAYER_GAP)), 1, 40)
		var per_row := clampi(ceili(sqrt(float(n) * t / w)), 1, row_max)
		per_row = mini(per_row, n)
		var cap := per_row * layers_max
		var stacks: Array = []
		var left := n
		while left > 0:
			var k := mini(left, cap)
			var layers := ceili(float(k) / float(per_row))
			stacks.append({"kind": gr["kind"], "w": per_row * w + (per_row - 1) * gap,
				"l": sz.z, "h": layers * (t + LAYER_GAP)})
			left -= k
		gr["per_row"] = per_row
		gr["cap"] = cap
		gr["gap"] = gap
		gr["stacks"] = stacks
	# Where the stacks stand: piles in order along the front, wrapping behind,
	# laid out as if the yard were in front (-Z) and then turned to its side.
	var T := _yard_xf(P)
	var b := _yard_frame_bounds(P)
	var x0 := b.position.x
	var row_w := maxf(b.size.x, 8.0)
	var x := x0
	var z_near := b.position.z - PILE_GAP_M
	var row_depth := 0.0
	var all: Array = P["stacks"]
	for kind in PILE_ORDER:
		var first := true
		for key in gorder:
			var gr: Dictionary = groups[key]
			if str(gr["kind"]) != kind:
				continue
			for st in gr["stacks"]:
				var W: float = st["w"]
				var L: float = st["l"]
				if x > x0 + 1e-6:
					x += PILE_SPACING if first else STACK_GAP
				if x + W > x0 + row_w and x > x0 + 1e-6:
					z_near -= row_depth + YARD_AISLE
					x = x0
					row_depth = 0.0
				st["x0"] = x
				st["z0"] = z_near
				var wc := T * Vector3(x + W * 0.5, 0.0, z_near - L * 0.5)
				st["centre"] = wc
				st["basis"] = T.basis
				st["size"] = Vector3(W, st["h"], L)
				st["rect"] = _rect_xz(T, Rect2(Vector2(x, z_near - L), Vector2(W, L)))
				st["index"] = all.size()
				all.append(st)
				P["rests"][Vector2(wc.x, wc.z)] = (st["rect"] as Rect2).size * 0.5
				if first:
					P["piles"][kind] = st["centre"]
				first = false
				x += W
				row_depth = maxf(row_depth, L)
	# Each piece's slot: the first used on top.
	for key in gorder:
		var gr: Dictionary = groups[key]
		var ids: Array = gr["ids"]
		var n := ids.size()
		var sz: Vector3 = gr["size"]
		var per_row: int = gr["per_row"]
		var cap: int = gr["cap"]
		var gap: float = gr["gap"]
		for i in n:
			var s := n - 1 - i
			var st: Dictionary = gr["stacks"][s / cap]
			var within := s % cap
			var layer := within / per_row
			var col := within % per_row
			var u: Dictionary = P["unit"][ids[i]]
			var f: Dictionary = u["flat"]
			var p := Vector3(float(st["x0"]) + col * (sz.x + gap) + sz.x * 0.5,
				DUNNAGE_H + layer * (sz.y + LAYER_GAP) + sz.y * 0.5, float(st["z0"]) - sz.z * 0.5)
			u["pile"] = T * _at(_lay(f), f["centre"], p)
			u["slot"] = {"stack": int(st["index"]), "layer": layer, "col": col, "w": sz.x, "t": sz.y,
				"l": sz.z, "gap": gap}
			u["gxz_pile"] = Vector2((st["centre"] as Vector3).x, (st["centre"] as Vector3).z)
			if int(u["carry"]) < 0:
				u["staged"] = u["pile"]
				u["gxz_staged"] = u["gxz_pile"]


## The yard's turn onto its side: front (-Z) to yard_side, about the rack's
## middle.
static func _yard_xf(P: Dictionary) -> Transform3D:
	var ang := {"-z": 0.0, "+z": PI, "-x": PI * 0.5, "+x": -PI * 0.5}
	var r := Basis(Vector3.UP, float(ang.get(str(P.get("yard_side", "-z")), 0.0)))
	var b: AABB = P["bounds"]
	var c := Vector3(b.get_center().x, 0.0, b.get_center().z)
	return Transform3D(r, c - r * c)


## The rack's bounds as seen from the yard's frame (sides swapped for a yard
## off the left or right).
static func _yard_frame_bounds(P: Dictionary) -> AABB:
	var b: AABB = P["bounds"]
	if str(P.get("yard_side", "-z")) in ["-x", "+x"]:
		var c := b.get_center()
		var sz := Vector3(b.size.z, b.size.y, b.size.x)
		return AABB(c - sz * 0.5, sz)
	return b


## An xz rectangle through T (quarter turns: still a rectangle).
static func _rect_xz(T: Transform3D, r: Rect2) -> Rect2:
	var a := T * Vector3(r.position.x, 0.0, r.position.y)
	var out := Rect2(Vector2(a.x, a.z), Vector2.ZERO)
	for q in [Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		var w := T * Vector3(q.x, 0.0, q.y)
		out = out.expand(Vector2(w.x, w.z))
	return out


## The side of the rack a crew would put its yard on: the one whose ground,
## over a band like the yard's, is flattest; the front unless another side is
## clearly flatter. `ground` (Callable(Vector2 xz) -> float, the build frame)
## None = the front.
static func yard_side(bounds: AABB, ground: Callable) -> String:
	if not ground.is_valid():
		return "-z"
	var best := "-z"
	var best_r := INF
	for side in ["-z", "+z", "-x", "+x"]:
		var P := {"bounds": bounds, "yard_side": side}
		var T := _yard_xf(P)
		var b := _yard_frame_bounds(P)
		var lo := INF
		var hi := -INF
		for i in 5:
			for k in 4:
				var x := lerpf(b.position.x, b.position.x + maxf(b.size.x, 6.0), float(i) / 4.0)
				var z := b.position.z - PILE_GAP_M - 6.0 * float(k) / 3.0
				var w := T * Vector3(x, 0.0, z)
				var y := float(ground.call(Vector2(w.x, w.z)))
				lo = minf(lo, y)
				hi = maxf(hi, y)
		var r := hi - lo - (0.3 if side == "-z" else 0.0)
		if r < best_r - 1e-4:
			best_r = r
			best = side
	return best


## The bounds of a rack's build units (their meta).
static func units_bounds(units: Dictionary) -> AABB:
	var bounds := AABB()
	var first := true
	for id in units:
		var bb: AABB = units[id]["aabb"]
		bounds = bb if first else bounds.merge(bb)
		first = false
	return bounds


## Each carry: where it is picked up (the bundle in the yard), the crew's
## stands, the bundle laid out where it is set down, how high it is carried.
static func _finish_carries(P: Dictionary) -> void:
	var b: AABB = P["bounds"]
	var keep_out := Rect2(Vector2(b.position.x, b.position.z), Vector2(b.size.x, b.size.z)).grow(DROP_CLEAR)
	var placed: Array = []
	var T := _yard_xf(P)
	for st in P["stacks"]:
		placed.append((st["rect"] as Rect2).grow(0.4))
	for j in P["jobs"]:
		if str(j["kind"]) != "carry":
			continue
		var ids: Array = j["units"]
		var pr := Rect2()
		var pile_low := INF
		for i in ids.size():
			var u: Dictionary = P["unit"][ids[i]]
			var sl: Dictionary = u["slot"]
			var st: Dictionary = P["stacks"][int(sl["stack"])]
			var r := _rect_xz(T, Rect2(Vector2(float(st["x0"]) + int(sl["col"]) * (float(sl["w"]) + float(sl["gap"])),
				float(st["z0"]) - float(sl["l"])), Vector2(float(sl["w"]), float(sl["l"]))))
			pr = r if i == 0 else pr.merge(r)
			pile_low = minf(pile_low, _bottom_y(u, u["pile"]))
		var pick := Vector3(pr.get_center().x, 0.0, pr.get_center().y)
		j["pick"] = pick
		j["stands"] = _stands_round(AABB(Vector3(pr.position.x, 0.0, pr.position.y),
			Vector3(pr.size.x, 0.1, pr.size.y)), int(j["min"]))
		var loose := ids.filter(func(id): return not bool(P["unit"][id]["fixed"]))
		if not loose.is_empty():
			_stage_bundle(P, j, loose, placed, keep_out)
		var staged_low := INF
		for id in ids:
			var u: Dictionary = P["unit"][id]
			staged_low = minf(staged_low, _bottom_y(u, u["staged"]))
		# Carried at hand height, but lifted clear of what stays in the stack.
		j["lift_y"] = maxf(CARRY_LOW, pile_low + 0.03) - staged_low
		if loose.size() == ids.size():
			_carry_frame(P, j)


static func _ry(th: float) -> Basis:
	return Basis(Vector3.UP, th)


## The carried bundle's pose as a transform of its STAGED pose: turned by th
## about the vertical through its middle, that middle at p, h up.
static func _cf_xf(cf: Dictionary, th: float, p: Vector3, h: float) -> Transform3D:
	var r := _ry(th)
	return Transform3D(r, p + Vector3(0.0, h, 0.0) - r * (cf["bc"] as Vector3))


## The turn on the way: the long way along the walk, squared back to how it
## is set down over the last stretch.
static func _cf_theta(cf: Dictionary, e2: float) -> float:
	return float(cf["theta"]) * (1.0 - _ease(clampf((e2 - 0.6) / 0.4, 0.0, 1.0)))


## A loose bundle is carried the LONG way: picked up turned so its long side
## runs along the walk, the crew along its long sides facing forward, turned
## back to how it is laid down over the last of the walk. Everything is in the
## staged bundle's own frame; j["cframe"] keeps it, j["stands"] the crew's
## places at the pick-up.
static func _carry_frame(P: Dictionary, j: Dictionary) -> void:
	var ids: Array = j["units"]
	var ref_id: Variant = ids[0]
	var best := -1.0
	for id in ids:
		var sz: Vector3 = P["unit"][id]["flat"]["size"]
		if sz.x * sz.z > best:
			best = sz.x * sz.z
			ref_id = id
	var ru: Dictionary = P["unit"][ref_id]
	var S: Transform3D = ru["staged"]
	var fb: Basis = ru["flat"]["basis"]
	var a_s := _flat(S.basis * fb.z)
	if a_s.length() < 1e-3:
		a_s = _flat(S.basis * fb.x)
	a_s = a_s.normalized() if a_s.length() > 1e-3 else Vector3.RIGHT
	var bv := Vector3.UP.cross(a_s).normalized()
	var amin := INF
	var amax := -INF
	var bmin := INF
	var bmax := -INF
	var low := INF
	for id in ids:
		var u: Dictionary = P["unit"][id]
		var f: Dictionary = u["flat"]
		var sx: Transform3D = u["staged"]
		var hs: Vector3 = (f["size"] as Vector3) * 0.5
		for k in 8:
			var lc := Vector3(hs.x * (1.0 if k & 1 else -1.0), hs.y * (1.0 if k & 2 else -1.0),
				hs.z * (1.0 if k & 4 else -1.0))
			var p: Vector3 = sx * ((f["centre"] as Vector3) + (f["basis"] as Basis) * lc)
			amin = minf(amin, p.dot(a_s))
			amax = maxf(amax, p.dot(a_s))
			bmin = minf(bmin, p.dot(bv))
			bmax = maxf(bmax, p.dot(bv))
			low = minf(low, p.y)
	var bc := a_s * (amin + amax) * 0.5 + bv * (bmin + bmax) * 0.5
	var hn := _flat(bc) - _flat(j["pick"])
	var th := 0.0
	var fwd := a_s
	if hn.length() > 0.05:
		var hd := hn.normalized()
		th = atan2(a_s.cross(hd).y, a_s.dot(hd))
		if absf(th) > PI * 0.5:
			th -= signf(th) * PI
		fwd = (_ry(-th) * hd).normalized()
	var cf := {"ref": str(ref_id), "ref_inv": S.affine_inverse(), "a_s": a_s, "bv": bv, "bc": bc,
		"half_a": (amax - amin) * 0.5, "half_b": (bmax - bmin) * 0.5, "bottom_y": low,
		"theta": th, "fwd_s": fwd}
	j["cframe"] = cf
	j["stands"] = _cf_stands(j, int(j["min"]))


## Where a crew of n stands to lift the bundle at the pick-up.
static func _cf_stands(j: Dictionary, n: int) -> Array:
	var cf: Dictionary = j["cframe"]
	var r := _ry(float(cf["theta"]))
	var out: Array = []
	for off in _cf_offsets(cf, n):
		out.append(_flat(j["pick"]) + r * (off["o"] as Vector3))
	return out


## The crew round a carried bundle, in its staged frame from its middle: a
## sheet or anything wide has people down both long sides (two take opposite
## corners), a beam or a narrow bundle has them along it, sides alternating.
## Each: {along, side, o}.
static func _cf_offsets(cf: Dictionary, n: int) -> Array:
	var a: Vector3 = cf["a_s"]
	var bv: Vector3 = cf["bv"]
	var ha := float(cf["half_a"])
	var hb := float(cf["half_b"])
	var out: Array = []
	for i in n:
		var s := 1.0 if i % 2 == 0 else -1.0
		var along := 0.0
		if hb >= CARRY_WIDE_M:
			var m := int(ceil(n / 2.0))
			if m <= 1:
				along = (0.35 * s * ha) if n >= 2 else 0.0
			else:
				along = lerpf(-0.6, 0.6, float(i / 2) / float(m - 1)) * ha
		elif n > 1:
			along = lerpf(-0.75, 0.75, float(i) / float(n - 1)) * ha
		along = clampf(along + float(cf.get("along_m", 0.0)), -ha, ha)
		var stand_m := float(cf.get("stand_m", CARRY_STAND_M))
		out.append({"along": along, "side": s, "o": a * along + bv * s * (hb + stand_m)})
	return out


## Where one carrier's hands hold the bundle, palms up under its edge: the
## hand on the bundle's side a little behind, the other reaching across ahead.
## [right hand, left hand], each in the reference piece's own frame.
static func _cf_grips(cf: Dictionary, off: Dictionary) -> Array:
	var a: Vector3 = cf["a_s"]
	var bv: Vector3 = cf["bv"]
	var bc: Vector3 = cf["bc"]
	var fwd: Vector3 = cf["fwd_s"]
	var s := float(off["side"])
	var e := bc + a * float(off["along"]) + bv * s * float(cf["half_b"])
	e.y = float(cf["bottom_y"]) - GRIP_UNDER_M
	var inward := -bv * s
	var stand := bc + (off["o"] as Vector3)
	var near_right := inward.dot(fwd.cross(Vector3.UP)) > 0.0
	var near := e - fwd * 0.12 + inward * 0.06
	var far := e + fwd * 0.28 + inward * 0.06
	var ref_inv: Transform3D = cf["ref_inv"]
	var out: Array = []
	for pt: Vector3 in ([near, far] if near_right else [far, near]):
		var y := _flat(stand - pt)
		y = y.normalized() if y.length() > 1e-3 else -inward
		var z := Vector3.UP
		out.append(ref_inv * Transform3D(Basis(y.cross(z), y, z), pt))
	return out


## A bundle set down at its drop: the pieces of each stack it came from
## restacked from the ground, those side by side, lying along the face of the
## rack it is beside, clear of the rack and of the bundles and stacks before
## it (slid along the face until it is).
static func _stage_bundle(P: Dictionary, j: Dictionary, ids: Array, placed: Array, keep_out: Rect2) -> void:
	var b: AABB = P["bounds"]
	var drop: Vector3 = j["drop"]
	var dd := Vector2(drop.x - b.get_center().x, drop.z - b.get_center().z)
	var along_x := absf(dd.y) >= absf(dd.x)
	var turn := Basis(Vector3.UP, PI * 0.5) if along_x else Basis()
	var by_stack := {}
	var order: Array = []
	for id in ids:
		var si := int(P["unit"][id]["slot"]["stack"])
		if not by_stack.has(si):
			by_stack[si] = []
			order.append(si)
		(by_stack[si] as Array).append(id)
	var local := {}
	var cx := 0.0
	var depth := 0.0
	for si in order:
		var grp: Array = by_stack[si]
		var c_lo := 1 << 30
		var c_hi := -1
		var l_lo := 1 << 30
		for id in grp:
			var sl: Dictionary = P["unit"][id]["slot"]
			c_lo = mini(c_lo, int(sl["col"]))
			c_hi = maxi(c_hi, int(sl["col"]))
			l_lo = mini(l_lo, int(sl["layer"]))
		var w := 0.0
		for id in grp:
			var sl: Dictionary = P["unit"][id]["slot"]
			var pw: float = float(sl["w"]) + float(sl["gap"])
			local[id] = Vector3(cx + (int(sl["col"]) - c_lo) * pw + float(sl["w"]) * 0.5,
				(int(sl["layer"]) - l_lo) * (float(sl["t"]) + LAYER_GAP) + float(sl["t"]) * 0.5 + 0.003, 0.0)
			w = (c_hi - c_lo + 1) * pw - float(sl["gap"])
			depth = maxf(depth, float(sl["l"]))
		cx += w + 0.3
	var total_w := maxf(cx - 0.3, 0.01)
	var half := Vector2(depth * 0.5, total_w * 0.5) if along_x else Vector2(total_w * 0.5, depth * 0.5)
	var out := Vector2(0.0, -1.0 if dd.y < 0.0 else 1.0) if along_x else Vector2(-1.0 if dd.x < 0.0 else 1.0, 0.0)
	var side := Vector2(out.y, -out.x)
	var c := Vector2(drop.x, drop.z)
	for _k in 60:
		if not Rect2(c - half, half * 2.0).intersects(keep_out):
			break
		c += out * 0.25
	var base := c
	for k in 40:
		var off := 0.0 if k == 0 else ceilf(k / 2.0) * 0.6 * (1.0 if k % 2 == 1 else -1.0)
		var cc := base + side * off
		var r := Rect2(cc - half, half * 2.0)
		var hit := r.intersects(keep_out)
		for q in placed:
			if r.intersects(q):
				hit = true
				break
		if not hit:
			c = cc
			break
	placed.append(Rect2(c - half, half * 2.0).grow(0.25))
	P["rests"][c] = half
	for id in ids:
		var u: Dictionary = P["unit"][id]
		var f: Dictionary = u["flat"]
		var at: Vector3 = Vector3(c.x, 0.0, c.y) + turn * ((local[id] as Vector3) - Vector3(total_w * 0.5, 0.0, 0.0))
		u["staged"] = _at(turn * _lay(f), f["centre"], at)
		u["gxz_staged"] = c


# ---------------------------------------------------------------------------
# Scheduling onto named workers
# ---------------------------------------------------------------------------

static func _schedule(jobs: Array, crew_n: int) -> Dictionary:
	var workers: Array = []
	var b0 := Vector3.ZERO
	for j in jobs:
		if str(j["kind"]) == "carry":
			b0 = j["pick"]
			break
	for w in crew_n:
		workers.append({"id": w, "pos": b0 + Vector3(-2.0 + 0.8 * float(w), 0.0, -2.5), "free_at": 0.0,
			"segments": []})
	var prio := _priorities(jobs)
	var nd := {}          # job id -> number of deps not yet scheduled
	var succ := {}
	for j in jobs:
		nd[j["id"]] = (j["deps"] as Array).size()
		for d in j["deps"]:
			if not succ.has(d):
				succ[d] = []
			(succ[d] as Array).append(j["id"])
	var ready_at := {}    # schedulable job -> time its deps are all done
	for j in jobs:
		if int(nd[j["id"]]) == 0:
			ready_at[j["id"]] = 0.0
	var holders := {}     # raise job -> [worker ids]
	var now := 0.0
	var remaining := jobs.size()
	var guard := 0
	while remaining > 0 and guard < 400000:
		guard += 1
		var ready: Array = []
		for jid in ready_at:
			if float(ready_at[jid]) <= now + 1e-6:
				ready.append(jid)
		ready.sort_custom(func(a, c):
			if float(prio[a]) != float(prio[c]):
				return float(prio[a]) > float(prio[c])
			return int(a) < int(c))
		var assigned := false
		for jid in ready:
			var j: Dictionary = jobs[jid]
			var free: Array = workers.filter(func(w): return float(w["free_at"]) <= now + 1e-6)
			if free.size() < int(j["min"]):
				continue
			var k := mini(free.size(), int(j["max"]))
			var stands: Array = j["stands"]
			var target: Vector3 = stands[0] if not stands.is_empty() else now_pos(free)
			free.sort_custom(func(a, c):
				var da := _flat(a["pos"]).distance_to(_flat(target))
				var dc := _flat(c["pos"]).distance_to(_flat(target))
				if absf(da - dc) > 1e-6:
					return da < dc
				return int(a["id"]) < int(c["id"]))
			var crew: Array = free.slice(0, k)
			_assign(j, crew, now, holders, workers)
			ready_at.erase(jid)
			remaining -= 1
			assigned = true
			for sj in succ.get(jid, []):
				nd[sj] = int(nd[sj]) - 1
				if int(nd[sj]) == 0:
					var t := 0.0
					for d in jobs[sj]["deps"]:
						t = maxf(t, float(jobs[d]["t1"]))
					ready_at[sj] = t
		if remaining <= 0:
			break
		var next := INF
		for w in workers:
			if float(w["free_at"]) > now + 1e-6 and float(w["free_at"]) < INF:
				next = minf(next, float(w["free_at"]))
		for jid in ready_at:
			if float(ready_at[jid]) > now + 1e-6:
				next = minf(next, float(ready_at[jid]))
		if next == INF:
			if not assigned:
				break
			continue
		now = next
	var blocked: Array = []
	var makespan := 0.0
	for j in jobs:
		if float(j["t1"]) < 0.0:
			blocked.append(j["id"])
		makespan = maxf(makespan, float(j["t1"]))
	return {"workers": workers, "makespan": makespan, "blocked": blocked}


static func now_pos(free: Array) -> Vector3:
	return free[0]["pos"] if not free.is_empty() else Vector3.ZERO


static func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)


## Put `crew` on job `j` starting `now`: their walking, waiting and work
## segments, the job's times, and the holds a raise starts / a release ends.
static func _assign(j: Dictionary, crew: Array, now: float, holders: Dictionary, workers: Array) -> void:
	var kind := str(j["kind"])
	if crew.is_empty():
		j["t0"] = now
		j["t1"] = now + float(j["work_s"])
		for rj in j.get("release_of", []):
			for wid in holders.get(rj, []):
				var w: Dictionary = workers[wid]
				var segs: Array = w["segments"]
				var from := float(segs[-1]["t1"]) if not segs.is_empty() else now
				segs.append({"kind": "hold", "t0": from, "t1": float(j["t1"]), "from": w["pos"], "to": w["pos"],
					"job": int(rj)})
				w["free_at"] = float(j["t1"])
			holders.erase(rj)
		return
	var cf: Dictionary = j.get("cframe", {}) if kind == "carry" else {}
	if not cf.is_empty():
		j["stands"] = _cf_stands(j, crew.size())
	var offs: Array = _cf_offsets(cf, crew.size()) if not cf.is_empty() else []
	var stands: Array = j["stands"]
	var arrive := now
	var legs: Array = []
	for i in crew.size():
		var w: Dictionary = crew[i]
		var st: Vector3 = stands[mini(i, stands.size() - 1)] if not stands.is_empty() else w["pos"]
		var t_walk := _flat(w["pos"]).distance_to(_flat(st)) / WALK_MPS
		legs.append([st, now + t_walk])
		arrive = maxf(arrive, now + t_walk)
	var t1 := arrive + float(j["work_s"]) / float(maxi(crew.size(), 1))
	if kind == "carry":
		var dest: Vector3 = cf["bc"] if not cf.is_empty() else j["drop"]
		var dist := _flat(j["pick"]).distance_to(_flat(dest))
		var tx := float(j.get("time_x", 1.0))
		j["t_lifted"] = arrive + T_LIFT_S * tx
		j["t_moved"] = float(j["t_lifted"]) + dist / CARRY_MPS
		t1 = float(j["t_moved"]) + T_SET_S * tx
	elif kind == "visit":
		var path: Array = j["path"]
		var tt := arrive
		var times: Array = [tt]
		for i in range(1, path.size()):
			tt += maxf((path[i] as Vector3).distance_to(path[i - 1]) / (WALK_MPS * 0.7), 0.1)
			times.append(tt)
		j["path_t"] = times
		t1 = tt + 30.0
	j["t0"] = arrive
	j["t1"] = t1
	j["crew"] = crew.map(func(w): return w["id"])
	for i in crew.size():
		var w: Dictionary = crew[i]
		var st: Vector3 = legs[i][0]
		var walk_end: float = legs[i][1]
		var segs: Array = w["segments"]
		if walk_end > now + 1e-6:
			segs.append({"kind": "walk", "t0": now, "t1": walk_end, "from": w["pos"], "to": st, "job": j["id"]})
		if arrive > walk_end + 1e-6:
			segs.append({"kind": "wait", "t0": walk_end, "t1": arrive, "from": st, "to": st, "job": j["id"]})
		if kind == "carry" and not cf.is_empty():
			var off: Dictionary = offs[i]
			var o: Vector3 = off["o"]
			var dst := _flat(cf["bc"]) + o
			var grips := _cf_grips(cf, off)
			for sk in [["lift", arrive, float(j["t_lifted"]), st, st],
					["carry", float(j["t_lifted"]), float(j["t_moved"]), st, dst],
					["set", float(j["t_moved"]), t1, dst, dst]]:
				segs.append({"kind": sk[0], "t0": sk[1], "t1": sk[2], "from": sk[3], "to": sk[4], "job": j["id"],
					"cf_o": o, "grips": grips})
			w["pos"] = dst
		elif kind == "carry":
			var d := _flat(j["drop"]) - _flat(j["pick"])
			var dst: Vector3 = st + d
			segs.append({"kind": "lift", "t0": arrive, "t1": float(j["t_lifted"]), "from": st, "to": st, "job": j["id"]})
			segs.append({"kind": "carry", "t0": float(j["t_lifted"]), "t1": float(j["t_moved"]), "from": st,
				"to": dst, "job": j["id"]})
			segs.append({"kind": "set", "t0": float(j["t_moved"]), "t1": t1, "from": dst, "to": dst, "job": j["id"]})
			w["pos"] = dst
		elif kind == "visit":
			var path: Array = j["path"]
			var times: Array = j["path_t"]
			for k in range(1, path.size()):
				segs.append({"kind": "walk", "t0": times[k - 1], "t1": times[k], "from": path[k - 1], "to": path[k],
					"job": j["id"]})
			segs.append({"kind": "look", "t0": times[-1], "t1": t1, "from": path[-1], "to": path[-1], "job": j["id"]})
			w["pos"] = path[-1]
		else:
			var act := kind
			if kind == "seat" and int(j["min"]) >= 4 and i >= 2:
				act = "give"
			segs.append({"kind": act, "t0": arrive, "t1": t1, "from": st, "to": st, "job": j["id"], "slot": i})
			w["pos"] = st
		w["free_at"] = t1
	if bool(j.get("hold", false)):
		holders[j["id"]] = j["crew"].duplicate()
		for w in crew:
			w["free_at"] = INF


## Longest remaining work path from each job (list-scheduling priority).
static func _priorities(jobs: Array) -> Dictionary:
	var succ := {}
	for j in jobs:
		for d in j["deps"]:
			if not succ.has(d):
				succ[d] = []
			(succ[d] as Array).append(j["id"])
	# A re-ordered phase can depend on a job with a HIGHER id, so the jobs are
	# walked successors-first (Kahn), not by id.
	var by_id := {}
	var pending := {}
	for j in jobs:
		by_id[j["id"]] = j
		pending[j["id"]] = (succ.get(j["id"], []) as Array).size()
	var ready: Array = []
	for j in jobs:
		if int(pending[j["id"]]) == 0:
			ready.append(j["id"])
	var order: Array = []
	while not ready.is_empty():
		var id = ready.pop_back()
		order.append(id)
		for d in (by_id[id] as Dictionary)["deps"]:
			if not pending.has(d):
				continue
			pending[d] = int(pending[d]) - 1
			if int(pending[d]) == 0:
				ready.append(d)
	if order.size() < jobs.size():
		order.clear()
		for i in range(jobs.size() - 1, -1, -1):
			order.append(jobs[i]["id"])
	var memo := {}
	for id in order:
		var j: Dictionary = by_id[id]
		var best := 0.0
		for s in succ.get(id, []):
			best = maxf(best, float(memo.get(s, 0.0)))
		memo[id] = float(j["work_s"]) / float(maxi(int(j["max"]), 1)) + best
	return memo


static func critical_path(tl: Dictionary) -> float:
	var p := _priorities(tl["jobs"])
	var best := 0.0
	for k in p:
		best = maxf(best, float(p[k]))
	return best


# ---------------------------------------------------------------------------
# state_at: a pure function of build time
# ---------------------------------------------------------------------------

## Everything a build site draws at build time t:
##   workers: [{id, pos (y = height above the ground), face, activity, clip,
##     rig, u, job, carrying: unit id}]
##   units: {id: {visible, xf: Transform3D (identity = installed)}}
##   done (jobs finished), stage (label of the latest job under way).
static func state_at(tl: Dictionary, t: float, with_units: bool = true) -> Dictionary:
	return _state(tl, t, with_units, {})


## state_at(tl, t), worked out from the state just before it: a piece only
## moves while its own carry or fit job runs, so only the pieces of the jobs
## running between the two times are posed again (`prev` is changed and
## returned). `moved` in the result lists them. A build of a few hundred
## pieces cost 2.5 ms a frame posing every one.
static func state_from(tl: Dictionary, t: float, prev: Dictionary) -> Dictionary:
	if not prev.has("t") or (prev.get("units", {}) as Dictionary).size() != (tl["unit"] as Dictionary).size():
		var full := _state(tl, t, true, {})
		full["moved"] = (full["units"] as Dictionary).keys()
		return full
	var by_job := _units_by_job(tl)
	var jobs: Array = tl["jobs"]
	var lo := minf(t, float(prev["t"]))
	var hi := maxf(t, float(prev["t"]))
	var units: Dictionary = prev["units"]
	var moved: Array = []
	for k in jobs.size():
		var j: Dictionary = jobs[k]
		if float(j["t0"]) < 0.0 or float(j["t0"]) > hi or float(j["t1"]) < lo or not by_job.has(k):
			continue
		for id in by_job[k]:
			units[id] = unit_pose(tl, id, t)
			moved.append(id)
	var out := _state(tl, t, false, units)
	out["moved"] = moved
	return out


## job index -> the pieces it carries or fits (kept on the plan).
static func _units_by_job(tl: Dictionary) -> Dictionary:
	if not tl.has("units_by_job"):
		var m := {}
		var um: Dictionary = tl["unit"]
		for id in um:
			for key in ["carry", "install"]:
				var k := int((um[id] as Dictionary)[key])
				if k >= 0:
					if not m.has(k):
						m[k] = []
					(m[k] as Array).append(str(id))
		tl["units_by_job"] = m
	return tl["units_by_job"]


static func _state(tl: Dictionary, t: float, with_units: bool, units: Dictionary) -> Dictionary:
	var jobs: Array = tl["jobs"]
	var ws: Array = []
	for w in tl["workers"]:
		ws.append(_worker_at(w, jobs, t))
	if with_units:
		var um: Dictionary = tl["unit"]
		for id in um:
			units[id] = unit_pose(tl, str(id), t)
	var done := 0
	var stage := ""
	var stage_t := -1.0
	for j in jobs:
		if float(j["t1"]) >= 0.0 and t >= float(j["t1"]):
			done += 1
		if float(j["t0"]) >= 0.0 and t >= float(j["t0"]) and t < float(j["t1"]) and float(j["t0"]) > stage_t:
			stage_t = float(j["t0"])
			stage = str(j.get("label", j["kind"]))
	return {"workers": ws, "units": units, "done": done, "stage": stage, "t": t,
		"makespan": float(tl["makespan"])}


## One piece's pose at t: {visible, xf, g, gxz, rest}. g (0..1) is how much
## the piece sits on the ground rather than in the rack, and gxz the point
## whose ground it sits on: a site on uneven ground lifts or lowers it by g x
## that ground's height (and tilts it to the ground's slope by rest), so the
## yard and the bundles lie on the terrain the crew walks on while the rack
## stays on its own base.
static func unit_pose(tl: Dictionary, id: String, t: float) -> Dictionary:
	var u: Dictionary = tl["unit"][id]
	var jobs: Array = tl["jobs"]
	var ci := int(u["carry"])
	var ii := int(u["install"])
	var pile: Transform3D = u["pile"]
	var staged: Transform3D = u["staged"]
	var cen: Vector3 = (u.get("flat", {}) as Dictionary).get("centre", Vector3.ZERO)
	var gp: Vector2 = u.get("gxz_pile", Vector2.ZERO)
	var gs: Vector2 = u.get("gxz_staged", gp)
	if ci >= 0:
		var c: Dictionary = jobs[ci]
		var c0 := float(c["t0"])
		if c0 < 0.0 or t < c0:
			return _pose(pile, 1.0, gp)
		var lifted := float(c["t_lifted"])
		var moved := float(c["t_moved"])
		var c1 := float(c["t1"])
		var cf: Dictionary = c.get("cframe", {})
		if not cf.is_empty() and t < c1:
			var h := float(c.get("lift_y", CARRY_H))
			var pk := _flat(c["pick"])
			var bcf := _flat(cf["bc"])
			var thc := float(cf["theta"])
			if t < lifted:
				var e := _ease((t - c0) / maxf(lifted - c0, 1e-6))
				return _pose(_blend(pile, _cf_xf(cf, thc, pk, h) * staged, cen, e), 1.0, gp, 1.0 - e)
			if t < moved:
				var e2 := (t - lifted) / maxf(moved - lifted, 1e-6)
				return _pose(_cf_xf(cf, _cf_theta(cf, e2), pk.lerp(bcf, e2), h) * staged, 1.0, gp.lerp(gs, e2), 0.0)
			var e3 := _ease((t - moved) / maxf(c1 - moved, 1e-6))
			return _pose(_blend(_cf_xf(cf, 0.0, bcf, h) * staged, staged, cen, e3), 1.0, gs, e3)
		var up := Vector3(0.0, float(c.get("lift_y", CARRY_H)), 0.0)
		var back := _flat(c["pick"]) - _flat(c["drop"])
		if t < lifted:
			var e := _ease((t - c0) / maxf(lifted - c0, 1e-6))
			return _pose(_blend(pile, Transform3D(staged.basis, staged.origin + up + back), cen, e), 1.0, gp, 1.0 - e)
		if t < moved:
			var e2 := (t - lifted) / maxf(moved - lifted, 1e-6)
			return _pose(Transform3D(staged.basis, staged.origin + up + back * (1.0 - e2)), 1.0, gp.lerp(gs, e2), 0.0)
		if t < c1:
			var e3 := _ease((t - moved) / maxf(c1 - moved, 1e-6))
			return _pose(_blend(Transform3D(staged.basis, staged.origin + up), staged, cen, e3), 1.0, gs, e3)
	if ii < 0:
		return _pose(staged, 1.0, gs)
	var j: Dictionary = jobs[ii]
	var t0 := float(j["t0"])
	var t1 := float(j["t1"])
	if t0 < 0.0 or t < t0:
		return _pose(staged, 1.0, gs)
	if t >= t1:
		return _pose(Transform3D(), 0.0, gs)
	var n := int(u["n"])
	var i := int(u["i"])
	var span := (t1 - t0) / float(maxi(n, 1))
	var a := t0 + span * float(i)
	if t < a:
		return _pose(staged, 1.0, gs)
	var f := _ease(clampf((t - a) / maxf(span, 1e-6), 0.0, 1.0))
	if bool(u["raise"]):
		return _pose(_pivot_xf(u["pivot"], float(u["lie"]) * (1.0 - f)), 1.0 - f, gs)
	return _pose(_blend(staged, Transform3D(), cen, f), 1.0 - f, gs)


## rest (0..1, default g): how much it lies on the ground there, taking the
## ground's slope (a stack or a bundle set down); 0 while carried.
static func _pose(xf: Transform3D, g: float, gxz: Vector2, rest: float = -1.0) -> Dictionary:
	return {"visible": true, "xf": xf, "g": g, "gxz": gxz, "rest": g if rest < 0.0 else rest}


## From a to b by f, the piece's centre `c` on a straight line (a plain
## interpolate_with turns about the build origin, metres away, and swings the
## piece through the air).
static func _blend(a: Transform3D, b: Transform3D, c: Vector3, f: float) -> Transform3D:
	var bas := a.basis.orthonormalized().slerp(b.basis.orthonormalized(), f)
	var p := (a * c).lerp(b * c, f)
	return Transform3D(bas, p - bas * c)


static func _ease(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)


static func _worker_at(w: Dictionary, jobs: Array, t: float) -> Dictionary:
	var segs: Array = w["segments"]
	var out := {"id": w["id"], "activity": "idle", "job": -1, "clip": "", "rig": "", "u": 0.0, "carrying": ""}
	if segs.is_empty() or t < float(segs[0]["t0"]):
		var p0: Vector3 = segs[0]["from"] if not segs.is_empty() else w["pos"]
		out["pos"] = p0
		out["face"] = p0 + Vector3(0, 0, 1)
		return out
	# Binary search: the last segment starting at or before t.
	var lo := 0
	var hi := segs.size() - 1
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		if float(segs[mid]["t0"]) <= t:
			lo = mid
		else:
			hi = mid - 1
	var s: Dictionary = segs[lo]
	var job: Dictionary = jobs[int(s["job"])]
	if s.has("cf_o") and not (job.get("cframe", {}) as Dictionary).is_empty():
		return _cf_worker_at(out, s, job, t)
	if t >= float(s["t1"]):
		var p: Vector3 = s["to"]
		out["pos"] = p
		var from: Vector3 = s["from"]
		out["face"] = p + (_flat(p - from).normalized() if _flat(p - from).length() > 0.01 else Vector3(0, 0, 1))
		return out
	var u := clampf((t - float(s["t0"])) / maxf(float(s["t1"]) - float(s["t0"]), 1e-6), 0.0, 1.0)
	var kind := str(s["kind"])
	out["activity"] = kind
	out["job"] = job["id"]
	out["u"] = u
	out["pos"] = (s["from"] as Vector3).lerp(s["to"], u)
	out["clip"] = str(CLIP_FOR.get(kind, ""))
	out["rig"] = str(RIG_FOR.get(kind, ""))
	if job.has("clip") and not kind in ["walk", "wait", "look", "hold", "carry", "lift", "set"]:
		out["clip"] = str(job["clip"])
		out["rig"] = str(job.get("rig", CLIP_RIG.get(str(job["clip"]), "")))
	match kind:
		"walk":
			out["face"] = s["to"]
		"carry", "lift", "set":
			var heading := (_flat(job["drop"]) - _flat(job["pick"])).normalized()
			out["face"] = (out["pos"] as Vector3) + (heading if kind == "carry" else Vector3.ZERO)
			if kind != "carry":
				out["face"] = _flat(job["pick"] if kind == "lift" else job["drop"])
			out["carrying"] = str((job["units"] as Array).front()) if not (job["units"] as Array).is_empty() else ""
		"look":
			out["face"] = (s["to"] as Vector3) + Vector3(0, 0, 1)
		_:
			var focus: Vector3 = job.get("face", Vector3.ZERO)
			if focus == Vector3.ZERO:
				var st: Array = job["stands"]
				var c := Vector3.ZERO
				for p in st:
					c += p as Vector3
				focus = c / float(maxi(st.size(), 1))
				if st.size() <= 1:
					focus = (s["to"] as Vector3) + Vector3(0, 0, 1)
			out["face"] = focus
	return out


## A carrier of a bundle carried the long way: placed at their spot on the
## turning bundle, facing the way it goes, hands on their grips. A finished
## segment holds the pose it ended in (no snap in facing between segments).
static func _cf_worker_at(out: Dictionary, s: Dictionary, job: Dictionary, t: float) -> Dictionary:
	var cf: Dictionary = job["cframe"]
	var kind := str(s["kind"])
	var o: Vector3 = s["cf_o"]
	var pk := _flat(job["pick"])
	var bcf := _flat(cf["bc"])
	var done := t >= float(s["t1"])
	var u := 1.0 if done else clampf((t - float(s["t0"])) / maxf(float(s["t1"]) - float(s["t0"]), 1e-6), 0.0, 1.0)
	var th := 0.0
	var c := bcf
	match kind:
		"lift":
			th = float(cf["theta"])
			c = pk
		"carry":
			th = _cf_theta(cf, u)
			c = pk.lerp(bcf, u)
	var r := _ry(th)
	var pos := c + r * o
	out["pos"] = pos
	out["face"] = pos + r * (cf["fwd_s"] as Vector3)
	if done:
		return out
	out["activity"] = kind
	out["job"] = job["id"]
	out["u"] = u
	out["clip"] = str(CLIP_FOR.get(kind, ""))
	out["rig"] = str(RIG_FOR.get(kind, ""))
	var ids: Array = job["units"]
	out["carrying"] = str(ids.front()) if not ids.is_empty() else ""
	var holding := kind == "carry" or (kind == "lift" and u >= 0.35) or (kind == "set" and u < 0.85)
	if holding and s.has("grips"):
		out["grips"] = s["grips"]
		out["grip_unit"] = str(cf["ref"])
	return out


## "crew 6 · 1 h 12 min · 86 jobs".
static func summary(tl: Dictionary) -> String:
	var s := int(tl["makespan"])
	var b: Array = tl["blocked"]
	var span := I18n.f("{value} h {value_2} min", {"value": "%d" % (s / 3600), "value_2": "%02d" % ((s % 3600) / 60)}) if s >= 3600 else I18n.f("{maxi} min", {"maxi": "%d" % maxi(1, s / 60)})
	return I18n.f("crew {crew} · {span} · {jobs}{is_empty}", {"crew": "%d" % int(tl["crew"]), "span": span, "jobs": UiText.count((tl["jobs"] as Array).size(), "job"), "is_empty": (" · %d can't start" % b.size()) if not b.is_empty() else ""})
