extends SceneTree

## Vining crops (offline): every crop on every structure it may grow on
## builds, stays within a triangle budget and is deterministic; the season
## (annuals by age, perennials by the calendar, the south half a year on);
## fruit hangs under a tunnel's roof; twining goes the crop's own way; the
## structure and the vines stand on the ground; the packed kit.
##   Godot --headless --path . --script vegetation/vines/vine_selftest.gd

const EXPECTED_CHECKS := 506

var _n := 0
var _fail := 0


func _ok(cond: bool, what: String) -> void:
	_n += 1
	if not cond:
		_fail += 1
		print("FAIL: ", what)


func _initialize() -> void:
	_test_data()
	_test_season()
	_test_builds()
	_test_tunnel_hangs()
	_test_twist()
	_test_packing()
	_test_far_mesh()
	_test_harvest()
	_test_climb()
	_test_designer_data()
	_ok(_n + 1 == EXPECTED_CHECKS, "check count %d (expected %d)" % [_n + 1, EXPECTED_CHECKS])
	print("vine_selftest: %d checks, %d failed" % [_n, _fail])
	print("vine_selftest: %s" % ("PASS" if _fail == 0 else "FAIL"))
	quit(1 if _fail > 0 else 0)


func _test_data() -> void:
	_ok(VineCrops.ids().size() >= 11, "at least 11 vining crops")
	for id in VineCrops.ids():
		var c := VineCrops.info(id)
		_ok(str(c["habit"]) in ["twine", "tendril", "sprawl"], "%s habit known" % id)
		_ok((c["forms"] as Array).has(c["default_form"]), "%s default form among its forms" % id)
		for f in c["forms"]:
			_ok(TrellisForms.FORMS.has(f), "%s form %s exists" % [id, f])
		_ok(float(c["ripe_at"]) > float(c["fruit_from"]), "%s ripens after it sets" % id)
		_ok(float(c["pick_at"]) >= float(c["ripe_at"]), "%s picked after it ripens" % id)


func _test_season() -> void:
	# Annual: by age in its cycle; -1 before planting.
	_ok(VineCrops.season_f("cucumber", -1.0, 180.0, 45.0) < 0.0, "not planted yet = -1")
	var cyc := float(VineCrops.info("cucumber")["cycle_days"])
	_ok(absf(VineCrops.season_f("cucumber", cyc * 0.5, 180.0, 45.0) - 0.5) < 1e-4, "annual half way")
	# Perennial: the calendar; dormant in winter.
	_ok(VineCrops.season_f("grape", 400.0, 15.0, 45.0) > 1.0, "a grapevine is dormant in January (north)")
	var jul := VineCrops.season_f("grape", 400.0, 196.0, 45.0)
	_ok(jul > 0.2 and jul < 0.8, "a grapevine is growing in July (north)")
	var jan_s := VineCrops.season_f("grape", 400.0, 15.0, -35.0)
	_ok(jan_s > 0.2 and jan_s < 1.0, "a grapevine is growing in January (south)")
	_ok(VineCrops.season_f("grape", 400.0, 196.0, -35.0) > 1.0, "and dormant in July (south)")


func _test_builds() -> void:
	for id in VineCrops.ids():
		for f in (VineCrops.info(id)["forms"] as Array):
			var spec := {"crop": id, "form": f, "seed": 7}
			var g := VineGrower.build(spec)
			var st: Dictionary = g["stats"]
			_ok(int(st["plants"]) > 0, "%s on %s has plants" % [id, f])
			_ok(int(st["leaves"]) > 20, "%s on %s has leaves" % [id, f])
			_ok(int(st["tris"]) < 200000, "%s on %s under 200k triangles (%d)" % [id, f, st["tris"]])
			var mesh: ArrayMesh = g["mesh"]
			_ok(mesh.get_surface_count() == 1, "%s on %s one vine surface" % [id, f])
			var arr := mesh.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var cus: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0]
			_ok(cus.size() == v.size() * 4, "%s on %s pivot per vertex" % [id, f])
			var low := INF
			for p in v:
				low = minf(low, p.y)
			_ok(low > -0.15, "%s on %s nothing deep under the ground (%.2f)" % [id, f, low])
			var g2 := VineGrower.build(spec)
			_ok(int((g2["stats"] as Dictionary)["tris"]) == int(st["tris"]), "%s on %s deterministic" % [id, f])


## A gourd tunnel's fruit hangs inside under its roof, below the arch.
func _test_tunnel_hangs() -> void:
	var g := VineGrower.build({"crop": "bottle_gourd", "form": "tunnel", "seed": 3})
	var st: Dictionary = g["stats"]
	_ok(int(st["fruits"]) >= 6, "a gourd tunnel bears gourds")
	var mesh: ArrayMesh = g["mesh"]
	var arr := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var r := TrellisForms.resolve({"crop": "bottle_gourd", "form": "tunnel"})
	var H := float(r["height_m"])
	var W := float(r["width_m"])
	var inside := 0
	var fruit_v := 0
	for i in v.size():
		if absf(uv[i].x - 1.0) < 0.1:
			fruit_v += 1
			if absf(v[i].z) < 0.5 * W and v[i].y < H and v[i].y > 0.3:
				inside += 1
	_ok(fruit_v > 0, "gourd vertices tagged fruit")
	_ok(float(inside) / maxf(1.0, float(fruit_v)) > 0.6,
		"most gourd vertices hang inside the tunnel (%d of %d)" % [inside, fruit_v])


## Hops twine clockwise seen from above (Darwin 1875): along a string the
## stem's angle round the string rises (TrellisForms' helix convention).
func _test_twist() -> void:
	var p := VineGrower.plan({"crop": "hops", "form": "hop_yard", "seed": 3})
	var found := false
	for pl in p["plants"]:
		for pa in (pl as Dictionary)["paths"]:
			var pd: Dictionary = pa
			if str(pd.get("kind", "")) != "bine":
				continue
			var pts: PackedVector3Array = pd["pts"]
			if pts.size() < 40:
				continue
			# Unwrapped turn about the path's own centre line.
			var nn := mini(pts.size(), 30)
			var c := Vector3.ZERO
			for k0 in nn:
				c += pts[k0]
			c /= float(nn)
			var turn := 0.0
			var prev := atan2(pts[0].z - c.z, pts[0].x - c.x)
			for k in range(1, nn):
				var a := atan2(pts[k].z - c.z, pts[k].x - c.x)
				turn += wrapf(a - prev, -PI, PI)
				prev = a
			_ok(absf(turn) > PI, "a hop bine turns round its string (%.2f rad)" % turn)
			_ok(signf(turn) == signf(float(VineCrops.info("hops")["twist"])),
				"it turns the crop's own way (helix convention)")
			found = true
			break
		if found:
			break
	_ok(found, "a hop bine was found")


## The far mesh is the same vines, lighter: fewer triangles, the same height,
## stems in the same place.
func _test_far_mesh() -> void:
	for id in ["bottle_gourd", "hops", "pea", "grape"]:
		var spec := {"crop": id, "seed": 5}
		var near := VineGrower.build(spec)
		var far := VineGrower.build(spec, VineTrellis.FAR_DETAIL)
		var nt := int((near["stats"] as Dictionary)["tris"])
		var ft := int((far["stats"] as Dictionary)["tris"])
		_ok(ft > 0 and ft < int(nt * 0.65), "%s far mesh %d of %d triangles" % [id, ft, nt])
		var na: AABB = (near["mesh"] as ArrayMesh).get_aabb()
		var fa: AABB = (far["mesh"] as ArrayMesh).get_aabb()
		_ok(absf(na.end.y - fa.end.y) < 0.35, "%s far mesh as tall (%.2f vs %.2f)" % [id, fa.end.y, na.end.y])


## The harvest: the vines on a trellis times the per-vine yield, picked over
## the window; one season's picking adds up to the yield.
func _test_harvest() -> void:
	for id in VineCrops.ids():
		var spec := {"crop": id, "seed": 2}
		var n := VineGrower.vine_count(spec)
		var y := VineGrower.season_yield_kg(spec)
		_ok(n > 0 and absf(y - n * VineCrops.yield_kg_per_vine(id)) < 1e-6, "%s %d vines, %.2f kg" % [id, n, y])
		var w := VineCrops.harvest_window(id)
		_ok(w.x > 0.0 and w.y <= 1.0 and w.y > w.x, "%s window %.2f-%.2f" % [id, w.x, w.y])
		# Step one season an hour at a time (annuals from planting; perennials
		# by the calendar from bud break, northern site).
		var hours := VineCrops.season_hours(id)
		var info := VineCrops.info(id)
		var total := 0.0
		var outside := 0.0
		var steps := int(hours)
		for h in steps:
			var t := float(h) + 0.5
			var f := t / hours
			var rate := 0.0
			if VineCrops.is_perennial(id):
				var doy := float(info["bud_doy"]) + t / 24.0
				rate = VineCrops.harvest_kg_h(id, 10.0, 400.0, doy, 45.0)
			else:
				rate = VineCrops.harvest_kg_h(id, 10.0, t / 24.0, 100.0, 45.0)
			total += rate
			if f < w.x - 0.01 or f > w.y + 0.01:
				outside += rate
		_ok(absf(total - 10.0) < 0.15, "%s one season picks %.2f of 10 kg" % [id, total])
		_ok(outside == 0.0, "%s nothing picked outside its window" % id)
	_ok(VineCrops.harvest_kg_h("grape", 10.0, 400.0, 20.0, 45.0) == 0.0, "no grapes in January")
	_ok(VineCrops.harvest_kg_h("grape", 10.0, 400.0, float(VineCrops.info("grape")["bud_doy"]) + 0.65 * 205.0 + 182.5, -35.0) > 0.0,
		"southern grapes picked half a year on")


func _test_climb() -> void:
	# Up a face at z = 0 and back over its top: nothing behind the face below
	# the top, nothing higher than the top by more than a leaf.
	var s := {"crop": "grape", "form": "climb", "length_m": 3.0, "height_m": 2.2, "width_m": 1.0, "seed": 2}
	var r := TrellisForms.resolve(s)
	_ok(str(r["form"]) == "climb", "grape takes the climb form")
	_ok(TrellisForms.resolve({"crop": "pumpkin", "form": "climb"})["form"] == "ground", "a pumpkin does not climb")
	var g := VineGrower.build(s)
	var a: Array = (g["mesh"] as ArrayMesh).surface_get_arrays(0)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	var behind := 0
	var top := -INF
	for i in v.size():
		if int(round(uv[i].x)) != 2 and int(round(uv[i].x)) != 4:
			continue
		top = maxf(top, v[i].y)
		if v[i].z < -0.12 and v[i].y < 2.0:
			behind += 1
	_ok(behind == 0, "no stem behind the face below the top (%d)" % behind)
	_ok(top > 2.0 and top < 2.6, "stems reach the top and no higher (%.2f m)" % top)
	_ok(VineGrower.vine_count(s) >= 2, "a 3 m face carries vines (%d)" % VineGrower.vine_count(s))
	var flat := TrellisForms.resolve({"crop": "grape", "form": "climb", "width_m": 0.0})
	_ok(float(flat["width_m"]) == 0.0, "a face with nothing to grow over takes width 0")
	_ok(TrellisForms.members(flat).is_empty(), "climb brings no structure of its own")


func _test_designer_data() -> void:
	# The graph preset for any crop + form: the crop's plant preset, its bed.
	var p := VineTrellis.graph_preset({"crop": "pole_bean", "form": "teepee"})
	var sp: Dictionary = p.get("specs", {})
	_ok(str(sp.get("vine_crop", "")) == "pole_bean", "graph preset carries the crop")
	_ok(str(sp.get("model_id", "")) == VineTrellis.MODEL_ID, "graph preset places a trellis")
	_ok(str((sp.get("trellis_spec", {}) as Dictionary).get("form", "")) == "teepee", "graph preset keeps the form")
	_ok(str(p.get("type", "")) == "plant", "a trellis is a plant node")
	var p2 := VineTrellis.graph_preset({"crop": "grape", "form": "climb", "length_m": 4.0})
	var sp2: Dictionary = p2["specs"]
	_ok(str(p2.get("label", "")).contains("Grape"), "a non-preset form is named for its crop (%s)" % str(p2.get("label", "")))
	_ok(absf(float(sp2["area_m2"]) - 1.6) < 0.05, "a climb's bed is its length × 0.4 m (%.2f)" % float(sp2["area_m2"]))
	# The library, on a temp path.
	var path := "user://_vinelab_selftest_library.json"
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	VineTrellis.save_to_library("t1", "Test", {"crop": "kiwi", "form": "pergola", "plant_abs_h": 5.0}, path)
	VineTrellis.save_to_library("t1", "Test again", {"crop": "kiwi", "form": "tunnel"}, path)
	var lib := VineTrellis.load_library(path)
	_ok(lib.size() == 1 and str((lib[0] as Dictionary)["name"]) == "Test again", "saving an id twice keeps one")
	_ok(not ((lib[0] as Dictionary)["spec"] as Dictionary).has("plant_abs_h"), "a saved design has no planting hour")
	VineTrellis.forget("t1", path)
	_ok(VineTrellis.load_library(path).is_empty(), "forget removes it")
	DirAccess.remove_absolute(path)
	# One library: the designer stands for the vine presets.
	var b := DesignerRegistry.builtins("vinelab")
	_ok(b.size() == 9, "every vine plant preset is a design (%d)" % b.size())
	_ok(DesignerRegistry.for_record({"model_id": VineTrellis.MODEL_ID, "trellis_spec": {"crop": "hops"}}) == "vinelab",
		"a placed trellis opens the vining-crops designer")
	var gp := DesignerRegistry.graph_preset("vinelab", b[0] as Dictionary)
	_ok(str((gp.get("specs", {}) as Dictionary).get("model_id", "")) == VineTrellis.MODEL_ID, "the registry's preset places a trellis")


func _test_packing() -> void:
	for f in ["tunnel", "hop_yard", "ground"]:
		var crop := "bottle_gourd" if f == "tunnel" else ("hops" if f == "hop_yard" else "pumpkin")
		var ps := VineTrellis.packed_spec({"crop": crop, "form": f})
		_ok(float(ps["mass_kg"]) > 0.0 and float(ps["w_m"]) > 0.0, "%s packs to a kit" % f)
	_ok(PackedSpec.for_model(VineTrellis.MODEL_ID).has("w_m"), "vine_trellis has a packing fallback")
	var node := VineTrellis.build_node({"crop": "grape", "form": "vineyard"})
	_ok(node.get_node_or_null("Vines") != null and node.get_node_or_null("Mesh") != null, "a trellis node has its structure and vines")
	_ok((node.get_node("Vines") as Node).has_meta("skip_prop_collision"), "the vines do not collide")
	node.set_fixed_f(0.6)
	_ok(absf(node.season_f() - 0.6) < 1e-4, "season can be held for a look")
	node.free()
