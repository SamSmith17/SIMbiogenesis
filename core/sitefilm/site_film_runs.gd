class_name SiteFilmRuns
extends RefCounted
## A house's wires and pipes as growing tubes for the site report film. The layout is the
## house's own when it has one, else HouseServices.plan_auto's, worked out on a copy: nothing
## is written to the house or the graph. The wiring shows the current moving (`flow`), and the
## utility's wire from the pole to the panel is one more tube (`service`) where the house has one.

const SHADER := preload("res://core/sitefilm/site_film_run.gdshader")
const SIDES := 6
const BACKED := ["furnace", "fridge", "light", "internet", "router"]   ## what a backup feeds here
## Film groups in the order they grow: [id, words, service colour, services, radius m].
const GROUPS := [
	["power", "Electrical wiring", "power_ac", 0.010],
	["cold", "Cold water", "cold_water", 0.026],
	["hot", "Hot water", "hot_water", 0.026],
	["drain", "Drains and vents", "drain", 0.040],
	["gas", "Gas", "fuel", 0.026],
]


static func group_of(svc: String) -> String:
	var s := svc.to_lower()
	if s.contains("hot"):
		return "hot"
	if s.contains("cold") or s == "water":
		return "cold"
	if s.contains("drain") or s.contains("vent") or s.contains("waste"):
		return "drain"
	if s.contains("gas") or s.contains("fuel"):
		return "gas"
	return "power"


## {node: Node3D, rows: [{id, words, color, count, metres}], mats: {id: ShaderMaterial}, stats}
## for a doc with runs. The node stands in the plan's frame.
static func build(doc: Dictionary) -> Dictionary:
	var tubes := {}
	var rows: Array = []
	for g: Array in GROUPS:
		tubes[g[0]] = _empty(float(g[3]))
	var backed := backed_circuits(doc)
	for r: Dictionary in doc.get("runs", []):
		var pts := HouseAutowire.path_of(r)
		if pts.size() >= 2:
			_tube(tubes[group_of(str(r.get("svc", "")))], pts, 1.0 if backed.has(str(r.get("circuit", ""))) else 0.0)
	var root := Node3D.new()
	root.name = "SiteFilmRuns"
	var mats := {}
	for g: Array in GROUPS:
		var t: Dictionary = tubes[g[0]]
		if int(t["count"]) == 0:
			continue
		var col := ServicePalette.color_of(str(g[2]))
		mats[g[0]] = _add(root, t, col, 20 + mini(GROUPS.find(g), 4))   # the wiring lies under the pipes
		mats[g[0]].set_shader_parameter("pulse_dir", -1.0 if g[0] == "drain" else 1.0)
		mats[g[0]].set_shader_parameter("current", 1.0 if g[0] == "power" else 0.0)
		rows.append({"id": g[0], "words": g[1], "color": col, "count": t["count"], "metres": t["metres"]})
	return {"node": root, "rows": rows, "mats": mats, "stats": HouseAutowire.stats(doc)}


## The utility's wire as one tube, in the plan's frame: the pole, the span, down the mast to the
## meter, and on to the panel. {} when the house has no overhead service.
static func add_service(built: Dictionary, spec: Dictionary, doc: Dictionary, foot: Vector3) -> void:
	var pl := HouseServiceDrop.plan_for(spec)
	if pl.is_empty():
		return
	var head := HouseServiceDrop.head_of(pl)
	var pts := service_path(pl, foot)
	for e: Dictionary in HouseFixtures.all(doc):
		if str((e["fx"] as Dictionary)["kind"]) != "panel":
			continue
		var ps := HouseFixtures.pose(doc, int(e["storey"]), e["fx"])
		if not ps.is_empty():
			var a := pts[-1]
			var b: Vector3 = ps["pos"]
			pts.append_array([Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z), b])
		break
	var t := _empty(0.022)
	_tube(t, pts)
	var mat := _add(built["node"], t, ServicePalette.color_of("power_ac"), 25)
	mat.set_shader_parameter("current", 1.0)
	mat.set_shader_parameter("spacing", 2.4)
	built["mats"]["service"] = mat
	built["service_head"] = head


static func service_path(pl: Dictionary, foot: Vector3) -> PackedVector3Array:
	var head := HouseServiceDrop.head_of(pl)
	var to := Vector2(head.x - foot.x, head.z - foot.z)
	var dir := to.normalized() if to.length() > 0.1 else Vector2(0, 1)
	var tie: Vector3 = PoleBuilder.frame(foot, Vector2(-dir.y, dir.x)) * (PoleBuilder.ties("single")["s"] as Vector3)
	var pts := HouseServiceDrop.wire_points(tie, head)
	var m: Vector3 = pl["meter"]
	pts.append(m + (pl["out"] as Vector3) * 0.08)
	return pts


## The circuits a small backup feeds, by their names: {circuit id: true}.
static func backed_circuits(doc: Dictionary) -> Dictionary:
	var out := {}
	for e: Dictionary in HouseFixtures.all(doc):
		for c: Variant in (e["fx"] as Dictionary).get("circuits", []):
			if not c is Dictionary:
				continue
			var w := HouseAutowire._words("%s %s" % [c.get("name", ""), c.get("feeds", "")])
			for b: String in BACKED:
				if w.has(b):
					out[str(c["id"])] = true
	return out


static func _empty(r: float) -> Dictionary:
	return {"v": [], "n": [], "u": [], "u2": [], "i": [], "count": 0, "metres": 0.0, "r": r}


static func _add(root: Node3D, t: Dictionary, col: Color, order: int) -> ShaderMaterial:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(t["v"] as Array)
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(t["n"] as Array)
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array(t["u"] as Array)
	arr[Mesh.ARRAY_TEX_UV2] = PackedVector2Array(t["u2"] as Array)
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array(t["i"] as Array)
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.render_priority = order
	mat.set_shader_parameter("run_color", Vector3(col.r, col.g, col.b))
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1.0
	root.add_child(mi)
	return mat


static func _tube(t: Dictionary, pts: PackedVector3Array, backed: float = 1.0) -> void:
	var total := 0.0
	for i in range(1, pts.size()):
		total += pts[i - 1].distance_to(pts[i])
	if total < 0.05:
		return
	t["count"] = int(t["count"]) + 1
	t["metres"] = float(t["metres"]) + total
	var r := float(t["r"])
	var vs: Array = t["v"]
	var ns: Array = t["n"]
	var us: Array = t["u"]
	var u2: Array = t["u2"]
	var ix: Array = t["i"]
	var s := 0.0
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var ln := a.distance_to(b)
		if ln < 0.002:
			continue
		var f := (b - a) / ln
		var side := f.cross(Vector3.UP if absf(f.y) < 0.9 else Vector3.RIGHT).normalized()
		var up := side.cross(f)
		var base := vs.size()
		for e in 2:
			# each piece runs a radius past its corners, so a bend has no gap
			var p := (a - f * r) if e == 0 else (b + f * r)
			var at := s if e == 0 else s + ln
			for k in SIDES:
				var ang := TAU * float(k) / float(SIDES)
				var n := side * cos(ang) + up * sin(ang)
				vs.append(p + n * r)
				ns.append(n)
				us.append(Vector2(at / total, at))
				u2.append(Vector2(backed, 0.0))
		for k in SIDES:
			var k2 := (k + 1) % SIDES
			# clockwise seen from outside
			ix.append_array([base + k, base + k2, base + SIDES + k, base + k2, base + SIDES + k2, base + SIDES + k])
		s += ln
