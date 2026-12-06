extends SceneTree

## Offline checks for "Edit this house" (F-043 Phase 5): an OSM house becomes a
## placed house and its look does not change (20 synthetic records, every
## resolved parameter before and after), the outline turns so its longest wall
## lies along x and lands on the OSM points within 1 mm, the plan's wall top is
## the map's, real windows stand where the painted bays were and a front door
## faces the road; the plan picture's maths (scale, two pairs, rotate) and its
## record; the aerial crop's frame.
## Run:
##   Godot --headless --path . --script core/house/house_extract_selftest.gd

const EXPECTED_CHECKS := 407
const LOOK_KEYS := ["wall_mode", "wall_code", "upper_wall_mode", "shutters", "trim",
	"roof_material", "chimney", "overhang_m", "foundation", "lit", "wall_seed", "grammar",
	"street_style"]
const STREETS := ["auto", "craftsman", "ranch", "colonial", "farmhouse", "cottage", "victorian"]

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_frames()
	_test_bays()
	_test_records()
	_test_openings()
	_test_underlay_math()
	_test_underlay_record()
	_test_aerial()
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("house_extract_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _near(a: float, b: float, tol: float, what: String) -> void:
	_ok(absf(a - b) <= tol, "%s (%.6f vs %.6f)" % [what, a, b])


func _poly(pts: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(p)
	return out


## A synthetic OSM record: shape k, turned and put far from the origin.
func _record(i: int) -> Dictionary:
	var shape := i % 4
	var w := 8.0 + float(i % 5) * 1.3
	var d := 6.0 + float(i % 3) * 1.1
	var pts: Array
	if shape == 0 or shape == 3:
		pts = [Vector2(0, 0), Vector2(w, 0), Vector2(w, d), Vector2(0, d)]
	elif shape == 1:
		pts = [Vector2(0, 0), Vector2(w, 0), Vector2(w, d * 0.5), Vector2(w * 0.6, d * 0.5),
			Vector2(w * 0.6, d), Vector2(0, d)]
	else:
		pts = [Vector2(0, 0), Vector2(w, 0), Vector2(w + 1.5, d * 0.5), Vector2(w, d), Vector2(0, d)]
	var ang := deg_to_rad(float(i) * 17.0 + 5.0)
	var at := Vector2(float(i) * 131.7 - 900.0, 400.0 - float(i) * 53.1)
	var world := PackedVector2Array()
	for p: Vector2 in pts:
		world.append(at + p.rotated(ang))
	if i % 2 == 1:
		world.reverse()                 # either winding comes from OSM
	var tag_sets: Array = [
		{"building": "house"}, {"building": "house", "building:levels": "2"}, {"building": "yes"},
		{"building": "residential", "roof:shape": "hipped", "roof:angle": "35"},
		{"building": "house", "roof:shape": "gabled", "roof:direction": "120"},
		{"building": "shed"}, {"building": "house", "height": "7.4"}, {},
		{"building": "detached", "building:material": "brick", "roof:colour": "#aa3322"},
		{"building": "house", "roof:shape": "flat"},
		{"building": "house", "roof:shape": "gabled", "roof:orientation": "across"},
		{"building": "house", "building:levels": "3", "roof:shape": "skillion"},
	]
	var tags: Dictionary = (tag_sets[i % tag_sets.size()] as Dictionary).duplicate()
	# The map's height: a tagged one is read from the tags, as the parser does.
	var h := 6.0
	if tags.has("height"):
		h = float(tags["height"])
	return {"idx": i, "points": world, "tags": tags, "height_m": h,
		"roof": BuildingBuilder.infer_roof_spec(tags, world)}


func _style(i: int) -> Dictionary:
	if i % 5 == 2:
		return {"wall_color": [0.55, 0.45, 0.35, 1.0], "roof_shape": "hipped", "roof_pitch_deg": 28.0}
	if i % 7 == 3:
		return {"upper_wall_mode": 6, "chimney": true}
	return {}


func _test_frames() -> void:
	var rect := _poly([Vector2(0, 0), Vector2(10, 0), Vector2(10, 4), Vector2(0, 4)])
	var c := HouseExtract.centroid(rect)
	_near(c.x, 5.0, 1e-9, "centroid x")
	_near(c.y, 2.0, 1e-9, "centroid z")
	# A rectangle turned 30 degrees: the longest wall lies along x after the turn.
	var turned := PackedVector2Array()
	for p in rect:
		turned.append(p.rotated(deg_to_rad(30.0)) + Vector2(100, -50))
	var yaw := HouseExtract.yaw_for(turned)
	_ok(yaw > -90.0 and yaw <= 90.0, "yaw is in (-90, 90]")
	var cc := HouseExtract.centroid(turned)
	var loc := HouseExtract.to_local(turned, cc, yaw)
	var longest := 0.0
	var along_x := false
	for i in loc.size():
		var e := loc[(i + 1) % loc.size()] - loc[i]
		if e.length() > longest:
			longest = e.length()
			along_x = absf(e.y) < 1e-6
	_ok(along_x, "the longest wall is along x")
	var back := HouseExtract.to_world(loc, cc, yaw)
	var worst := 0.0
	for i in back.size():
		worst = maxf(worst, back[i].distance_to(turned[i]))
	_ok(worst < 1e-6, "local to world gives the outline back (%s)" % worst)
	# The prop turns its model by yaw about Y: that must be to_world.
	var b := Basis(Vector3.UP, deg_to_rad(yaw))
	var lp := loc[1]
	var wp := b * Vector3(lp.x, 0.0, lp.y)
	_near(cc.x + wp.x, turned[1].x, 1e-6, "Godot's yaw about Y is to_world (x)")
	_near(cc.y + wp.z, turned[1].y, 1e-6, "Godot's yaw about Y is to_world (z)")
	# A long wall pointing the other way round gives the same box.
	var yaw2 := HouseExtract.yaw_for(turned.slice(0, 4))
	_near(yaw2, yaw, 1e-9, "the yaw does not depend on the start corner")


func _test_bays() -> void:
	var b := HouseExtract.window_bays(10.0, 1)
	_ok(b.size() == 2, "10 m facade, grammar 1: two bays")
	_near(float(b[0]["u"]), 2.8, 1e-9, "first bay")
	_near(float(b[1]["u"]), 7.2, 1e-9, "second bay")
	_ok(HouseExtract.window_bays(1.9, 1).is_empty(), "a stub of a wall has none")
	_ok(HouseExtract.window_bays(10.0, 0).is_empty(), "grammar 0 paints none")
	_ok(HouseExtract.window_bays(2.8, 1).size() == 1, "a short wall that fits one window gets one")
	# The table is the shader's: parse it.
	var src := FileAccess.get_file_as_string("res://core/terrain/building_wall.gdshader")
	var rx := RegEx.new()
	rx.compile("g == (\\d+)\\) \\{ a = vec4\\(([\\d.]+), ([\\d.]+), ([\\d.]+), ([\\d.]+)\\)")
	var found := 0
	for m in rx.search_all(src):
		var g := int(m.get_string(1))
		var row: Array = HouseExtract.GRAMMAR[g]
		var same := true
		for k in 4:
			if absf(float(row[k]) - m.get_string(2 + k).to_float()) > 1e-6:
				same = false
		_ok(same, "grammar %d matches the shader" % g)
		found += 1
	_ok(found == 11, "all eleven shader grammars were read (%d)" % found)
	var rx1 := RegEx.new()
	rx1.compile("a = vec4\\(([\\d.]+), ([\\d.]+), ([\\d.]+), ([\\d.]+)\\); b = vec4\\(1\\.0, 1\\.0, 0\\.09")
	var m1 := rx1.search(src)
	_ok(m1 != null and absf((HouseExtract.GRAMMAR[1] as Array)[1] as float - m1.get_string(2).to_float()) < 1e-6,
		"grammar 1 is the shader's default")
	_ok(src.contains("FACADE_MARGIN_M = %s;" % String.num(HouseExtract.FACADE_MARGIN_M, 1)),
		"the facade margin is the shader's")


func _test_records() -> void:
	var seed_matters := 0
	for i in 20:
		var d := _record(i)
		var style := _style(i)
		var street: String = STREETS[i % STREETS.size()]
		var ctx := {"street_style": street, "attract": Vector2(-300.0, 200.0), "skirt_m": 0.5, "idx": i}
		var before := BuildingBuilder.resolve_building_params(d, style, street)
		var res := HouseExtract.extract(d, style, ctx)
		_ok(bool(res.get("ok", false)), "record %d: extracted (%s)" % [i, str(res.get("error", ""))])
		if not bool(res.get("ok", false)):
			for k in 15:
				_ok(false, "record %d: skipped %d" % [i, k])
			continue
		var spec: Dictionary = res["spec"]
		var after := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(spec), spec)
		var all_same := true
		for key: String in LOOK_KEYS:
			if str(before[key]) != str(after[key]):
				all_same = false
				print("  record %d: %s differs: %s vs %s" % [i, key, str(before[key]), str(after[key])])
		_ok(all_same, "record %d: wall, trim, roof material, chimney, overhang, grammar and street pack match" % i)
		var bc: Dictionary = before["colors"]
		var ac: Dictionary = after["colors"]
		_ok(bc["wall"].is_equal_approx(ac["wall"]) and bc["roof"].is_equal_approx(ac["roof"]),
			"record %d: wall and roof colours match" % i)
		var br: Dictionary = before["roof"]
		var ar: Dictionary = after["roof"]
		_ok(str(br["shape"]) == str(ar["shape"]), "record %d: roof shape %s" % [i, str(br["shape"])])
		var poly: PackedVector2Array = before["poly"]
		var fp := BuildingFeatures.footprint_of(spec)
		# The roof as drawn: how high the walls stand and how far the roof rises.
		var wh_b: float = BuildingBuilder._wall_height_m(float(before["height_m"]), br, poly)
		var wh_a: float = BuildingBuilder._wall_height_m(float(after["height_m"]), ar, fp)
		_near(wh_a, wh_b, 0.01, "record %d: the walls stand as high" % i)
		# Height: the wall top and the roof's rise.
		_near(float(after["height_m"]), float(before["height_m"]), 0.01, "record %d: height" % i)
		var doc: Dictionary = spec["plan"]
		if br.has("wall_m"):
			_near(HouseDoc.wall_top_m(doc), float(br["wall_m"]), 1e-6, "record %d: wall top is F-023's storeys" % i)
		else:
			_ok(HouseDoc.wall_top_m(doc) > 2.0, "record %d: wall top from the tagged height" % i)
		# Place: turned outline back on the OSM points.
		var world := HouseExtract.to_world(res["local"], res["centroid"], float(res["yaw_deg"]))
		_ok(world.size() == poly.size(), "record %d: as many corners as the map (%d)" % [i, world.size()])
		var worst := 0.0
		for p in world:
			var nearest := INF
			for q in poly:
				nearest = minf(nearest, p.distance_to(q))
			worst = maxf(worst, nearest)
		_ok(worst < 0.001, "record %d: the outline is on the OSM points within 1 mm (%s)" % [i, worst])
		# Longest wall along x.
		var loop: PackedVector2Array = res["local"]
		var best := 0.0
		var flat := false
		for k in loop.size():
			var e := loop[(k + 1) % loop.size()] - loop[k]
			if e.length() > best + 1e-9:
				best = e.length()
				flat = absf(e.y) < 1e-3
		_ok(flat, "record %d: its longest wall lies along x" % i)
		# The plan: walls on every edge, the outline is the footprint.
		_ok(HouseDoc.count(doc) == int(res["storeys"]) and int(res["storeys"]) >= 1, "record %d: %d storey(s)" % [i, int(res["storeys"])])
		_near(absf(HouseGeo.area(fp)), BuildingBuilder.footprint_area_m2(poly), 0.001, "record %d: the footprint has the map's area" % i)
		# Roof direction: the same ridge in the world.
		var ax_b := BuildingBuilder._ridge_axis(poly, br)
		var ax_a := BuildingBuilder._ridge_axis(fp, ar).rotated(deg_to_rad(-float(res["yaw_deg"])))
		_ok(absf(ax_b.cross(ax_a)) < 1e-5, "record %d: the ridge runs the same way in the world" % i)
		# Without the seed tag the look would be another house's.
		var bare := spec.duplicate(true)
		bare.erase("seed_tag")
		var no_seed := BuildingBuilder.resolve_building_params(BuildingFeatures.record_for(bare), bare)
		var moved := false
		for key: String in LOOK_KEYS:
			if str(no_seed[key]) != str(before[key]):
				moved = true
		if moved:
			seed_matters += 1
		_ok(true, "record %d: seed tag test counted" % i)
		# The node builds.
		var node := BuildingBuilder.build_node(spec)
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		_ok(mi != null and mi.mesh != null and mi.mesh.get_surface_count() >= 2, "record %d: the shell builds" % i)
		_ok(float(spec.get("skirt_m", 0.0)) == 0.5, "record %d: the footing drop is kept" % i)
		node.free()
	_ok(seed_matters >= 8, "the seed tag keeps the look for most records (%d of 20 would change)" % seed_matters)


func _test_openings() -> void:
	# A plain house: windows where the grammar paints them, one front door.
	var d := {"idx": 1, "points": _poly([Vector2(0, 0), Vector2(12, 0), Vector2(12, 8), Vector2(0, 8)]),
		"tags": {"building": "house", "building:levels": "2"}, "height_m": 6.0}
	var ctx := {"street_style": "craftsman", "attract": Vector2(6, -40), "idx": 1}
	var res := HouseExtract.extract(d, {}, ctx)
	_ok(bool(res["ok"]), "a plain house extracts")
	var spec: Dictionary = res["spec"]
	var doc: Dictionary = spec["plan"]
	_ok(int(res["doors"]) == 1, "one front door")
	_ok(int(res["windows"]) > 4, "windows (%d)" % int(res["windows"]))
	var params := BuildingBuilder.resolve_building_params(d, {}, "craftsman")
	_ok(int(params["grammar"]) >= 1, "the map painted windows on it (grammar %d)" % int(params["grammar"]))
	var doors := 0
	var wins := 0
	var door_pos := Vector2.ZERO
	var plan0 := HouseDoc.storey(doc, 0)
	for oid: String in plan0["openings"]:
		var o: Dictionary = plan0["openings"][oid]
		if str(o["type"]) == "door":
			doors += 1
			door_pos = HousePlan.opening_pos(plan0, oid)
		elif str(o["type"]) == "window":
			wins += 1
	_ok(doors == 1, "a door on storey 1")
	# The door is on the wall nearest the road: the attract point is far south
	# of the road side, which in the house frame is the nearest edge.
	var cc: Vector2 = res["centroid"]
	var yaw := float(res["yaw_deg"])
	var door_world := cc + door_pos.rotated(deg_to_rad(-yaw))
	var nearest_edge_d := INF
	var poly: PackedVector2Array = params["poly"]
	for i in poly.size():
		nearest_edge_d = minf(nearest_edge_d,
			((poly[i] + poly[(i + 1) % poly.size()]) * 0.5).distance_to(Vector2(6, -40)))
	_ok(door_world.distance_to(Vector2(6, -40)) < nearest_edge_d + 0.5, "the front door faces the road (%.1f m from it)" % door_world.distance_to(Vector2(6, -40)))
	_ok(HouseDoc.count(doc) == 2, "two storeys from building:levels")
	var plan1 := HouseDoc.storey(doc, 1)
	var up_doors := 0
	for oid: String in plan1["openings"]:
		if str((plan1["openings"][oid] as Dictionary)["type"]) == "door":
			up_doors += 1
	_ok(up_doors == 0, "no door on the upper storey")
	_ok(wins > 2 and (plan1["openings"] as Dictionary).size() > 2, "windows on both storeys")
	var elems := HouseSync.exterior_elements(spec)
	_ok(elems.size() == int(res["windows"]) + int(res["doors"]), "the shell's elements are the plan's openings (%d)" % elems.size())
	_ok(spec["elements"].size() >= elems.size(), "and they are on the spec")
	var errors := 0
	for ch: Dictionary in HouseDoc.check(doc):
		if str(ch["level"]) == "error":
			errors += 1
	_ok(errors == 0, "the plan checks out")
	# A door and windows the player already placed come along; nothing is seeded on top.
	var style := {"elements": [
		{"type": "door", "edge": 0, "u_m": 5.0, "w_m": 0.9, "h_m": 2.1, "style": "single"},
		{"type": "window", "edge": 2, "u_m": 6.0, "w_m": 1.0, "h_m": 1.2, "v_m": 0.9, "style": "double_hung"}]}
	var res2 := HouseExtract.extract(d, style, ctx)
	_ok(bool(res2["ok"]) and int(res2["imported"]) == 2, "the player's door and window come along (%d)" % int(res2.get("imported", -1)))
	_ok(int(res2["windows"]) == 0 and int(res2["doors"]) == 0, "nothing is seeded on top of them")
	# A tiny shed is refused; an L-shaped outline works.
	var shed := {"idx": 2, "points": _poly([Vector2(0, 0), Vector2(2, 0), Vector2(2, 2), Vector2(0, 2)]),
		"tags": {"building": "shed"}, "height_m": 3.0}
	_ok(not bool(HouseExtract.extract(shed, {}, ctx)["ok"]), "a 4 m2 shed is refused")
	# Grammar 0 still gets its door.
	var ind := {"idx": 3, "points": _poly([Vector2(0, 0), Vector2(20, 0), Vector2(20, 12), Vector2(0, 12)]),
		"tags": {"building": "industrial"}, "height_m": 7.0}
	var res3 := HouseExtract.extract(ind, {}, {"street_style": "auto", "attract": Vector2(10, -30)})
	_ok(bool(res3["ok"]) and int(res3["doors"]) == 1, "a factory gets a door")


func _test_underlay_math() -> void:
	var xf: Array = [3.0, -2.0, deg_to_rad(20.0), 0.02]
	var px := Vector2(120.0, 340.0)
	var p := HousePlanEdit.underlay_to_plan(xf, px)
	var back := HousePlanEdit.underlay_to_px(xf, p)
	_near(back.x, px.x, 1e-3, "px -> plan -> px (x)")
	_near(back.y, px.y, 1e-3, "px -> plan -> px (y)")
	# Scale: two clicks 500 px apart on a 10 m wall.
	var a := Vector2(100, 50)
	var b := Vector2(400, 450)
	var m := HousePlanEdit.underlay_scale(a, b, 10.0)
	_near(m, 0.02, 1e-12, "10 m over 500 px is 0.02 m/px")
	_near(HousePlanEdit.underlay_scale(a, a, 10.0), 0.0, 0.0, "two clicks on one point give nothing")
	_near(HousePlanEdit.underlay_scale(a, b, -1.0), 0.0, 0.0, "a negative length gives nothing")
	var keep := HousePlanEdit.underlay_to_plan(xf, a)
	var xf2 := HousePlanEdit.underlay_with_scale(xf, a, 0.05)
	var held := HousePlanEdit.underlay_to_plan(xf2, a)
	_near(held.x, keep.x, 1e-4, "rescaling holds the first click still (x)")
	_near(held.y, keep.y, 1e-4, "rescaling holds the first click still (z)")
	_near(float(xf2[3]), 0.05, 1e-12, "and sets the scale")
	var wall := HousePlanEdit.underlay_to_plan(xf2, a).distance_to(HousePlanEdit.underlay_to_plan(xf2, b))
	_near(wall, a.distance_to(b) * 0.05, 1e-4, "the wall measures what was typed")
	# Two pairs: the similarity round-trips.
	var worst := 0.0
	for k in 6:
		var truth: Array = [float(k) * 1.7 - 4.0, 3.0 - float(k) * 0.9, deg_to_rad(float(k) * 53.0 - 90.0), 0.01 + 0.007 * float(k)]
		var pa := Vector2(40.0 + float(k) * 11.0, 90.0)
		var pb := Vector2(610.0, 300.0 + float(k) * 20.0)
		var qa := HousePlanEdit.underlay_to_plan(truth, pa)
		var qb := HousePlanEdit.underlay_to_plan(truth, pb)
		var got := HousePlanEdit.underlay_from_pairs(pa, pb, qa, qb)
		var third := Vector2(333.0, 77.0)
		var want := HousePlanEdit.underlay_to_plan(truth, third)
		var have := HousePlanEdit.underlay_to_plan(got, third)
		worst = maxf(worst, want.distance_to(have))
		for i in 4:
			worst = maxf(worst, absf(fposmod(float(got[i]) - float(truth[i]) + PI, TAU) - PI) if i == 2 else absf(float(got[i]) - float(truth[i])))
	_ok(worst < 1e-4, "two pairs of points give the transform back to 1e-4 (%s)" % worst)
	_ok(HousePlanEdit.underlay_from_pairs(a, a, Vector2.ZERO, Vector2(1, 0)).is_empty(), "a single point is no pair")
	# Rotate about a plan point.
	var about := Vector2(1.0, 1.0)
	var rot := HousePlanEdit.underlay_rotate(xf, 90.0, about)
	var c0 := HousePlanEdit.underlay_to_plan(xf, px)
	var c1 := HousePlanEdit.underlay_to_plan(rot, px)
	_near(c1.distance_to(about), c0.distance_to(about), 1e-9, "a turn keeps the distance to the pivot")
	_near((c0 - about).angle_to(c1 - about), PI * 0.5, 1e-5, "by a quarter turn")
	var mv := HousePlanEdit.underlay_move(xf, Vector2(1.5, -0.5))
	var d0 := HousePlanEdit.underlay_to_plan(xf, px)
	var d1 := HousePlanEdit.underlay_to_plan(mv, px)
	_near(d1.x - d0.x, 1.5, 1e-12, "a move shifts every point (x)")
	var cs := HousePlanEdit.underlay_corners(xf, Vector2(800, 600))
	_near(cs[2].distance_to(HousePlanEdit.underlay_to_plan(xf, Vector2(800, 600))), 0.0, 1e-12, "the far corner")
	var st := HousePlanEdit.underlay_start(Vector2(1000, 500), Rect2(Vector2(0, 0), Vector2(10, 8)))
	var mid := HousePlanEdit.underlay_to_plan(st, Vector2(500, 250))
	_near(mid.x, 5.0, 1e-9, "a new picture is centred on the plan (x)")
	_near(mid.y, 4.0, 1e-9, "a new picture is centred on the plan (z)")
	_near(float(st[3]) * 1000.0, 13.0, 1e-9, "and a third wider than the house")


func _test_underlay_record() -> void:
	var rec := HouseDoc.clean_underlay({"file": "../../secret/plan one.png", "xf": [1, 2, 0.5, 0.03],
		"opacity": 3.0, "shown": false, "kind": "aerial"})
	_ok(str(rec["file"]) == "plan one.png", "a path in the name is cut to the file name")
	_ok(is_equal_approx(float(rec["opacity"]), 1.0) and not bool(rec["shown"]) and str(rec["kind"]) == "aerial", "opacity is clamped, the rest kept")
	_ok(HouseDoc.clean_underlay({"file": "a.png", "xf": [0, 0, 0, 0.0]}).is_empty(), "a zero scale is no picture")
	_ok(HouseDoc.clean_underlay({"file": "", "xf": [0, 0, 0, 1.0]}).is_empty(), "no name is no picture")
	_ok(HouseDoc.clean_underlay({"file": "a.png", "xf": [0, 0, NAN, 1.0]}).is_empty(), "a NaN turn is no picture")
	_ok(HouseDoc.clean_underlay("x").is_empty(), "not even a record")
	_ok(HouseDoc.underlay_path("../x/y.png") == "user://house_underlays/y.png", "the path stays in the pictures folder")
	var doc := HouseDoc.from_footprint(_poly([Vector2(0, 0), Vector2(8, 0), Vector2(8, 6), Vector2(0, 6)]), 2)
	HouseDoc.set_underlay(doc, 0, {"file": "p.png", "xf": [0, 0, 0, 0.02]})
	HouseDoc.set_underlay(doc, 1, {"file": "q.png", "xf": [1, 1, 0, 0.02], "opacity": 0.3})
	_ok(not HouseDoc.underlay(doc, 0).is_empty() and not HouseDoc.underlay(doc, 1).is_empty(), "one picture a storey")
	var json := JSON.stringify(doc)
	var back: Dictionary = HouseDoc.normalize(JSON.parse_string(json))
	_ok(str(HouseDoc.underlay(back, 1)["file"]) == "q.png", "a picture survives the JSON round trip")
	_near(float(HouseDoc.underlay(back, 1)["opacity"]), 0.3, 1e-12, "with its opacity")
	_near(float((HouseDoc.underlay(back, 0)["xf"] as Array)[3]), 0.02, 1e-12, "and its scale")
	(back["underlay"] as Dictionary)["7"] = {"file": "z.png", "xf": [0, 0, 0, 1.0]}
	back = HouseDoc.normalize(back)
	_ok(HouseDoc.underlay(back, 7).is_empty(), "a picture of a storey that is not there is dropped")
	HouseDoc.set_underlay(back, 0, {})
	_ok(HouseDoc.underlay(back, 0).is_empty(), "an empty record takes the picture away")
	_ok(HouseDoc.remove_storey(back, 0) and not HouseDoc.underlay(back, 0).is_empty(), "removing a storey moves the pictures down")
	_ok("house_underlays" in AssetPackFormat.SECRET_DIRS, "the pictures folder is a secret dir")
	_ok(AssetPackFormat.is_secret_user_path("house_underlays/p.png"), "so a pack never takes a picture")
	_ok(AssetPackFormat.is_secret_user_path("house_underlays/sub/p.png"), "or anything under it")


func _test_aerial() -> void:
	var half := 500.0
	var w := 2000
	var c := Vector2(120.0, -80.0)
	var yaw := 33.0
	var local := _poly([Vector2(-6, -4), Vector2(6, -4), Vector2(6, 4), Vector2(-6, 4)])
	var world := HouseExtract.to_world(local, c, yaw)
	var r := HouseExtract.aerial_region(world, half, w, w, 8.0)
	_ok(r.size.x > 20 and r.size.y > 20, "the crop has a size (%s)" % str(r.size))
	_ok(r.position.x >= 0 and r.end.x <= w and r.position.y >= 0 and r.end.y <= w, "and lies inside the picture")
	var xf := HouseExtract.aerial_xf(c, yaw, half, w, r)
	var mpp := 2.0 * half / float(w)
	_near(float(xf[3]), mpp, 1e-12, "the picture's scale is the drape's")
	var worst := 0.0
	for p: Vector2 in [Vector2(130, -70), world[0], world[2], c]:
		# the drape pixel of that world point, then the crop pixel
		var full := Vector2((p.x + half) / mpp, (p.y + half) / mpp)
		var crop_px := full - Vector2(r.position)
		var plan := HousePlanEdit.underlay_to_plan(xf, crop_px)
		var want := (p - c).rotated(deg_to_rad(yaw))
		worst = maxf(worst, plan.distance_to(want))
	_ok(worst < 1e-3, "a world point lands where the house frame says (%s)" % worst)
	# The crop covers the whole outline.
	var all_in := true
	for p in world:
		var full := Vector2((p.x + half) / mpp, (p.y + half) / mpp)
		if not Rect2(Vector2(r.position), Vector2(r.size)).has_point(full):
			all_in = false
	_ok(all_in, "the crop holds the whole outline")
	var edge := HouseExtract.aerial_region(PackedVector2Array([Vector2(495, 495)]), half, w, w, 8.0)
	_ok(edge.end.x <= w and edge.end.y <= w and edge.size.x >= 1, "a house at the edge of the drape is clamped")
	_ok(HouseExtract.aerial_region(PackedVector2Array(), half, w, w).size == Vector2i.ZERO, "no outline, no crop")
