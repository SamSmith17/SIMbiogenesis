class_name VineGrower
extends RefCounted

## Grows the vines of a trellis spec (TrellisForms) and dresses them as one
## mesh: stems that twine round strings and poles or run along a mesh, leaves
## on petioles turned to the light, tendrils coiled toward the wires, flowers,
## and fruit hanging under gravity (through a tunnel's mesh, so a gourd
## tunnel's gourds hang from its ceiling). Pure (no Node); deterministic for a
## spec.
##
## The mesh is the vine fully grown; vine.gdshader grows it through the season
## from vertex data, so nothing is rebuilt as time passes:
##   UV.x   part: 0 leaf blade, 1 fruit, 2 woody (always there), 3 flower,
##          4 green stem / petiole / tendril
##   UV.y   leaves / stems: a 0..1 seed; fruit: the season share it is ripe
##   UV2.x  a1: the arrival at which the piece is full size
##   CUSTOM0.xyz  the pivot it grows from (a stem ring: the ring before it;
##          a leaf: its petiole tip; a fruit: its stalk)
##   CUSTOM0.w    a0: the arrival at which it starts
## Leaves and stems: a0 / a1 are shares of the vine's full extension (the
## shader maps the season to the extension). Fruit and flowers: a0 / a1 are
## shares of the season itself.

const STEP := 0.05
const TENDRIL_R := 0.0012
const C_STEM := Color(0.32, 0.47, 0.2)
const C_STEM_HOP := Color(0.36, 0.42, 0.22)
const C_SHOOT_KIWI := Color(0.44, 0.36, 0.24)
const C_BARK_GRAPE := Color(0.36, 0.27, 0.19)
const C_BARK_KIWI := Color(0.4, 0.31, 0.21)


## {mesh: ArrayMesh (vines), structure: ArrayMesh, stats: {...}}.
## `detail` < 1 is the far mesh: the same vines (every random draw is the
## same, so stems, leaves and fruit stand where the near mesh has them) with
## only every 1/detail-th leaf drawn, a little larger, no tendrils or flowers,
## half the cones and pods, and three-sided thin stems.
static func build(spec: Dictionary, detail: float = 1.0) -> Dictionary:
	var r := TrellisForms.resolve(spec)
	var crop := VineCrops.info(str(r["crop"]))
	var p := plan(r)
	var k := Kit.new()
	k.detail = clampf(detail, 0.05, 1.0)
	k.rng.seed = int(r["seed"]) * 7919 + 13
	var fruits := 0
	var leaves := 0
	for pl in p["plants"]:
		var pd: Dictionary = pl
		var res := _dress_plant(k, pd, crop, r)
		fruits += int(res["fruits"])
		leaves += int(res["leaves"])
	var sk := Kit.new()
	for m in TrellisForms.members(r):
		var md: Dictionary = m
		sk.part = 2.0
		sk.tube_seg(md["a"], md["b"], float(md["r"]), float(md["r"]), md["col"], int(md["sides"]))
	return {"mesh": k.commit(), "structure": sk.commit_plain(),
		"stats": {"plants": (p["plants"] as Array).size(), "fruits": fruits, "leaves": leaves,
			"tris": k.v.size() / 3, "structure_tris": sk.v.size() / 3, "max_dist": p["max_dist"]}}


## The vine alone as plain arrays (no Mesh: safe on a worker thread), for a
## wild vine that is nobody's crop (ruins): no fruit, no flowers, no structure.
## {v, n, c, uv, uv2, cus (4 floats a vertex: pivot xyz, grow from), tris, leaves}
## in the form's own frame; VineGrower.arrays_mesh makes the mesh.
static func build_arrays(spec: Dictionary, detail: float = 0.4) -> Dictionary:
	var r := TrellisForms.resolve(spec)
	var crop := VineCrops.info(str(r["crop"]))
	var p := plan(r)
	var k := Kit.new()
	k.detail = clampf(detail, 0.05, 1.0)
	k.no_fruit = true
	k.rng.seed = int(r["seed"]) * 7919 + 13
	var leaves := 0
	for pl in p["plants"]:
		var pd: Dictionary = pl
		leaves += int(_dress_plant(k, pd, crop, r)["leaves"])
	return {"v": k.v, "n": k.n, "c": k.c, "uv": k.uv, "uv2": k.uv2, "cus": k.cus,
		"tris": k.v.size() / 3, "leaves": leaves}


## A mesh from build_arrays' arrays (several may be joined first). Main thread.
static func arrays_mesh(a: Dictionary) -> ArrayMesh:
	var v: PackedVector3Array = a["v"]
	if v.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = a["n"]
	arrays[Mesh.ARRAY_COLOR] = a["c"]
	arrays[Mesh.ARRAY_TEX_UV] = a["uv"]
	arrays[Mesh.ARRAY_TEX_UV2] = a["uv2"]
	arrays[Mesh.ARRAY_CUSTOM0] = a["cus"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
		Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	return mesh


# ---------------------------------------------------------------------------
# Paths: where each vine runs
# ---------------------------------------------------------------------------

## {plants: [{root, paths: [path]}], max_dist}. A path:
##   {pts, outs (facing per point), dist (m from the plant's root, or from its
##    shoot base for a perennial's shoots), woody, r0, r1, kind, leaves,
##    tendrils, fruit, hang, sides, col}
static func plan(spec: Dictionary) -> Dictionary:
	var r := TrellisForms.resolve(spec)
	var crop := VineCrops.info(str(r["crop"]))
	var rng := RandomNumberGenerator.new()
	rng.seed = int(r["seed"]) * 104729 + 7
	var plants: Array = []
	var woody := str(crop["life"]) == "woody"
	match str(r["form"]):
		"hop_yard":
			plants = _plan_strings(r, crop, rng)
		"teepee":
			plants = _plan_teepee(r, crop, rng)
		"vineyard":
			plants = _plan_vineyard(r, crop, rng)
		"pergola":
			plants = _plan_pergola_woody(r, crop, rng) if woody else _plan_pergola(r, crop, rng)
		"ground":
			plants = _plan_ground(r, crop, rng)
		_:
			plants = _plan_surface(r, crop, rng, woody)
	for pl in plants:
		for pa in (pl as Dictionary)["paths"]:
			var pd: Dictionary = pa
			pd["pts"] = PackedVector3Array(pd["pts"] as Array)
			pd["outs"] = PackedVector3Array(pd["outs"] as Array)
			pd["dist"] = PackedFloat32Array(pd["dist"] as Array)
	var mx := 0.01
	for pl in plants:
		for pa in (pl as Dictionary)["paths"]:
			var dd: PackedFloat32Array = (pa as Dictionary)["dist"]
			if not bool((pa as Dictionary)["woody"]) and dd.size() > 0:
				mx = maxf(mx, dd[dd.size() - 1])
	return {"plants": plants, "max_dist": mx}


## How many vines a trellis holds (a hop bine, an annual's main stem, a
## perennial's trunk), from its layout alone (no mesh).
static func vine_count(spec: Dictionary) -> int:
	var n := 0
	for pl in plan(spec)["plants"]:
		for pa in (pl as Dictionary)["paths"]:
			if str((pa as Dictionary)["kind"]) in ["main", "bine", "trunk"]:
				n += 1
	return n


## A season's harvest in kg (VineCrops.YIELD_KG per vine, an estimate).
static func season_yield_kg(spec: Dictionary) -> float:
	var r := TrellisForms.resolve(spec)
	return float(vine_count(r)) * VineCrops.yield_kg_per_vine(str(r["crop"]))


static func _path(kind: String, woody: bool, r0: float, r1: float, col: Color, hang: String) -> Dictionary:
	# Plain Arrays while planning (a packed array read out of a Dictionary is
	# a copy: appending to it changes nothing); plan() packs them at the end.
	return {"pts": [], "outs": [], "dist": [],
		"woody": woody, "r0": r0, "r1": r1, "kind": kind, "leaves": not woody, "tendrils": false,
		"fruit": not woody, "hang": hang, "sides": 6 if woody else 5, "col": col}


static func _push(pa: Dictionary, p: Vector3, o: Vector3, d: float) -> void:
	(pa["pts"] as Array).append(p)
	(pa["outs"] as Array).append(o)
	(pa["dist"] as Array).append(d)


static func _stem_col(crop: Dictionary) -> Color:
	if str(crop.get("latin", "")).begins_with("Humulus"):
		return C_STEM_HOP
	if str(crop.get("latin", "")).begins_with("Actinidia"):
		return C_SHOOT_KIWI
	return C_STEM


static func _bark_col(crop: Dictionary) -> Color:
	return C_BARK_KIWI if str(crop.get("latin", "")).begins_with("Actinidia") else C_BARK_GRAPE


## A stem twining round a line from a to b (radius rr, pitch m a turn, twist
## +1 clockwise seen from above). Ends at b, then `beyond` metres more along
## `then_dir` and down (the tip flops over the top and hangs).
static func _twine(pa: Dictionary, a: Vector3, b: Vector3, rr: float, pitch: float, twist: float,
		phase: float, d0: float, beyond: float, then_dir: Vector3) -> float:
	var axis := (b - a).normalized()
	var e1 := (Vector3.RIGHT - axis * Vector3.RIGHT.dot(axis))
	if e1.length_squared() < 0.01:
		e1 = Vector3.FORWARD - axis * Vector3.FORWARD.dot(axis)
	e1 = e1.normalized()
	var e2 := e1.cross(axis).normalized()
	var L := a.distance_to(b)
	var d := d0
	var s := 0.0
	var turn_len := sqrt(pitch * pitch + pow(TAU * rr, 2.0))
	var ds := minf(STEP, turn_len / 10.0)
	var dax := ds * pitch / turn_len
	while s <= L:
		var th := phase + twist * TAU * s / pitch
		var off := e1 * cos(th) + e2 * sin(th)
		_push(pa, a + axis * s + off * rr, off, d)
		s += dax
		d += ds
	var last: Vector3 = (pa["pts"] as Array).back()
	var t := 0.0
	var hd := then_dir.normalized()
	# Past the top it arches over and hangs, and stops short of the ground.
	while t < beyond:
		t += STEP
		var dn := clampf((t - 0.15) / 0.5, 0.0, 1.0)
		var dirv := (hd * (1.0 - dn) + Vector3.DOWN * (0.4 + dn)).normalized()
		if last.y + dirv.y * STEP < 0.3:
			break
		last += dirv * STEP
		d += STEP
		_push(pa, last, Vector3(hd.x, 0.3, hd.z).normalized(), d)
	return d


## A vine running over a surface in (x, u): heading 0 = straight along the
## profile (dir +1 up it, -1 down it). Turns sideways at `turn_u` (progress)
## and reflects off the ends. Returns the final {x, u, heading}.
static func _walk(pa: Dictionary, s: TrellisForms.Surface, x: float, u: float, dir: float,
		heading: float, length: float, d0: float, turn_at: float, side: float,
		rng: RandomNumberGenerator, lift: float) -> Dictionary:
	var d := d0
	var target := heading
	var travelled := 0.0
	var phase := rng.randf() * TAU
	while travelled < length:
		var prog := u if dir > 0.0 else s.length - u
		if prog >= turn_at and absf(target) < 1.0:
			target = side * (PI * 0.5 + rng.randf_range(-0.2, 0.2))
		heading += rng.randf_range(-0.2, 0.2)
		heading = lerpf(heading, target, 0.1)
		x += sin(heading) * STEP
		u += cos(heading) * STEP * dir
		if x < s.x0 + 0.06:
			x = s.x0 + 0.06
			heading = -heading
			target = -target
		elif x > s.x1 - 0.06:
			x = s.x1 - 0.06
			heading = -heading
			target = -target
		if u < 0.02 or u > s.length - 0.02:
			u = clampf(u, 0.02, s.length - 0.02)
			if absf(target) < 1.0:
				target = side * PI * 0.5
		var at := s.at(x, u)
		var o: Vector3 = at["out"]
		var off := TrellisForms.WIRE_R + float(pa["r0"]) + lift + 0.006 * (0.5 + 0.5 * sin(travelled * 23.0 + phase))
		_push(pa, (at["pos"] as Vector3) + o * off, o, d)
		travelled += STEP
		d += STEP
	return {"x": x, "u": u, "heading": heading}


## Annual and crown crops on a panel, net, A-frame or tunnel: a main vine up
## the surface, then sideways; laterals from it along the tunnel.
static func _plan_surface(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator, woody: bool) -> Array:
	var out: Array = []
	var stem_r := float(crop["stem_r"])
	var tendril := str(crop["habit"]) == "tendril"
	var lat: Dictionary = crop.get("laterals", {}) as Dictionary
	for sf in TrellisForms.surfaces(r):
		var s: TrellisForms.Surface = (sf as Dictionary)["surface"]
		var i := 0
		for st in (sf as Dictionary)["sites"]:
			var sd: Dictionary = st
			i += 1
			var dir := float(sd["dir"])
			var x := float(sd["x"])
			var u0 := float(sd["u"])
			var foot: Vector3 = (s.at(x, u0)["pos"] as Vector3)
			var o0: Vector3 = s.at(x, u0)["out"]
			var root := foot + Vector3(o0.x, 0.0, o0.z).normalized() * 0.12
			root.y = 0.0
			var paths: Array = []
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			if woody:
				# Trunk and a cordon each way along the surface, shoots from it.
				var trunk := _path("trunk", true, 0.03, 0.018, _bark_col(crop), s.hang)
				_push(trunk, root, Vector3.UP, 0.0)
				var turn_u := minf(s.length * 0.45, 1.1)
				var st_end := _walk(trunk, s, x, u0 + 0.05 * dir, dir, 0.0, turn_u, 0.0, 99.0, side, rng, 0.0)
				paths.append(trunk)
				for cs: float in [-1.0, 1.0]:
					var cord := _path("cordon", true, 0.018, 0.01, _bark_col(crop), s.hang)
					var cl := 0.5 * float(r["spacing_m"]) - 0.1
					_walk(cord, s, float(st_end["x"]), float(st_end["u"]), dir, cs * PI * 0.5, cl, 0.0, 99.0, cs, rng, 0.0)
					paths.append(cord)
					var cp: Array = cord["pts"]
					var k := 3
					while k < cp.size():
						var at2 := _nearest_xu(s, cp[k], x)
						var sh := _path("shoot", false, stem_r, stem_r * 0.5, _stem_col(crop), s.hang)
						sh["tendrils"] = tendril
						_walk(sh, s, float(at2.x), float(at2.y), dir, rng.randf_range(-0.3, 0.3),
							float(crop["length_m"]) * rng.randf_range(0.75, 1.05), 0.0, 99.0, cs, rng, 0.0)
						paths.append(sh)
						k += 4
			else:
				var main := _path("main", false, stem_r, stem_r * 0.55, _stem_col(crop), s.hang)
				main["tendrils"] = tendril
				_push(main, root, Vector3.UP, 0.0)
				var turn := s.length * (0.62 if s.hang == "inside" else 0.88)
				var L := float(crop["length_m"]) * rng.randf_range(0.85, 1.05)
				_walk(main, s, x, u0 + 0.04 * dir, dir, rng.randf_range(-0.25, 0.25), L,
					root.distance_to(foot), turn, side, rng, 0.0)
				paths.append(main)
				if not lat.is_empty():
					var mp: Array = main["pts"]
					var md: Array = main["dist"]
					var every := maxi(1, int(round(float(lat.get("every", 4)) * float(crop["internode_m"]) / STEP)))
					var start := int(float(mp.size()) * float(lat.get("from", 0.2)))
					var ls := -1.0
					var k2 := start
					while k2 < mp.size() - 4:
						var at3 := _nearest_xu(s, mp[k2], x)
						var lp := _path("lateral", false, stem_r * 0.75, stem_r * 0.45, _stem_col(crop), s.hang)
						lp["tendrils"] = tendril
						var ll := float(lat.get("len_m", 1.0)) * rng.randf_range(0.6, 1.0) \
								* (1.0 - 0.5 * float(k2) / float(mp.size()))
						_walk(lp, s, float(at3.x), float(at3.y), dir, ls * rng.randf_range(1.1, 1.6), ll, md[k2],
							99.0, ls, rng, 0.003)
						paths.append(lp)
						ls = -ls
						k2 += every
			out.append({"root": root, "paths": paths})
	return out


## The (x, u) on a surface nearest a point (u by searching the profile).
static func _nearest_xu(s: TrellisForms.Surface, p: Vector3, _x_hint: float) -> Vector2:
	var best := 0.0
	var bd := INF
	var n := 60
	for i in n + 1:
		var u := s.length * float(i) / float(n)
		var q: Vector3 = s.at(p.x, u)["pos"]
		var dd := Vector2(q.y - p.y, q.z - p.z).length_squared()
		if dd < bd:
			bd = dd
			best = u
	return Vector2(p.x, best)


## Hop bines: two up each string, twining clockwise; side arms in the top
## two thirds carry the cones.
static func _plan_strings(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var stem_r := float(crop["stem_r"])
	var twist := float(crop["twist"])
	if twist == 0.0:
		twist = 1.0
	for st in TrellisForms.hop_strings(r):
		var sd: Dictionary = st
		var a: Vector3 = sd["a"]
		var b: Vector3 = sd["b"]
		var paths: Array = []
		for bi in 2:
			var bine := _path("bine", false, stem_r, stem_r * 0.6, _stem_col(crop), "free")
			var L := float(crop["length_m"]) * rng.randf_range(0.92, 1.05)
			var beyond := maxf(0.0, L - a.distance_to(b) * 1.08)
			var then := Vector3(signf(b.x - a.x) if absf(b.x - a.x) > 0.01 else 1.0, 0.0, rng.randf_range(-0.4, 0.4))
			_twine(bine, a + Vector3(0, 0.03 * float(bi), 0), b, TrellisForms.STRING_R + stem_r + 0.0015,
				rng.randf_range(0.17, 0.24), twist, float(bi) * PI + rng.randf() * 0.5, 0.0, beyond, then)
			paths.append(bine)
			var lat: Dictionary = crop.get("laterals", {}) as Dictionary
			var bp: Array = bine["pts"]
			var bo: Array = bine["outs"]
			var bd: Array = bine["dist"]
			var node_step := maxi(1, int(round(float(crop["internode_m"]) / STEP)))
			var k := int(float(bp.size()) * float(lat.get("from", 0.35)))
			while k < bp.size() - 2:
				for side: float in [1.0 if (k / node_step) % 2 == 0 else -1.0]:
					var ar := _path("lateral", false, stem_r * 0.6, stem_r * 0.35, _stem_col(crop), "free")
					var o: Vector3 = bo[k]
					var h := Vector3(o.x, 0.0, o.z).normalized() * side
					if h.length_squared() < 0.5:
						h = Vector3.RIGHT * side
					var hl := float(lat.get("len_m", 0.5)) * rng.randf_range(0.5, 1.0) \
							* (0.6 + 0.6 * sin(PI * float(k) / float(bp.size())))
					var p0: Vector3 = bp[k]
					var dd: float = bd[k]
					var t := 0.0
					while t < hl:
						t += STEP
						p0 += (h + Vector3.DOWN * (0.15 + 0.9 * t)).normalized() * STEP
						dd += STEP
						_push(ar, p0, (h + Vector3.UP * 0.5).normalized(), dd)
					if (ar["pts"] as Array).size() > 1:
						paths.append(ar)
				k += node_step * int(lat.get("every", 2))
		out.append({"root": a, "paths": paths})
	return out


## Pole beans (or hops) twining up teepee poles, two plants a pole.
static func _plan_teepee(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var stem_r := float(crop["stem_r"])
	var twist := float(crop["twist"])
	if twist == 0.0:
		twist = -1.0
	for pl in TrellisForms.teepee_poles(r):
		var pd: Dictionary = pl
		var a: Vector3 = pd["a"]
		var tie: Vector3 = pd["tie"]
		var paths: Array = []
		# Three or four seeds a pole (the usual sowing for pole beans).
		var per_pole := 3 if rng.randf() < 0.6 else 4
		for bi in per_pole:
			var v := _path("main", false, stem_r, stem_r * 0.6, _stem_col(crop), "free")
			var L := float(crop["length_m"]) * rng.randf_range(0.85, 1.05)
			var beyond := maxf(0.0, L - a.distance_to(tie) * 1.15)
			var outward := Vector3(a.x, 0.0, a.z).normalized()
			_twine(v, a + Vector3(0, 0.02, 0), tie, 0.016 + stem_r + 0.0015, rng.randf_range(0.14, 0.2),
				twist, float(bi) * TAU / float(per_pole), 0.0, beyond, outward)
			paths.append(v)
		out.append({"root": a, "paths": paths})
	return out


## A VSP grapevine row: trunk, a cordon each way on the fruiting wire, shoots
## from spurs up between the catch wires.
static func _plan_vineyard(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var stem_r := float(crop["stem_r"])
	var fw: float = TrellisForms.VSP_WIRES[0]
	var sp := float(r["spacing_m"])
	var H := float(r["height_m"])
	for px in TrellisForms.row_plants(r):
		var paths: Array = []
		var trunk := _path("trunk", true, 0.035, 0.024, _bark_col(crop), "free")
		var ph := rng.randf() * TAU
		var n := 12
		for i in n + 1:
			var t := float(i) / float(n)
			var wob := Vector3(sin(t * 5.0 + ph) * 0.02, 0.0, cos(t * 4.0 + ph) * 0.018)
			_push(trunk, Vector3(px, (fw - 0.04) * t, 0.0) + wob * sin(PI * t), Vector3.UP, 0.0)
		paths.append(trunk)
		for cs: float in [-1.0, 1.0]:
			var cord := _path("cordon", true, 0.024, 0.012, _bark_col(crop), "free")
			var reach := 0.5 * sp - 0.08
			var m := 16
			for i2 in m + 1:
				var t2 := float(i2) / float(m)
				var x := px + cs * reach * t2
				var y := fw + 0.025 + 0.012 * sin(t2 * 9.0 + ph)
				var y0 := lerpf(fw - 0.04, y, smoothstep(0.0, 0.15, t2))
				_push(cord, Vector3(x, y0, 0.01 * sin(t2 * 7.0)), Vector3.UP, 0.0)
			paths.append(cord)
			var sx := 0.1
			while sx < reach:
				var base := Vector3(px + cs * sx, fw + 0.04, 0.0)
				var spur := _path("spur", true, 0.012, 0.009, _bark_col(crop), "free")
				_push(spur, base - Vector3(0, 0.02, 0), Vector3.UP, 0.0)
				_push(spur, base + Vector3(0, 0.025, 0), Vector3.UP, 0.0)
				paths.append(spur)
				var sh := _path("shoot", false, stem_r, stem_r * 0.5, _stem_col(crop), "free")
				sh["tendrils"] = true
				var L := float(crop["length_m"]) * rng.randf_range(0.8, 1.05)
				# A shoot leaves the spur leaning out of the row, is tucked back
				# between the catch wires and bends with them; a long one flops
				# over the top wire. Weaker shoots stop short and droop.
				var lean := rng.randf_range(-0.22, 0.22)
				var zs := (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(0.01, 0.08)
				var z_out := zs * 2.5 + rng.randf_range(-0.05, 0.05)
				var weak := rng.randf() < 0.25
				if weak:
					L *= 0.55
				var ph2 := rng.randf() * TAU
				var p := base + Vector3(0, 0.025, 0)
				var d := 0.0
				var face := 1.0 if rng.randf() < 0.5 else -1.0
				var flop := false
				while d < L:
					var top := p.y > H - 0.08 + rng.randf_range(-0.05, 0.05)
					flop = flop or top
					# Out of the row low down, held between the catch wires above
					# the first of them.
					var held := smoothstep(TrellisForms.VSP_WIRES[1] - 0.12, TrellisForms.VSP_WIRES[1], p.y)
					var zt := lerpf(z_out, zs, held)
					var bend := Vector3(lean + 0.14 * sin(d * 3.2 + ph2), 1.0, (zt - p.z) * 3.0)
					if weak and d > 0.6 * L:
						bend = Vector3(lean * 2.0, 0.1, face * 0.5 + z_out)
					var dirv := bend.normalized()
					if flop:
						dirv = Vector3(lean * 2.0 + 0.15 * sin(d * 4.0 + ph2), -0.9, face * 0.6).normalized()
					p += dirv * STEP
					d += STEP
					face = -face if rng.randf() < 0.3 else face
					_push(sh, p, Vector3(0.0, 0.35, face).normalized(), d)
				paths.append(sh)
				# Summer laterals: short side shoots from a few nodes, smaller
				# leaves, no fruit.
				var sp_pts: Array = sh["pts"]
				var sp_d: Array = sh["dist"]
				var j := 6
				while j < sp_pts.size() - 4:
					if rng.randf() < 0.45:
						var lt := _path("lateral", false, stem_r * 0.6, stem_r * 0.35, _stem_col(crop), "free")
						lt["tendrils"] = true
						lt["fruit"] = false
						var q: Vector3 = sp_pts[j]
						var ldir := Vector3((1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(0.4, 0.8),
							rng.randf_range(0.5, 0.9), rng.randf_range(-0.5, 0.5)).normalized()
						var ld := float(sp_d[j])
						var lend := ld + rng.randf_range(0.12, 0.3)
						_push(lt, q, Vector3(0.0, 0.35, 1.0).normalized(), ld)
						while ld < lend:
							ldir = (ldir + Vector3(0.0, -0.08, 0.0)).normalized()
							q += ldir * STEP
							ld += STEP
							_push(lt, q, Vector3(0.0, 0.35, face).normalized(), ld)
						paths.append(lt)
					j += int(rng.randi_range(4, 7))
				sx += rng.randf_range(0.15, 0.2)
		out.append({"root": Vector3(px, 0.0, 0.0), "paths": paths})
	return out


## Kiwi or grapes on a pergola: a trunk up a stake, a leader along the middle
## wire, canes along the cross wires, green shoots over the top and fruit
## hanging beneath.
static func _plan_pergola_woody(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var H := float(r["height_m"])
	var L := float(r["length_m"])
	var W := float(r["width_m"])
	var stem_r := float(crop["stem_r"])
	var plants := TrellisForms.row_plants(r)
	for pi in plants.size():
		var px: float = plants[pi]
		var paths: Array = []
		var trunk := _path("trunk", true, 0.04, 0.026, _bark_col(crop), "below")
		var n := 18
		var ph := rng.randf() * TAU
		for i in n + 1:
			var t := float(i) / float(n)
			var a := ph + t * TAU * 1.6 * float(crop.get("twist", 1)) if float(crop.get("twist", 0)) != 0.0 else ph
			_push(trunk, Vector3(px + cos(a) * 0.035, H * t, 0.06 + sin(a) * 0.035), Vector3.UP, 0.0)
		paths.append(trunk)
		# The leader along the middle wire, to the half-way points between plants.
		var x_lo := -0.5 * L + 0.1 if pi == 0 else 0.5 * (plants[pi - 1] + px)
		var x_hi := 0.5 * L - 0.1 if pi == plants.size() - 1 else 0.5 * (plants[pi + 1] + px)
		for cs: float in [-1.0, 1.0]:
			var lead := _path("leader", true, 0.026, 0.014, _bark_col(crop), "below")
			var xe := x_lo if cs < 0.0 else x_hi
			var m := 14
			for i2 in m + 1:
				var t2 := float(i2) / float(m)
				_push(lead, Vector3(lerpf(px, xe, t2), H + 0.03 + 0.01 * sin(t2 * 8.0 + ph), 0.06 * (1.0 - t2)),
					Vector3.UP, 0.0)
			paths.append(lead)
		for cx in TrellisForms.pergola_cross_x(r):
			if cx < x_lo - 0.01 or cx > x_hi + 0.01:
				continue
			for zs: float in [-1.0, 1.0]:
				var cane := _path("cane", true, 0.012, 0.007, _bark_col(crop), "below")
				var reach := 0.5 * W - 0.12
				var m2 := 10
				for i3 in m2 + 1:
					var t3 := float(i3) / float(m2)
					_push(cane, Vector3(cx + 0.01 * sin(t3 * 6.0), H + 0.02, zs * reach * t3), Vector3.UP, 0.0)
				paths.append(cane)
				var sz := 0.25
				while sz < reach:
					var base := Vector3(cx, H + 0.03, zs * sz)
					var sh := _path("shoot", false, stem_r, stem_r * 0.5, _stem_col(crop), "below")
					sh["tendrils"] = str(crop["habit"]) == "tendril"
					var hd := Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)).normalized()
					var p := base
					var d := 0.0
					var Ls := float(crop["length_m"]) * rng.randf_range(0.5, 0.95)
					while d < Ls:
						var t4 := d / Ls
						var up := 0.5 - 1.4 * t4
						hd = (hd + Vector3(rng.randf_range(-0.25, 0.25), 0.0, rng.randf_range(-0.25, 0.25))).normalized()
						p += (hd + Vector3.UP * up).normalized() * STEP
						p.y = maxf(p.y, H + 0.02 - 0.5 * t4 * t4)
						d += STEP
						_push(sh, p, (Vector3.UP + hd * 0.25).normalized(), d)
					paths.append(sh)
					sz += rng.randf_range(0.28, 0.4)
		out.append({"root": Vector3(px, 0.0, 0.06), "paths": paths})
	return out


## Annual vines on a pergola: one up each post, then over the overhead wires.
static func _plan_pergola(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var H := float(r["height_m"])
	var L := float(r["length_m"])
	var W := float(r["width_m"])
	var stem_r := float(crop["stem_r"])
	var surf: TrellisForms.Surface = ((TrellisForms.surfaces(r)[0] as Dictionary)["surface"])
	var lat: Dictionary = crop.get("laterals", {}) as Dictionary
	for cx: float in [-0.5 * L, 0.5 * L]:
		for cz: float in [-0.5 * W, 0.5 * W]:
			var paths: Array = []
			var main := _path("main", false, stem_r, stem_r * 0.55, _stem_col(crop), "below")
			main["tendrils"] = str(crop["habit"]) == "tendril"
			var into := Vector3(-signf(cx), 0.0, -signf(cz)).normalized()
			var foot := Vector3(cx, 0.0, cz) - into * 0.1
			var d := 0.0
			var climb := 0.0
			var ph := rng.randf() * TAU
			while climb < H:
				climb += STEP
				d += STEP
				var a := ph + climb * TAU / 0.25 * (float(crop["twist"]) if float(crop["twist"]) != 0.0 else 0.15)
				var o := Vector3(cos(a), 0.0, sin(a))
				_push(main, Vector3(cx, climb, cz) + o * 0.07 - into * 0.02, -into, d)
			var dir := 1.0 if cz < 0.0 else -1.0
			# Across the overhead wires toward the far side, leaning in along X.
			_walk(main, surf, cx + into.x * 0.12, (cz + 0.5 * W) + 0.12 * dir, dir, into.x * 0.5,
				float(crop["length_m"]) - H, d, 99.0, signf(into.x), rng, 0.0)
			paths.append(main)
			if not lat.is_empty():
				var mp: Array = main["pts"]
				var md: Array = main["dist"]
				var every := maxi(1, int(round(float(lat.get("every", 4)) * float(crop["internode_m"]) / STEP)))
				var k := 0
				for i in mp.size():
					if mp[i].y >= H - 0.01:
						k = i
						break
				var ls := 1.0
				while k > 0 and k < mp.size() - 4:
					var lp := _path("lateral", false, stem_r * 0.75, stem_r * 0.45, _stem_col(crop), "below")
					lp["tendrils"] = main["tendrils"]
					var uu: float = (mp[k] as Vector3).z + 0.5 * W
					_walk(lp, surf, mp[k].x, uu, dir, ls * 1.3, float(lat.get("len_m", 1.0)) * rng.randf_range(0.6, 1.0),
						md[k], 99.0, ls, rng, 0.003)
					paths.append(lp)
					ls = -ls
					k += every
			out.append({"root": foot, "paths": paths})
	return out


## Pumpkins (or squash) running over the ground.
static func _plan_ground(r: Dictionary, crop: Dictionary, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var stem_r := float(crop["stem_r"])
	var L := float(r["length_m"])
	var W := float(r["width_m"])
	var lat: Dictionary = crop.get("laterals", {}) as Dictionary
	var sp := float(r["spacing_m"])
	var n := maxi(1, int(floor(L / sp)))
	for i in n:
		var px := -0.5 * L + (float(i) + 0.5) * L / float(n)
		var root := Vector3(px, 0.0, rng.randf_range(-0.15, 0.15))
		var paths: Array = []
		var heading := rng.randf() * TAU
		var nv := 2
		for vi in nv:
			var main := _path("main" if vi == 0 else "lateral", false, stem_r * (1.0 if vi == 0 else 0.8),
				stem_r * 0.5, _stem_col(crop), "ground")
			main["tendrils"] = true
			var p := root
			var hd := heading + float(vi) * PI + rng.randf_range(-0.5, 0.5)
			var d := 0.0
			var Lm := float(crop["length_m"]) * (1.0 if vi == 0 else 0.6) * rng.randf_range(0.8, 1.05)
			_push(main, p + Vector3(0, stem_r, 0), Vector3.UP, 0.0)
			while d < Lm:
				hd += rng.randf_range(-0.22, 0.22)
				p += Vector3(cos(hd), 0.0, sin(hd)) * STEP
				if absf(p.z) > 0.5 * W - 0.15:
					hd = -hd
					p.z = clampf(p.z, -0.5 * W + 0.15, 0.5 * W - 0.15)
				if absf(p.x) > 0.5 * L - 0.1:
					hd = PI - hd
					p.x = clampf(p.x, -0.5 * L + 0.1, 0.5 * L - 0.1)
				d += STEP
				_push(main, Vector3(p.x, stem_r + 0.004, p.z), Vector3.UP, d)
			paths.append(main)
			if vi == 0 and not lat.is_empty():
				var mp: Array = main["pts"]
				var md: Array = main["dist"]
				var every := maxi(1, int(round(float(lat.get("every", 5)) * float(crop["internode_m"]) / STEP)))
				var k := int(float(mp.size()) * float(lat.get("from", 0.2)))
				var ls := 1.0
				while k < mp.size() - 4:
					var lp := _path("lateral", false, stem_r * 0.7, stem_r * 0.45, _stem_col(crop), "ground")
					lp["tendrils"] = true
					var q: Vector3 = mp[k]
					var dir_prev: Vector3 = ((mp[k] as Vector3) - (mp[k - 1] as Vector3)).normalized()
					var h2 := atan2(dir_prev.z, dir_prev.x) + ls * rng.randf_range(0.9, 1.4)
					var dd: float = md[k]
					var ll := float(lat.get("len_m", 1.5)) * rng.randf_range(0.5, 1.0)
					var t := 0.0
					while t < ll:
						h2 += rng.randf_range(-0.2, 0.2)
						q += Vector3(cos(h2), 0.0, sin(h2)) * STEP
						q.z = clampf(q.z, -0.5 * W + 0.1, 0.5 * W - 0.1)
						t += STEP
						dd += STEP
						_push(lp, Vector3(q.x, stem_r * 0.7 + 0.004, q.z), Vector3.UP, dd)
					paths.append(lp)
					ls = -ls
					k += every
		out.append({"root": root, "paths": paths})
	return out


# ---------------------------------------------------------------------------
# Dressing: stems, leaves, tendrils, flowers, fruit
# ---------------------------------------------------------------------------

static func _dress_plant(k: Kit, pd: Dictionary, crop: Dictionary, r: Dictionary) -> Dictionary:
	var fruits := 0
	var leaves := 0
	var md := 0.01
	for pa in pd["paths"]:
		var dd: PackedFloat32Array = (pa as Dictionary)["dist"]
		if not bool((pa as Dictionary)["woody"]) and dd.size() > 0:
			md = maxf(md, dd[dd.size() - 1])
	var leaf: Dictionary = crop["leaf"]
	var fr: Dictionary = crop["fruit"]
	var internode := float(crop["internode_m"])
	var opposite := str(leaf.get("phyllo", "alt")) == "opp"
	var fruit_every := maxi(1, int(fr.get("every", 1)))
	var on := str(fr.get("on", "nodes"))
	var cucurbit := str(fr["kind"]) in ["bottle", "cylinder", "trombone", "butternut", "pumpkin"]
	for pa in pd["paths"]:
		var path: Dictionary = pa
		var pts: PackedVector3Array = path["pts"]
		var outs: PackedVector3Array = path["outs"]
		var dist: PackedFloat32Array = path["dist"]
		if pts.size() < 2:
			continue
		var woody := bool(path["woody"])
		var col: Color = path["col"]
		# Stem.
		var nseg := pts.size() - 1
		for i in nseg:
			var t0 := float(i) / float(nseg)
			var t1 := float(i + 1) / float(nseg)
			var r0 := lerpf(float(path["r0"]), float(path["r1"]), t0)
			var r1 := lerpf(float(path["r0"]), float(path["r1"]), t1)
			var a0 := dist[i] / md
			var a1 := dist[i + 1] / md
			k.part = 2.0 if woody else 4.0
			k.sd = k.rng.randf()
			var nsides := int(path["sides"])
			if k.detail < 1.0:
				nsides = 3 if r0 < 0.008 else maxi(3, nsides - 2)
			k.grow_seg(pts[i], pts[i + 1], r0, r1, col, nsides, a0, a1)
		if woody or not bool(path["leaves"]):
			continue
		# Nodes.
		var node_n := 0
		var next_node := internode * k.rng.randf_range(0.3, 0.9)
		var alt := 1.0
		var shoot_node := 0
		for i in range(1, pts.size()):
			if dist[i] - dist[0] < next_node:
				continue
			next_node += internode * k.rng.randf_range(0.85, 1.15)
			node_n += 1
			shoot_node += 1
			var p := pts[i]
			var o := outs[i]
			var tang := (pts[i] - pts[i - 1]).normalized()
			var arr := dist[i] / md
			var size_f := clampf(0.55 + 0.6 * (1.0 - arr * 0.4), 0.5, 1.15) * k.rng.randf_range(0.82, 1.12)
			var side_v := tang.cross(o).normalized()
			if side_v.length_squared() < 0.5:
				side_v = Vector3.RIGHT
			var sides: Array = [alt]
			if opposite:
				sides = [1.0, -1.0]
			alt = -alt
			for sv in sides:
				k.leaf_n += 1
				var keep := k.keep_leaf()
				k.mute = not keep
				var grow_f := 1.0 if k.detail >= 1.0 else minf(1.0 / sqrt(k.detail), 1.8)
				_leaf(k, p, o, side_v * float(sv), tang, leaf, size_f * grow_f, arr, str(path["hang"]))
				k.mute = false
				if keep:
					leaves += 1
			if bool(path["tendrils"]) and node_n % 2 == 0:
				k.mute = k.detail < 1.0
				_tendril(k, p, o, side_v * -alt, tang, arr)
				k.mute = false
			# Fruit.
			var want := false
			match on:
				"laterals":
					# Cones on the side arms; with no side arms (a teepee, a
					# panel), on the upper half of the bine.
					if str(r["form"]) == "hop_yard":
						want = str(path["kind"]) == "lateral" and node_n % 2 == 0
					else:
						want = arr > 0.45 and node_n % 3 == 0
				"shoot_base":
					want = str(path["kind"]) == "shoot" and (shoot_node == 2 or shoot_node == 3)
				_:
					want = node_n % fruit_every == fruit_every - 1 and arr > 0.18
			if want and not k.no_fruit and _fruit_allowed(path, o, p, fr):
				var ff := float(crop["fruit_from"]) + 0.12 * clampf(arr, 0.0, 1.0) + k.rng.randf_range(-0.02, 0.02)
				var ripe := maxf(ff + 0.1, float(crop["ripe_at"]) + 0.08 * arr + k.rng.randf_range(-0.02, 0.02))
				var nclu := maxi(1, int(fr.get("cluster", 1)))
				var small := str(fr["kind"]) in ["cone", "pod", "egg"]
				for ci in nclu:
					k.fruit_n += 1
					k.mute = k.detail < 1.0 and small and k.fruit_n % 2 == 0
					_fruit(k, p, o, tang, side_v, fr, str(path["hang"]), arr, ff + 0.01 * float(ci), ripe, ci, nclu)
					k.mute = false
					fruits += 1
				k.mute = k.detail < 1.0
				_flower(k, p, o, tang, crop, ff - 0.08, ff + 0.03, cucurbit)
				k.mute = false
			elif cucurbit and node_n % 3 == 1 and arr > 0.12:
				# Male flowers open along the vine through the season.
				var f0 := float(crop["fruit_from"]) - 0.06 + 0.15 * arr
				k.mute = k.detail < 1.0
				_flower(k, p, o, tang, crop, f0, minf(f0 + 0.3, float(crop["sen_from"])), true)
				k.mute = false
	return {"fruits": fruits, "leaves": leaves}


## Fruit hangs where there is room: inside a tunnel from its upper half
## (the ceiling), in front of a panel, under a pergola; on the ground beside
## a running vine.
## A fruit is set only where it has room to hang: under a roof (not on a
## wall) and with its length clear of the ground. A sprawling crop's fruit
## lies on the ground and always has room.
static func _fruit_allowed(path: Dictionary, o: Vector3, p: Vector3, fr: Dictionary) -> bool:
	var hang := str(path["hang"])
	if hang == "ground":
		return true
	if hang == "inside" and o.y <= 0.25:
		return false
	var drop := float(fr.get("len_m", 0.1)) + 0.08
	return p.y - drop > 0.03


static func _leaf(k: Kit, node: Vector3, o: Vector3, side: Vector3, tang: Vector3, leaf: Dictionary,
		size_f: float, arr: float, hang: String) -> void:
	var R := float(leaf["size_m"]) * 0.5 * size_f
	var pl := float(leaf.get("petiole_m", 0.08)) * size_f
	var jit := Vector3(k.jitter(0.3), k.jitter(0.2), k.jitter(0.3))
	var pdir := (o * 0.75 + side * 0.45 + Vector3.UP * 0.35 + jit).normalized()
	if hang == "ground":
		pdir = (Vector3.UP * 1.0 + side * 0.45 + jit * 0.6).normalized()
		pl *= 1.0 + 0.5 * k.rng.randf()
	var tip := node + pdir * pl
	k.part = 4.0
	k.sd = k.rng.randf()
	k.grow_seg(node, tip, 0.0022 * size_f + 0.001, 0.0016, Color(0.34, 0.5, 0.22), 3, arr, arr + 0.03)
	# The blade faces out and up; its tip hangs down on a wall.
	var N := (o + Vector3.UP * 0.65 + jit * 0.5).normalized()
	if o.y > 0.7:
		N = (Vector3.UP + jit * 0.6).normalized()
	var F := Vector3.DOWN - N * Vector3.DOWN.dot(N)
	if F.length_squared() < 0.04:
		F = pdir - N * pdir.dot(N)
	F = F.normalized()
	var col: Color = leaf["color"]
	col = col.lerp(col.lightened(0.25), k.rng.randf() * 0.5).lerp(Color(0.42, 0.6, 0.24), clampf(arr - 0.8, 0.0, 0.2) * 2.0)
	k.part = 0.0
	k.sd = k.rng.randf()
	k.set_grow(tip, arr + 0.005, arr + 0.06)
	var shape := str(leaf["shape"])
	match shape:
		"trifoliate":
			for li in 3:
				var ang := (float(li) - 1.0) * deg_to_rad(70.0)
				var d2 := (F * cos(ang) + N.cross(F) * sin(ang)).normalized()
				var base2 := tip + d2 * (0.0 if li == 1 else R * 0.05)
				k.leaflet(base2, d2, N, R * (1.0 if li == 1 else 0.85) * 1.3, R * 0.55, col)
		"pinnate":
			var rach := F * R * 2.6
			for pi in 2:
				var at := tip + rach * (0.35 + 0.35 * float(pi))
				for s2: float in [-1.0, 1.0]:
					var d3 := (F * 0.5 + N.cross(F) * s2).normalized()
					k.leaflet(at, d3, N, R * 1.1, R * 0.7, col)
			for s3: float in [-1.0, 1.0]:
				k.leaflet(tip, (F * 0.3 + N.cross(F) * s3).normalized(), N, R * 1.2, R * 0.9, col.lightened(0.08))
			k.part = 4.0
			k.grow_seg(tip, tip + rach, 0.0012, 0.0008, Color(0.38, 0.56, 0.3), 3, arr, arr + 0.04)
			k.part = 0.0
			k.set_grow(tip, arr + 0.005, arr + 0.06)
		_:
			var lobes := maxi(1, int(leaf.get("lobes", 1)))
			var depth := float(leaf.get("depth", 0.4))
			k.palm_blade(tip, F, N, R, lobes, depth if lobes > 1 else 0.0, col)


static func _tendril(k: Kit, p: Vector3, o: Vector3, side: Vector3, tang: Vector3, arr: float) -> void:
	k.part = 4.0
	k.sd = k.rng.randf()
	var reach := (side * 0.6 - o * 0.5 + tang * 0.3).normalized()
	var q := p + reach * k.rng.randf_range(0.03, 0.06)
	k.grow_seg(p, q, TENDRIL_R, TENDRIL_R, Color(0.4, 0.56, 0.24), 3, arr, arr + 0.02)
	var axis := (reach + tang * 0.4).normalized()
	var e1 := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
	var e2 := axis.cross(e1)
	var prev := q
	var n := 12
	for i in range(1, n + 1):
		var t := float(i) / float(n)
		var rr := lerpf(0.007, 0.002, t)
		var th := t * TAU * 2.5
		var c := q + axis * (0.02 * t) + (e1 * (cos(th) - 1.0) + e2 * sin(th)) * rr
		k.grow_seg(prev, c, TENDRIL_R, TENDRIL_R * 0.7, Color(0.4, 0.56, 0.24), 3, arr + 0.02, arr + 0.03)
		prev = c


static func _flower(k: Kit, p: Vector3, o: Vector3, tang: Vector3, crop: Dictionary, f0: float, f1: float,
		big: bool) -> void:
	var fl: Dictionary = crop["flower"]
	var R := 0.045 if big else 0.012
	var N := (o + Vector3.UP * 0.4).normalized()
	var c := p + o * (0.03 if big else 0.012) + N * 0.01
	k.part = 3.0
	k.sd = k.rng.randf()
	k.set_grow(c, f0, f1)
	var e1 := tang - N * tang.dot(N)
	if e1.length_squared() < 0.01:
		e1 = N.cross(Vector3.RIGHT)
	e1 = e1.normalized()
	var e2 := N.cross(e1)
	var col: Color = fl["color"]
	var petals := 5
	var ring: Array = []
	for i in petals * 2:
		var a := TAU * float(i) / float(petals * 2) + k.rng.randf() * 0.2
		var rr := R if i % 2 == 0 else R * 0.45
		ring.append(c + (e1 * cos(a) + e2 * sin(a)) * rr + N * (rr * (0.5 if big else 0.2)))
	var centre := c + N * (R * 0.15)
	for i in ring.size():
		k.tri(centre, ring[i], ring[(i + 1) % ring.size()], col.darkened(0.15 if i % 2 == 1 else 0.0), N)


## A fruit on its stalk. The stalk grows with the vine; the fruit swells from
## a0 to a1 (season shares), pivoting at the stalk.
static func _fruit(k: Kit, p: Vector3, o: Vector3, tang: Vector3, side: Vector3, fr: Dictionary,
		hang: String, arr: float, ff: float, ripe: float, ci: int, nclu: int) -> void:
	var kind := str(fr["kind"])
	var lenf := float(fr["len_m"]) * k.rng.randf_range(0.8, 1.15)
	var rf := float(fr["r_m"]) * k.rng.randf_range(0.85, 1.12)
	var col: Color = fr["color"]
	col = col.lerp(col.lightened(0.15), k.rng.randf() * 0.4)
	var spread := Vector3.ZERO
	if nclu > 1:
		var a := TAU * float(ci) / float(nclu) + k.rng.randf() * 0.6
		spread = (side * cos(a) + tang * sin(a)) * rf * 1.4
	var top := p
	var axis := Vector3.DOWN
	var stalk := 0.04
	match hang:
		"inside":
			var oh := Vector3(o.x, 0.0, o.z)
			top = p - o * (0.035 + TrellisForms.WIRE_R * 2.0) - oh.normalized() * (rf + 0.02) * oh.length()
		"front":
			top = p + o * (rf + 0.025)
		"below":
			top = p + Vector3.DOWN * 0.05
		"ground":
			var sd2 := side * (1.0 if k.rng.randf() < 0.5 else -1.0)
			if kind == "pumpkin":
				top = Vector3(p.x, 0.0, p.z) + sd2 * (rf + 0.06) + Vector3.UP * lenf
				axis = Vector3.DOWN
			else:
				top = Vector3(p.x, rf, p.z) + sd2 * (rf + 0.04)
				axis = (tang + sd2 * 0.3).normalized()
			stalk = 0.0
		_:
			top = p + Vector3.DOWN * 0.02 + Vector3(o.x, 0.0, o.z).normalized() * 0.02
	top += spread
	if kind in ["cone", "pod", "egg"]:
		stalk = 0.03 if kind != "egg" else 0.05
	if kind == "bunch":
		stalk = 0.03
	# Stalk (green, grows with the node).
	var s0 := p
	var s1 := top + (Vector3.UP * stalk if axis == Vector3.DOWN else -axis * 0.01)
	k.part = 4.0
	k.sd = k.rng.randf()
	k.grow_seg(s0, s1, 0.003 if lenf > 0.15 else 0.0015, 0.0025 if lenf > 0.15 else 0.0012,
		Color(0.36, 0.5, 0.22), 3, arr, arr + 0.03)
	k.part = 1.0
	k.sd = ripe
	k.set_grow(top, ff, ff + 0.14)
	if kind == "bunch":
		_bunch(k, top, lenf, rf, col)
		return
	# Rings and sides by how much the fruit is seen: a gourd is looked at, a
	# pea pod or a hop cone is one of hundreds.
	var n := 10
	var sides := 8
	match kind:
		"pumpkin":
			n = 9
			sides = 12
		"egg":
			n = 6
			sides = 6
		"cone":
			n = 6
			sides = 5
		"pod":
			n = 6
			sides = 4
	var cen := PackedVector3Array()
	var rad := PackedFloat32Array()
	var bend := (side if k.rng.randf() < 0.5 else -side) * (0.25 if kind == "trombone" else 0.05)
	for i in n + 1:
		var t := float(i) / float(n)
		var dirv := (axis + bend * t * t).normalized()
		var c := top + dirv * lenf * t
		if kind == "trombone":
			c = top + axis * lenf * t + bend * lenf * smoothstep(0.55, 1.0, t) * 0.8
		cen.append(c)
		rad.append(rf * _profile(kind, t))
	var ribs := 8 if kind == "pumpkin" else 0
	k.lathe(cen, rad, sides, col, ribs)


static func _profile(kind: String, t: float) -> float:
	var cap := sqrt(maxf(0.0, 1.0 - pow(2.0 * t - 1.0, 8.0)))
	match kind:
		"bottle":
			return (0.32 + 0.68 * smoothstep(0.28, 0.75, t)) * cap
		"cylinder":
			return (0.7 + 0.3 * smoothstep(0.0, 0.25, t)) * (0.92 + 0.08 * sin(PI * t)) * cap
		"trombone":
			return (0.55 + 1.25 * smoothstep(0.7, 0.92, t)) * cap
		"butternut":
			return (0.62 + 0.45 * smoothstep(0.45, 0.8, t)) * cap
		"pumpkin":
			return pow(maxf(sin(PI * t), 0.0), 0.55)
		"cone":
			return pow(maxf(sin(PI * pow(t, 0.8)), 0.0), 0.7) * (0.85 + 0.15 * absf(sin(t * 18.0)))
		"pod":
			return pow(maxf(sin(PI * t), 0.0), 0.35) * (0.85 + 0.15 * absf(sin(t * 16.0)))
		"egg":
			return pow(maxf(sin(PI * t), 0.0), 0.55)
	return sin(PI * t)


## A bunch of grapes: berries packed in a tapering cone under the stalk.
static func _bunch(k: Kit, top: Vector3, lenf: float, rb: float, col: Color) -> void:
	# A tight cone of berries, shoulders at the top (a wine-grape bunch holds
	# ~100; 44 drawn, packed so it reads as one cluster).
	var n := 44
	k.part = 1.0
	for i in n:
		var t := (float(i) + 0.5) / float(n)
		var y := t * lenf
		var cone_r := lenf * 0.2 * pow(1.0 - t, 0.8) + rb * 0.6
		var a := float(i) * 2.39996
		var rr := cone_r * sqrt(k.rng.randf_range(0.55, 1.0))
		var c := top + Vector3(cos(a) * rr, -y, sin(a) * rr)
		var cc := col.lerp(col.darkened(0.25), k.rng.randf() * 0.5)
		var bs := k.rng.randf_range(0.85, 1.15)
		# Far off one berry in three, larger, still a cluster's outline.
		var was := k.mute
		k.mute = was or (k.detail < 1.0 and i % 3 != 0)
		k.blob(c, Vector3.ONE * rb * bs * (1.0 if k.detail >= 1.0 else 1.45), cc)
		k.mute = was


# ---------------------------------------------------------------------------
# Mesh kit
# ---------------------------------------------------------------------------

class Kit:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var c := PackedColorArray()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var cus := PackedFloat32Array()
	var part := 0.0
	var sd := 0.0
	var a0 := 0.0
	var a1 := 0.0
	var pivot := Vector3.ZERO
	var rng := RandomNumberGenerator.new()
	## The far mesh (VineGrower.build's detail): a muted element still makes
	## its random draws but writes no vertices.
	var detail := 1.0
	var mute := false
	var leaf_n := 0
	var fruit_n := 0
	## A wild vine with no crop on it (the ruins' wall vines): no fruit, no flowers.
	var no_fruit := false

	func keep_leaf() -> bool:
		if detail >= 1.0:
			return true
		var every := maxi(1, int(round(1.0 / detail)))
		return leaf_n % every == 0

	func jitter(a: float) -> float:
		return (rng.randf() * 2.0 - 1.0) * a

	func set_grow(pv: Vector3, from_a: float, full_a: float) -> void:
		pivot = pv
		a0 = from_a
		a1 = full_a

	func _vert(p: Vector3, nn: Vector3, col: Color) -> void:
		if mute:
			return
		v.append(p)
		n.append(nn)
		c.append(col.srgb_to_linear())
		uv.append(Vector2(part, sd))
		uv2.append(Vector2(a1, 0.0))
		cus.append(pivot.x)
		cus.append(pivot.y)
		cus.append(pivot.z)
		cus.append(a0)

	## One triangle facing `hint` (Godot's front face is clockwise).
	func tri(a: Vector3, b: Vector3, cc: Vector3, col: Color, hint: Vector3) -> void:
		var nn := (b - a).cross(cc - a)
		if nn.length_squared() < 1e-16:
			return
		nn = nn.normalized()
		if nn.dot(hint) > 0.0:
			_vert(a, nn, col)
			_vert(cc, nn, col)
			_vert(b, nn, col)
		else:
			_vert(a, -nn, col)
			_vert(b, -nn, col)
			_vert(cc, -nn, col)

	## A triangle with its own normal at each corner (smooth shading); the
	## winding still follows the face against `hint`.
	func tri_n(a: Vector3, b: Vector3, cc: Vector3, na: Vector3, nb: Vector3, nc: Vector3,
			col: Color, hint: Vector3) -> void:
		var nn := (b - a).cross(cc - a)
		if nn.length_squared() < 1e-16:
			return
		if nn.normalized().dot(hint) > 0.0:
			_vert(a, na, col)
			_vert(cc, nc, col)
			_vert(b, nb, col)
		else:
			_vert(a, na, col)
			_vert(b, nb, col)
			_vert(cc, nc, col)

	func _ring(p: Vector3, axis: Vector3, r: float, sides: int) -> Array:
		var e1 := axis.cross(Vector3.UP if absf(axis.y) < 0.95 else Vector3.RIGHT).normalized()
		var e2 := axis.cross(e1).normalized()
		var out: Array = []
		for i in sides:
			var a := TAU * float(i) / float(sides)
			out.append(e1 * cos(a) + e2 * sin(a))
		return out.map(func(o): return [p + (o as Vector3) * r, o])

	## A tube segment from a to b. Its end grows out of its start as the vine
	## arrives (start ring: pivot a, a0 = a1 = arrival at a; end ring: pivot
	## a, a0 arrival at a, a1 arrival at b).
	func grow_seg(a: Vector3, b: Vector3, r0: float, r1: float, col: Color, sides: int, arr_a: float, arr_b: float) -> void:
		var ax := b - a
		if ax.length_squared() < 1e-12:
			return
		var u := ax.normalized()
		var ra := _ring(a, u, r0, sides)
		var rb := _ring(b, u, r1, sides)
		for i in sides:
			var j := (i + 1) % sides
			var pa0: Vector3 = ra[i][0]
			var pa1: Vector3 = ra[j][0]
			var pb0: Vector3 = rb[i][0]
			var pb1: Vector3 = rb[j][0]
			var mid := ((ra[i][1] as Vector3) + (ra[j][1] as Vector3)).normalized()
			_quad_grow(pa0, pa1, pb0, pb1, col, mid, a, arr_a, arr_b)

	func _quad_grow(pa0: Vector3, pa1: Vector3, pb0: Vector3, pb1: Vector3, col: Color, hint: Vector3,
			piv: Vector3, arr_a: float, arr_b: float) -> void:
		# Two triangles; each corner carries its own growth data.
		var corners := [[pa0, arr_a, arr_a], [pa1, arr_a, arr_a], [pb0, arr_a, arr_b], [pb1, arr_a, arr_b]]
		for t in [[0, 1, 2], [1, 3, 2]]:
			var A: Array = corners[t[0]]
			var B: Array = corners[t[1]]
			var C: Array = corners[t[2]]
			var nn := ((B[0] as Vector3) - (A[0] as Vector3)).cross((C[0] as Vector3) - (A[0] as Vector3))
			if nn.length_squared() < 1e-16:
				continue
			nn = nn.normalized()
			var order := [A, C, B] if nn.dot(hint) > 0.0 else [A, B, C]
			var nf := nn if nn.dot(hint) > 0.0 else -nn
			for q in order:
				var qa: Array = q
				pivot = piv
				a0 = float(qa[1])
				a1 = float(qa[2])
				_vert(qa[0], nf, col)

	## A plain tube (the structure).
	func tube_seg(a: Vector3, b: Vector3, r0: float, r1: float, col: Color, sides: int) -> void:
		grow_seg(a, b, r0, r1, col, sides, 0.0, 0.0)

	## A palmate or round blade: a fan round its petiole tip, lobed, cupped.
	func palm_blade(base: Vector3, F: Vector3, N: Vector3, R: float, lobes: int, depth: float, col: Color) -> void:
		var S := N.cross(F).normalized()
		var phm := deg_to_rad(150.0 if lobes > 1 else 165.0)
		var m := maxi(12, lobes * 4)
		var pts: Array = []
		for i in m + 1:
			var ph := -phm + 2.0 * phm * float(i) / float(m)
			var rr := R
			if lobes > 1:
				var q := (ph + phm) / (2.0 * phm) * float(lobes)
				q = q - floor(q)
				rr *= (1.0 - depth) + depth * pow(maxf(sin(PI * q), 0.0), 0.6)
				rr *= 0.72 + 0.28 * cos(ph * 0.9)
			else:
				rr *= (0.84 + 0.16 * cos(ph * 0.5)) * (1.0 + 0.12 * pow(maxf(cos(ph), 0.0), 8.0))
			var dirv := F * cos(ph) + S * sin(ph)
			var cup := N * 0.22 * rr * pow(rr / R, 2.0)
			var droop := F * -0.0 + Vector3.DOWN * 0.12 * rr * maxf(cos(ph), 0.0)
			pts.append(base + dirv * rr + cup + droop)
		var centre := base + N * 0.004 + F * R * 0.12
		for i in m:
			var cc := col if i % 2 == 0 else col.darkened(0.06)
			tri(centre, pts[i], pts[i + 1], cc, N)
		tri(base, centre, pts[0], col, N)
		tri(base, pts[m], centre, col, N)

	## An ovate leaflet from `base` along d.
	func leaflet(base: Vector3, d: Vector3, N: Vector3, ln: float, wd: float, col: Color) -> void:
		var S := N.cross(d).normalized()
		var segs := 3
		var prev_l := base
		var prev_r := base
		for i in range(1, segs + 1):
			var t := float(i) / float(segs)
			var w := sin(PI * pow(t, 0.7)) * 0.5 * wd
			var cen := base + d * ln * t + N * 0.12 * ln * t * (1.0 - t)
			var l := cen + S * w
			var rr := cen - S * w
			if i == segs:
				tri(prev_l, prev_r, cen, col, N)
			else:
				tri(prev_l, prev_r, l, col, N)
				tri(prev_r, rr, l, col.darkened(0.05), N)
			prev_l = l
			prev_r = rr

	## A surface of revolution round a centre line (one radius a ring); ribs
	## > 0 grooves it (a pumpkin).
	func lathe(cen: PackedVector3Array, rad: PackedFloat32Array, sides: int, col: Color, ribs: int) -> void:
		var rings: Array = []
		var norms: Array = []
		for i in cen.size():
			var tg := Vector3.ZERO
			if i == 0:
				tg = cen[1] - cen[0]
			elif i == cen.size() - 1:
				tg = cen[i] - cen[i - 1]
			else:
				tg = cen[i + 1] - cen[i - 1]
			tg = tg.normalized()
			var e1 := tg.cross(Vector3.RIGHT if absf(tg.x) < 0.9 else Vector3.FORWARD).normalized()
			var e2 := tg.cross(e1).normalized()
			# The surface leans by how fast the radius changes along the fruit.
			var i0 := maxi(0, i - 1)
			var i1 := mini(cen.size() - 1, i + 1)
			var slope := (rad[i1] - rad[i0]) / maxf(cen[i1].distance_to(cen[i0]), 1e-5)
			var ring: Array = []
			var nring: Array = []
			for s in sides:
				var a := TAU * float(s) / float(sides)
				var rr := rad[i]
				if ribs > 0:
					rr *= 1.0 - 0.08 * pow(absf(cos(a * float(ribs) * 0.5)), 3.0)
				var radial := e1 * cos(a) + e2 * sin(a)
				ring.append(cen[i] + radial * rr)
				nring.append((radial - tg * slope).normalized())
			rings.append(ring)
			norms.append(nring)
		for i in cen.size() - 1:
			var shade := col.darkened(0.1 * (1.0 - float(i) / float(cen.size())))
			for s in sides:
				var t2 := (s + 1) % sides
				var q00: Vector3 = rings[i][s]
				var q01: Vector3 = rings[i][t2]
				var q10: Vector3 = rings[i + 1][s]
				var q11: Vector3 = rings[i + 1][t2]
				var mid := (cen[i] + cen[i + 1]) * 0.5
				var n00: Vector3 = norms[i][s]
				var n01: Vector3 = norms[i][t2]
				var n10: Vector3 = norms[i + 1][s]
				var n11: Vector3 = norms[i + 1][t2]
				tri_n(q00, q01, q11, n00, n01, n11, shade, (q00 + q11) * 0.5 - mid)
				tri_n(q00, q11, q10, n00, n11, n10, shade, (q00 + q11) * 0.5 - mid)

	## An octahedron (a berry).
	func blob(ctr: Vector3, r: Vector3, col: Color) -> void:
		var px := ctr + Vector3(r.x, 0, 0)
		var nx := ctr - Vector3(r.x, 0, 0)
		var py := ctr + Vector3(0, r.y, 0)
		var ny := ctr - Vector3(0, r.y, 0)
		var pz := ctr + Vector3(0, 0, r.z)
		var nz := ctr - Vector3(0, 0, r.z)
		for f in [[px, py, pz], [pz, py, nx], [nx, py, nz], [nz, py, px],
				[pz, ny, px], [nx, ny, pz], [nz, ny, nx], [px, ny, nz]]:
			var cen: Vector3 = ((f[0] as Vector3) + (f[1] as Vector3) + (f[2] as Vector3)) / 3.0
			tri(f[0], f[1], f[2], col, cen - ctr)

	func commit() -> ArrayMesh:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_COLOR] = c
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_CUSTOM0] = cus
		var m := ArrayMesh.new()
		if v.size() > 0:
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
				Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		return m

	func commit_plain() -> ArrayMesh:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_COLOR] = c
		var m := ArrayMesh.new()
		if v.size() > 0:
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		return m
