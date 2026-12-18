class_name HouseRunMesh
extends RefCounted

## Draws one house run as the thing it is: a pipe in straight lengths with an elbow at
## every turn and a tee where it leaves another pipe, or a cable or soft tube bent at
## its own radius. Pure: points in, an ArrayMesh out (vertex colours; one surface).
##
## LOOKS. "service" paints the whole run in its service colour (hot red, cold blue,
## power yellow ...). "real" paints it as the product: black ABS, white PVC, copper,
## Romex in the jacket colour its gauge is sold in, yellow CSST.

## NM-B jacket colours by gauge (the makers' common code since 2001).
const NM_JACKET := {14: Color(0.95, 0.94, 0.90), 12: Color(0.96, 0.80, 0.18), 10: Color(0.93, 0.48, 0.12),
	8: Color(0.10, 0.10, 0.11), 6: Color(0.10, 0.10, 0.11)}
const HUB := 1.17             ## a fitting's outside over the pipe's


static func is_real(conn: Dictionary) -> bool:
	return str((conn.get("conduit_style", {}) as Dictionary).get("house_look", "")) == "real"


## {pipe, fit, metallic, roughness} of a kind.
static func look_of(type_id: String, style: Dictionary, real: bool, service: Color) -> Dictionary:
	if not real:
		return {"pipe": service, "fit": service.lightened(0.12), "metallic": 0.0, "roughness": 0.6}
	var meta := ConduitKinds.type_meta(type_id)
	var c: Color = meta.get("color", Color.WHITE)
	if type_id == "romex":
		c = NM_JACKET.get(int(ConduitSpecs.row(type_id, style).get("value", 12)), c)
	return {"pipe": c, "fit": meta.get("fitting_color", c.lightened(0.05)),
		"metallic": float(meta.get("metallic", 0.0)), "roughness": float(meta.get("roughness", 0.6))}


## The run's mesh. opts: {real, service (Color), tee ("a" | "b" | ""), grow (extra
## radius, for a view that must read from far off)}.
static func build(pts: PackedVector3Array, type_id: String, style: Dictionary, opts: Dictionary) -> ArrayMesh:
	var st := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray(), "i": PackedInt32Array()}
	append(st, pts, type_id, style, opts)
	return to_mesh(st)


static func empty() -> Dictionary:
	return {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray(), "i": PackedInt32Array()}


static func to_mesh(st: Dictionary) -> ArrayMesh:
	var m := ArrayMesh.new()
	if (st["v"] as PackedVector3Array).is_empty():
		return m
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = st["v"]
	arr[Mesh.ARRAY_NORMAL] = st["n"]
	arr[Mesh.ARRAY_COLOR] = st["c"]
	arr[Mesh.ARRAY_INDEX] = st["i"]
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


static func append(st: Dictionary, pts_in: PackedVector3Array, type_id: String, style: Dictionary, opts: Dictionary) -> void:
	var pts := HouseRunRouter.clean(pts_in)
	if pts.size() < 2:
		return
	var lk := look_of(type_id, style, bool(opts.get("real", false)), opts.get("service", Color.WHITE))
	var od := ConduitSpecs.od_m(type_id, style)
	var r := maxf(od * 0.5, float(opts.get("min_r", 0.0))) + float(opts.get("grow", 0.0))
	var sides := 12 if r > 0.02 else 8
	var bend := ConduitSpecs.bend_radius_m(type_id, style)
	# cable, soft tube and EMT are one piece, bent; the rest are lengths and fittings
	if ConduitSpecs.routing_style(type_id) == "flex_route" or type_id in ["romex", "emt_conduit", "ducting"]:
		_tube(st, ConduitFillet.apply(pts, maxf(bend, r * 2.0), 15.0)["points"], r, sides, lk["pipe"])
	else:
		var fr := maxf(bend, r * 1.6)
		for i in range(pts.size() - 1):
			_tube(st, PackedVector3Array([pts[i] if i == 0 else _back(pts, i, i + 1, fr),
				pts[i + 1] if i + 2 == pts.size() else _back(pts, i + 1, i, fr)]), r, sides, lk["pipe"])
		for i in range(1, pts.size() - 1):
			var t0 := _back(pts, i, i - 1, fr + r * 1.1)
			var t1 := _back(pts, i, i + 1, fr + r * 1.1)
			_tube(st, ConduitFillet.apply(PackedVector3Array([t0, pts[i], t1]), fr, 22.5)["points"], r * HUB, sides, lk["fit"])
	match str(opts.get("tee", "")):
		"a":
			_tee(st, pts[0], pts[1], r, sides, lk["fit"])
		"b":
			_tee(st, pts[pts.size() - 1], pts[pts.size() - 2], r, sides, lk["fit"])


## The point `d` along the leg from corner i toward corner j (at most half of it).
static func _back(pts: PackedVector3Array, i: int, j: int, d: float) -> Vector3:
	var leg := pts[i].distance_to(pts[j])
	return pts[i].lerp(pts[j], minf(d / maxf(leg, 1e-6), 0.5))


## A tee: the branch's hub, and the body round the pipe it leaves.
static func _tee(st: Dictionary, at: Vector3, toward: Vector3, r: float, sides: int, c: Color) -> void:
	var d := (toward - at).normalized()
	_tube(st, PackedVector3Array([at - d * r * 1.25, at + d * minf(r * 3.0, at.distance_to(toward))]), r * HUB * 1.06, sides, c)


## A closed tube along a path. Rings are carried along without twisting.
static func _tube(st: Dictionary, path: PackedVector3Array, r: float, sides: int, c: Color) -> void:
	var p := PackedVector3Array()
	for q: Vector3 in path:
		if p.is_empty() or q.distance_to(p[p.size() - 1]) > 1e-5:
			p.append(q)
	if p.size() < 2:
		return
	var v: PackedVector3Array = st["v"]
	var n: PackedVector3Array = st["n"]
	var col: PackedColorArray = st["c"]
	var idx: PackedInt32Array = st["i"]
	var cl := c.srgb_to_linear()
	var t := (p[1] - p[0]).normalized()
	var u := t.cross(Vector3.UP if absf(t.y) < 0.9 else Vector3.RIGHT).normalized()
	var base := v.size()
	var m := p.size()
	for i in m:
		var t2 := (p[mini(i + 1, m - 1)] - p[maxi(i - 1, 0)]).normalized()
		u = (u - t2 * u.dot(t2)).normalized()
		var w := t2.cross(u)
		for k in sides:
			var a := TAU * float(k) / float(sides)
			var d := u * cos(a) + w * sin(a)
			v.append(p[i] + d * r)
			n.append(d)
			col.append(cl)
	for i in m - 1:
		for k in sides:
			var a0 := base + i * sides + k
			var a1 := base + i * sides + (k + 1) % sides
			# clockwise from outside
			idx.append_array([a0, a1 + sides, a1, a0, a0 + sides, a1 + sides])
	for e in 2:
		var q := p[0] if e == 0 else p[m - 1]
		var d := (p[0] - p[1]).normalized() if e == 0 else (p[m - 1] - p[m - 2]).normalized()
		var ring := base if e == 0 else base + (m - 1) * sides
		var o := v.size()
		v.append(q)
		n.append(d)
		col.append(cl)
		for k in sides:
			v.append(v[ring + k])
			n.append(d)
			col.append(cl)
		for k in sides:
			var b0 := o + 1 + k
			var b1 := o + 1 + (k + 1) % sides
			idx.append_array([o, b0, b1] if e == 0 else [o, b1, b0])
	st["v"] = v
	st["n"] = n
	st["c"] = col
	st["i"] = idx


static var _mats := {}


## The material for a look (shared; vertex colours). `over` draws it through everything.
static func material(lk: Dictionary, over: bool = false) -> StandardMaterial3D:
	var key := "%.2f|%.2f|%s" % [float(lk["metallic"]), float(lk["roughness"]), over]
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.metallic = float(lk["metallic"])
		m.roughness = float(lk["roughness"])
		m.no_depth_test = over
		if over:
			# after the ghosted walls, which are see-through: an opaque run would be drawn first and veiled by them
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.render_priority = 10
		_mats[key] = m
	return _mats[key]
