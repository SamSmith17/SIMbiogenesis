extends SceneTree
## LinkageDeploySequence + the copies folding about their own middles
## (F-041): a Constellation's five hexes opened one at a time at a staging
## spot and walked home, never overlapping. Carries EXPECTED_CHECKS.

const EXPECTED_CHECKS := 19
var _checks := 0
var _fails := 0


func _initialize() -> void:
	var p := _constellation()
	_test_fold_in_place(p)
	_test_sequence(p)
	_test_from_home(p)
	_test_single()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("LINKAGE DEPLOY SEQUENCE SELFTEST %s  (%s)" % ["PASS" if _fails == 0 else "FAIL",
		"%d checks" % _checks if _fails == 0 else "%d of %d checks failed" % [_fails, _checks]])
	quit(1 if _fails > 0 else 0)


func _check(name: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
		push_error("FAIL: %s %s" % [name, detail])


func _constellation() -> LinkageParams:
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/linkage/presets/ll_constellation.json"))
	var p := LinkageParams.new()
	p.from_config(cfg as Dictionary)
	return p


## Plan hulls of a frame's copies (metres, xz) keyed by slot.
func _hulls(fr: Dictionary, off: Vector3, linear: int) -> Dictionary:
	var pts := {}
	for b in fr.get("beams", []):
		var slot := LinkageRadialArray.slot_of_array_index(int(b.get("array_index", 0)), linear)
		var arr: PackedVector2Array = pts.get(slot, PackedVector2Array())
		for c in b["corners"]:
			var v := (c as Vector3) * 0.0254 + off
			arr.append(Vector2(v.x, v.z))
		pts[slot] = arr
	var out := {}
	for k in pts:
		out[k] = Geometry2D.convex_hull(pts[k])
	return out


func _hull_of(beams: Array, xf: Transform3D, off: Vector3) -> PackedVector2Array:
	var arr := PackedVector2Array()
	for b in beams:
		for c in b["corners"]:
			var v := xf * ((c as Vector3) * 0.0254 + off)
			arr.append(Vector2(v.x, v.z))
	return Geometry2D.convex_hull(arr)


func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		a += p.x * q.y - q.x * p.y
	return absf(a) * 0.5


func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> float:
	var s := 0.0
	for poly in Geometry2D.intersect_polygons(a, b):
		s += _area(poly)
	return s


func _worst_overlap(hulls: Dictionary) -> float:
	var keys := hulls.keys()
	var worst := 0.0
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			worst = maxf(worst, _overlap(hulls[keys[i]], hulls[keys[j]]))
	return worst


func _test_fold_in_place(p: LinkageParams) -> void:
	var mids := {}
	for cf in [false, true]:
		var b := LinkageStructureBuilder.new()
		b.centre_fixed = cf
		b.set_params(p.duplicate_params())
		var lin := 1
		var dep := _hulls(b._last_frame, b.frame_offset(), lin)
		b.set_fold_angle(maxf(LinkageKinematics.effective_min_fold_angle(p), LinkageKinematics.MIN_FOLD_ANGLE))
		var stow := _hulls(b._last_frame, b.frame_offset(), lin)
		var worst := 0.0
		for k in dep:
			var c0 := _mid(dep[k])
			var c1 := _mid(stow[k])
			worst = maxf(worst, c0.distance_to(c1))
		mids[cf] = worst
		if cf:
			b.set_fold_angle(LinkageStructureBuilder.crew_pose_angle(p))
			var crew := _hulls(b._last_frame, b.frame_offset(), lin)
			_check("all copies at the crew pose together overlap (why the crew opens them one at a time)",
				_worst_overlap(crew) > 0.2, "%.2f m2" % _worst_overlap(crew))
		b.free()
	_check("a placed array's copies fold about their own middles (folded within 0.2 m of deployed)",
		float(mids[true]) < 0.2, "%.2f m" % float(mids[true]))
	_check("the web's copies swing round module 0 (the bite: over 1 m)", float(mids[false]) > 1.0,
		"%.2f m" % float(mids[false]))


func _mid(h: PackedVector2Array) -> Vector2:
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for v in h:
		lo = lo.min(v)
		hi = hi.max(v)
	return (lo + hi) * 0.5


func _test_sequence(p: LinkageParams) -> void:
	var tl := LinkageDeploySequence.plan(p, {"crew": 8, "preassembled": true})
	var hexes: Array = tl["hexes"]
	_check("Constellation: five hexes, each carried, opened and walked home",
		hexes.size() == 5 and (tl["steps"] as Array).size() == 15, "%d hexes %d steps" % [hexes.size(), (tl["steps"] as Array).size()])
	# The real array at its deployed pose: each hex ends exactly on its copy.
	var full := LinkageStructureBuilder.new()
	full.centre_fixed = true
	full.set_params(p.duplicate_params())
	var real := _hulls(full._last_frame, full.frame_offset(), 1)
	var one := LinkageStructureBuilder.new()
	one.centre_fixed = true
	one.set_params(LinkageDeploySequence.single_params(p))
	var dep_beams: Array = one._last_frame.get("beams", [])
	var dep_off := one.frame_offset()
	var end := LinkageDeploySequence.state_at(tl, float(tl["makespan"]) + 1.0)
	var worst := 0.0
	for i in hexes.size():
		var slot := int((hexes[i] as Dictionary)["slot"])
		var h := _hull_of(dep_beams, (end["hexes"] as Array)[i]["xf"], dep_off)
		worst = maxf(worst, _mid(h).distance_to(_mid(real[slot])))
	_check("every hex ends on its copy of the real array (within 3 cm)", worst < 0.03, "%.3f m" % worst)
	_check("the hexes are filled next to each other in turn",
		_adjacent_order(hexes), str(hexes.map(func(x): return x["slot"])))
	# Never overlapping: every moment of every step, the moving hex against
	# every hex already home (and the bundles in the yard).
	var cache := {}
	var worst_o := 0.0
	var where := ""
	for s in tl["steps"]:
		for k in 9:
			var t := lerpf(float(s["t0"]), float(s["t1"]), float(k) / 8.0 * 0.999)
			var st := LinkageDeploySequence.state_at(tl, t)
			var hs: Array = st["hexes"]
			var me := int(s["hex"])
			var my := _hull_at(one, hs[me], cache)
			for j in hs.size():
				if j == me or not bool(hs[j]["visible"]) or str(hs[j]["state"]) != "placed":
					continue
				var o := _overlap(my, _hull_at(one, hs[j], cache))
				if o > worst_o:
					worst_o = o
					where = "%s hex %d vs %d at %.0f s" % [s["kind"], me, j, t]
	# The real array's neighbours themselves touch (a hair of overlap where
	# their outer beams meet): nothing worse than that.
	var home_o := _worst_overlap(real)
	_check("the hex being opened or walked never overlaps a hex already home", worst_o <= home_o + 0.01,
		"%.3f m2 (%s; the array's own neighbours %.3f)" % [worst_o, where, home_o])
	var first_open: Dictionary = (tl["steps"] as Array)[1]
	_check("the staging spot is outside the array",
		(tl["stage"] as Vector2).distance_to(tl["anchor"]) > float(tl["ring_r"]) + float(tl["r_dep"]),
		"%.1f m" % (tl["stage"] as Vector2).distance_to(tl["anchor"]))
	_check("a hex opens from folded flat (preassembled)",
		is_equal_approx(float(first_open["fold_a"]), float(tl["stowed"])) and str(first_open["kind"]) == "unfold")
	var start := LinkageDeploySequence.state_at(tl, 0.0)
	var bundles := 0
	for h in start["hexes"]:
		if str(h["state"]) == "bundle" or str(h["state"]) == "carried":
			bundles += 1
	_check("at the start every hex is a folded bundle in the yard", bundles == 5, "%d" % bundles)
	var pile_ok := true
	for i in hexes.size():
		for j in range(i + 1, hexes.size()):
			var a := _hull_at(one, start["hexes"][i], cache)
			var b := _hull_at(one, start["hexes"][j], cache)
			pile_ok = pile_ok and _overlap(a, b) < 0.01
	_check("the bundles lie side by side, not in each other", pile_ok)
	var tl2 := LinkageDeploySequence.plan(p, {"crew": 8, "preassembled": false})
	_check("put together here takes far longer than arriving assembled",
		float(tl2["makespan"]) > 3.0 * float(tl["makespan"]),
		"%.0f s vs %.0f s" % [float(tl2["makespan"]), float(tl["makespan"])])
	var mid_asm := LinkageDeploySequence.state_at(tl2, float((tl2["steps"] as Array)[0]["t1"]) * 0.5)
	_check("a hex being put together shows its reveal at the crew pose",
		absf(float(mid_asm["hexes"][int(((tl2["steps"] as Array)[0])["hex"])]["reveal"]) - 0.5) < 0.01
		and not bool(mid_asm["hexes"][4]["visible"]))
	_check("the crew is all on the hex while it is walked home",
		_working(LinkageDeploySequence.state_at(tl, float((tl["steps"] as Array)[2]["t0"]) + 30.0)) == 8)
	full.free()
	one.free()


## The player's own Interact: every hex folded in its slot, each lifted out,
## opened at the staging spot and walked home; nothing jumps at either end.
func _test_from_home(p: LinkageParams) -> void:
	var tl := LinkageDeploySequence.plan(p, {"from_home": true})
	var kinds: Array = (tl["steps"] as Array).map(func(s): return s["kind"])
	_check("from home: each hex lifted out, opened, walked home",
		kinds.size() == 15 and kinds.slice(0, 3) == ["fetch", "unfold", "move"], str(kinds.slice(0, 3)))
	var one := LinkageStructureBuilder.new()
	one.centre_fixed = true
	one.set_params(LinkageDeploySequence.single_params(p))
	var cache := {}
	# The placed array stowed: what the player sees before pressing Interact.
	var full := LinkageStructureBuilder.new()
	full.centre_fixed = true
	full.set_params(p.duplicate_params())
	full.set_fold_angle(float(tl["stowed"]))
	var real := _hulls(full._last_frame, full.frame_offset(), 1)
	var start := LinkageDeploySequence.state_at(tl, 0.0)
	var worst := 0.0
	for i in (tl["hexes"] as Array).size():
		var slot := int((tl["hexes"][i] as Dictionary)["slot"])
		worst = maxf(worst, _mid(_hull_at(one, start["hexes"][i], cache)).distance_to(_mid(real[slot])))
	_check("from home: the start is the placed array folded (within 3 cm)", worst < 0.03, "%.3f m" % worst)
	# What hexes at rest in their slots overlap anyway (deployed beside
	# folded, deployed beside deployed): the moving hex may touch no more.
	var hs0: Array = start["hexes"]
	var hs1: Array = LinkageDeploySequence.state_at(tl, float(tl["makespan"]) + 1.0)["hexes"]
	var base := 0.0
	for i in hs0.size():
		for j in hs0.size():
			if i != j:
				base = maxf(base, _overlap(_hull_at(one, hs1[i], cache), _hull_at(one, hs0[j], cache)))
				base = maxf(base, _overlap(_hull_at(one, hs1[i], cache), _hull_at(one, hs1[j], cache)))
	var worst_o := 0.0
	var where := ""
	for s in tl["steps"]:
		for k in 9:
			var t := lerpf(float(s["t0"]), float(s["t1"]), float(k) / 8.0 * 0.999)
			var hs: Array = LinkageDeploySequence.state_at(tl, t)["hexes"]
			var me := int(s["hex"])
			var my := _hull_at(one, hs[me], cache)
			for j in hs.size():
				if j == me:
					continue
				var o := _overlap(my, _hull_at(one, hs[j], cache))
				if o > worst_o:
					worst_o = o
					where = "%s hex %d vs %d at %.0f s" % [s["kind"], me, j, t]
	print("from home: worst overlap %.3f m2 (%s), at rest %.3f, makespan %.0f s" % [worst_o, where, base, float(tl["makespan"])])
	_check("from home: the moving hex never overlaps a hex in its slot", worst_o <= base + 0.01,
		"%.3f m2 (%s; at rest %.3f)" % [worst_o, where, base])
	var mid := LinkageDeploySequence.state_at(tl, float((tl["steps"] as Array)[0]["t1"]) - 1.0)
	_check("from home: a lifted hex is at the staging spot, still folded",
		(mid["hexes"][0]["mid"] as Vector2).distance_to(tl["stage"]) < 1.0
		and absf(float(mid["hexes"][0]["fold"]) - float(tl["stowed"])) < 1e-4)
	full.free()
	one.free()


func _working(st: Dictionary) -> int:
	var n := 0
	for w in st["workers"]:
		if str(w["activity"]) == "carry" or str(w["activity"]) == "work":
			n += 1
	return n


func _hull_at(one: LinkageStructureBuilder, h: Dictionary, cache: Dictionary) -> PackedVector2Array:
	var key := "%.5f" % float(h["fold"])
	if not cache.has(key):
		one.set_fold_angle(float(h["fold"]))
		cache[key] = [one._last_frame.get("beams", []).duplicate(true), one.frame_offset()]
	var c: Array = cache[key]
	return _hull_of(c[0], h["xf"], c[1])


func _adjacent_order(hexes: Array) -> bool:
	# Consecutive hexes are neighbours (their homes one ring step apart).
	var step := INF
	for i in hexes.size():
		for j in range(i + 1, hexes.size()):
			step = minf(step, (hexes[i]["home"] as Vector2).distance_to(hexes[j]["home"]))
	for i in range(1, hexes.size()):
		if (hexes[i]["home"] as Vector2).distance_to(hexes[i - 1]["home"]) > step * 1.1:
			return false
	return true


func _test_single() -> void:
	var cfg: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://core/linkage/presets/ll_starshade_v1_soak_2026.json"))
	var p := LinkageParams.new()
	if cfg is Dictionary:
		p.from_config(cfg as Dictionary)
	var tl := LinkageDeploySequence.plan(p, {"crew": 6})
	var kinds: Array = (tl["steps"] as Array).map(func(s): return s["kind"])
	_check("a single frame: carried out and opened where it stands, no walk",
		(tl["hexes"] as Array).size() == 1 and kinds == ["carry", "unfold"]
		and (tl["stage"] as Vector2).distance_to((tl["hexes"][0] as Dictionary)["home"]) < 1e-4, str(kinds))
