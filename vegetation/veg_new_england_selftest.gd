extends SceneTree

## Shrubs, hedges, the New England trees and the forest floor (offline):
##   Godot --headless --path . --script vegetation/veg_new_england_selftest.gd
## Run --import first.

const EXPECTED_CHECKS := 298

var _checks := 0
var _fails := 0


func _check(what: String, ok: bool) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("FAIL ", what)


func _initialize() -> void:
	_test_species()
	_test_own_size()
	_test_shrubs()
	_test_hedges()
	_test_colours()
	_test_early()
	_test_floor()
	_test_rocks()
	_test_mixes()
	_test_dome_and_pictures()
	if EXPECTED_CHECKS > 0 and _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL ran %d checks, expected %d" % [_checks, EXPECTED_CHECKS])
	print("VEG NEW ENGLAND SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAILED", _checks])
	quit(0 if _fails == 0 else 1)


func _tris(m: Mesh) -> int:
	var n := 0
	for k in m.get_surface_count():
		var a := m.surface_get_arrays(k)
		var idx: Variant = a[Mesh.ARRAY_INDEX]
		n += ((idx as PackedInt32Array).size() if idx != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()) / 3
	return n


const TREES := ["red_oak", "black_oak", "white_oak", "red_maple", "sugar_maple", "norway_maple",
	"black_birch", "yellow_birch", "hickory", "white_ash", "black_cherry", "black_locust",
	"horse_chestnut", "elm", "basswood", "tupelo", "sassafras", "white_pine", "eastern_hemlock",
	"pitch_pine", "red_cedar", "norway_spruce"]


func _test_species() -> void:
	var s := VegetationStyleConfig.defaults()
	for id: String in TREES:
		var spec: Dictionary = VegetationCardFactory.SPECS.get(id, {})
		_check("%s has a spec and a label" % id, not spec.is_empty() and VegSpeciesCatalog.label_for(id) != id)
		var m := VegetationCardFactory.mesh_for_species(id, s)
		var b := m.get_aabb()
		_check("%s is as tall as it says (%.1f)" % [id, b.size.y], absf(b.size.y - float(spec["height_m"])) < 0.3)
		_check("%s stands on the ground" % id, b.position.y > -0.05 and b.position.y < 0.3)
		_check("%s is affordable (%d tris)" % [id, _tris(m)], _tris(m) < 9000)
		_check("%s can be painted" % id, VegSpeciesCatalog.is_paintable(id))


## Tuning saved for a whole family (here: the kind made for the old card shrubs)
## leaves these plants at their real size; their own tuning still counts.
func _test_own_size() -> void:
	_check("a beech hedge is brown in January", VegSpeciesCatalog.early_autumn("hedge_beech", 20.0, 0.0, 1.0) > 0.8)
	_check("and green in June", VegSpeciesCatalog.early_autumn("hedge_beech", 170.0, 0.0, 1.0) < 0.05)
	var s := VegetationStyleConfig.defaults()
	var tuned := {"shrub_bulk_scale": 3.55, "shrub_card_h": 2.4, "shrub_card_w": 3.25,
		"shrub_vertical_offset_m": -5.05, "deciduous_trunk_diameter_cm": 136.0,
		"deciduous_height_m": 28.0, "pine_trunk_diameter_cm": 214.0, "pine_fur_cells": 6.0}
	for k: String in tuned:
		s[k] = tuned[k]
	s[VegStyleStore.KEY_USER_FAMILY] = tuned.keys()
	for id: String in ["viburnum", "blackberry", "hedge_yew", "red_oak", "white_pine"]:
		var a := VegetationCardFactory.mesh_for_species(id, VegetationStyleConfig.defaults()).get_aabb()
		var r := VegSpeciesCatalog.settings_with_variant(id, s, VegetationCardFactory.SPECS)
		var b := VegetationCardFactory.mesh_for_species(id, r).get_aabb()
		_check("%s keeps its own size (%.2f, %.2f)" % [id, a.size.y, b.size.y], absf(a.size.y - b.size.y) < 0.02 and absf(a.size.x - b.size.x) < 0.02)
		_check("%s is not scaled or sunk" % id, VegetationCardFactory.species_bulk_scale(id, r) == 1.0
			and VegetationLayer.vertical_offset_for(id, r) == 0.0)
		_check("%s resolves twice to the same" % id,
			str(VegSpeciesCatalog.settings_with_variant(id, r, VegetationCardFactory.SPECS)) == str(r))
	var plain := VegSpeciesCatalog.settings_with_variant("shrub", s, VegetationCardFactory.SPECS)
	_check("the plain shrub drops the old cards' scale", VegetationCardFactory.species_bulk_scale("shrub", plain) == 1.0
		and VegetationLayer.vertical_offset_for("shrub", plain) == 0.0)
	_check("an older species still follows its family", float(VegSpeciesCatalog.settings_with_variant("maple", s,
		VegetationCardFactory.SPECS)["deciduous_trunk_diameter_cm"]) > 100.0)
	s[VegStyleStore.KEY_SPECIES_OVERRIDES] = {"red_oak": {"height_m": 12.0}}
	_check("its own tuning still counts", absf(VegetationCardFactory.mesh_for_species("red_oak", s).get_aabb().size.y - 12.0) < 0.3)


func _test_shrubs() -> void:
	var s := VegetationStyleConfig.defaults()
	var ids: Array = VegSpeciesCatalog.SHRUB_IDS.duplicate()
	ids.append_array(["shrub", "blackberry", "salal", "lowbush_blueberry"])
	for id: String in ids:
		var near := VegetationCardFactory.shrub_mesh(id, s, 1.0)
		var far := VegetationCardFactory.shrub_mesh(id, s, 0.2)
		var b := near.get_aabb()
		_check("%s: near mesh is detailed (%d tris)" % [id, _tris(near)], _tris(near) > 400 and _tris(near) < 8000)
		_check("%s: far mesh is cheaper (%d)" % [id, _tris(far)], _tris(far) < _tris(near))
		_check("%s: nothing under the ground" % id, b.position.y > -0.06)
		_check("%s: far keeps the size" % id, absf(far.get_aabb().size.y - b.size.y) < b.size.y * 0.35)
	var tall := s.duplicate(true)
	tall["shrub_bulk_scale"] = 1.0
	var a := VegetationCardFactory.shrub_mesh("lilac", s, 1.0).get_aabb().size.y
	_check("the same shrub twice is the same", is_equal_approx(a,
		VegetationCardFactory.shrub_mesh("lilac", tall, 1.0).get_aabb().size.y))


func _test_hedges() -> void:
	var L := VegShrubBuilder.HEDGE_SECTION_M
	var line := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 6)])
	var secs := VegHedge.sections(line, false)
	_check("a hedge's length", absf(VegHedge.length_m(line, false) - 16.0) < 0.01)
	_check("enough sections (%d)" % secs.size(), absf(float(secs.size()) - 16.0 / L) <= 2.0)
	var covered := 0.0
	var off := 0.0
	for d: Dictionary in secs:
		covered += float(d["sx"]) * L
		var q := Vector2(float(d["x"]), float(d["z"]))
		off = maxf(off, minf(q.distance_to(Geometry2D.get_closest_point_to_segment(q, line[0], line[1])),
			q.distance_to(Geometry2D.get_closest_point_to_segment(q, line[1], line[2]))))
	_check("sections cover the line (%.2f m)" % covered, covered > 15.5 and covered < 18.5)
	_check("on the line", off < 0.05)
	_check("too short is nothing", VegHedge.sections(PackedVector2Array([Vector2.ZERO]), false).is_empty())
	var ring := PackedVector2Array([Vector2(0, 0), Vector2(8, 0), Vector2(8, 8), Vector2(0, 8)])
	_check("round a ring is longer", VegHedge.sections(ring, true).size() > VegHedge.sections(ring, false).size())
	var s := VegetationStyleConfig.defaults()
	for id: String in VegSpeciesCatalog.HEDGE_IDS:
		var m := VegetationCardFactory.shrub_mesh(id, s, 1.0)
		var b := m.get_aabb()
		_check("%s fills its section (%.2f m)" % [id, b.size.x], b.size.x > L * 0.9)
		_check("%s stands on the ground" % id, b.position.y > -0.06 and b.position.y < 0.2)
		_check("%s is a shrub" % id, VegSpeciesCatalog.mesh_family(id) == "shrub" and VegSpeciesCatalog.is_hedge(id))


## Every broadleaf used to wear the generic leaf green and autumn colours.
func _test_colours() -> void:
	var s := VegetationStyleConfig.defaults()
	var warm := {}
	for id: String in ["red_oak", "red_maple", "sugar_maple", "horse_chestnut", "maple"]:
		var m := VegetationCardFactory.mesh_for_species(id, s)
		var mat := m.surface_get_material(m.get_surface_count() - 1) as ShaderMaterial
		warm[id] = mat.get_shader_parameter("autumn_warm")
		var want: Color = (VegetationCardFactory.SPECS[id]["autumn"][0] as Color).srgb_to_linear()
		_check("%s turns its own colour" % id, (warm[id] as Vector3).distance_to(Vector3(want.r, want.g, want.b)) < 0.001)
	_check("a red maple is redder than a bigleaf maple", (warm["red_maple"] as Vector3).y < (warm["maple"] as Vector3).y * 0.5)


func _test_early() -> void:
	_check("horse chestnuts are brown in September", VegSpeciesCatalog.early_autumn("horse_chestnut", 250.0, 0.0) > 0.85)
	_check("and green in June", VegSpeciesCatalog.early_autumn("horse_chestnut", 170.0, 0.0) == 0.0)
	_check("oaks wait", VegSpeciesCatalog.early_autumn("red_oak", 250.0, 0.1) == 0.1)
	_check("never less than the wood", VegSpeciesCatalog.early_autumn("red_maple", 258.0, 0.9) == 0.9)
	_check("not in the tropics", VegSpeciesCatalog.early_autumn("horse_chestnut", 260.0, 0.0, 0.0) == 0.0)


func _test_floor() -> void:
	_check("off by default", VegForestFloor.strength({}) == 0.0)
	_check("no trees, no litter", VegForestFloor.build([{"lilac": [{"x": 0.0, "z": 0.0}]}]).is_empty())
	var f := VegForestFloor.build([{"red_oak": [{"x": 0.0, "z": 0.0, "scale": 1.0}],
		"white_pine": [{"x": 40.0, "z": 0.0, "scale": 1.0}]}])
	var img := (f["tex"] as Texture2D).get_image()
	var r: Vector4 = f["rect"]
	var at := func(x: float, z: float) -> Color:
		return img.get_pixel(clampi(int((x - r.x) / r.z * img.get_width()), 0, img.get_width() - 1),
			clampi(int((z - r.y) / r.z * img.get_height()), 0, img.get_height() - 1))
	_check("leaves under the oak", (at.call(0.0, 0.0) as Color).r > 0.6 and (at.call(0.0, 0.0) as Color).g < 0.05)
	_check("needles under the pine", (at.call(40.0, 0.0) as Color).g > 0.6 and (at.call(40.0, 0.0) as Color).r < 0.05)
	_check("bare between", (at.call(20.0, 0.0) as Color).r < 0.05)


func _test_rocks() -> void:
	var trees: Array = []
	for i in 400:
		trees.append({"x": float(i % 20) * 7.0 + 0.3, "z": float(i / 20) * 7.0 + 0.7, "scale": 1.0})
	var st := {VegDeadwood.KEY_ROCKS: 10.0}
	_check("rocks alone switch it on", VegDeadwood.enabled(st) and not VegDeadwood.enabled({}))
	var plan := VegDeadwood.plan([{"red_oak": trees}], st)
	var groups := {}
	for d: Dictionary in plan:
		groups["%s,%s" % [d["tree_x"], d["tree_z"]]] = true
		if str(d["kind"]) != "rock":
			groups["not a rock"] = true
	_check("only rocks", not groups.has("not a rock"))
	_check("about ten per hundred trees (%d)" % groups.size(), groups.size() > 22 and groups.size() < 62)
	_check("the same every time", str(plan) == str(VegDeadwood.plan([{"red_oak": trees}], st)))
	for k in VegDeadwood.ROCK_SHAPES:
		var m := VegDeadwood.rock_mesh(k)
		var b := m.get_aabb()
		_check("boulder %d is sunk and about 1 m (%s)" % [k, b.size], b.position.y < -0.05 and b.end.y > 0.4 and b.size.x < 3.2)
		var a := m.surface_get_arrays(0)
		var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
		var bad := 0
		for t in range(0, v.size() - 2, 3):
			var g := (v[t + 1] - v[t]).cross(v[t + 2] - v[t])
			if g.dot(n[t]) > 0.0 or n[t].dot(v[t] - b.get_center()) < -0.1:
				bad += 1
		_check("boulder %d faces out (%d bad)" % [k, bad], bad <= 2)


func _test_mixes() -> void:
	for id in ["new_england", "new_england_oak_hickory", "new_england_pine_hemlock", "new_england_old_field"]:
		var mix := VegMix.preset(id)
		var known := true
		for group in ["trees", "understory"]:
			for sid: String in (mix[group] as Dictionary):
				if not VegSpeciesCatalog.is_paintable(sid):
					known = false
					print("  unknown plant ", sid)
		_check("%s names real plants" % id, known)
		var fam := {}
		for sid: String in (mix["trees"] as Dictionary):
			fam[VegSpeciesCatalog.mesh_family(sid)] = true
		_check("%s mixes conifers and broadleaves" % id, fam.has("pine") and fam.has("deciduous"))
		var ex := VegMix.style_extras(mix)
		_check("%s has litter and rocks" % id, float(ex[VegForestFloor.KEY]) > 0.5 and float(ex[VegDeadwood.KEY_ROCKS]) > 0.0)
	_check("the old mixes keep a bare floor", float(VegMix.style_extras(VegMix.preset("pnw_lowland"))[VegForestFloor.KEY]) == 0.0)
	var poly := PackedVector2Array([Vector2(-60, -60), Vector2(60, -60), Vector2(60, 60), Vector2(-60, 60)])
	var got := VegMix.scatter(poly, VegMix.preset("new_england"), 7, {"density": 1.0, "size_var": 0.2, "scale": 1.0})
	var trees := 0
	var under := 0
	for d: Dictionary in got:
		if VegSpeciesCatalog.mesh_family(str(d["species"])) in ["pine", "deciduous"]:
			trees += 1
		else:
			under += 1
	_check("an open understory (%d trees, %d below)" % [trees, under], trees > 120 and under > 30 and under < trees * 3)


## Mean reach of the crown attractors in the top fifth, as a share of the widest.
func _top_share(top: float) -> float:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var acc := 0.0
	var n := 0
	for a: Vector3 in VegetationCardFactory._sc_attractors(10.0, 0.0, 10.0, 4000, 0.6, 0.42, 0.4, rng, top):
		if a.y > 8.0:
			acc += Vector2(a.x, a.z).length()
			n += 1
	return acc / maxf(float(n) * 10.0, 1.0)


func _test_dome_and_pictures() -> void:
	_check("a domed crown is listed", "domed" in VegTreeArchetypes.IDS and VegTreeArchetypes.is_valid("domed"))
	_check("a horse chestnut is domed", str(VegetationCardFactory.SPECS["horse_chestnut"]["archetype"]) == "domed")
	_check("a dome is fuller at the top (%.2f, %.2f)" % [_top_share(0.44), _top_share(0.2)], _top_share(0.44) > _top_share(0.2) * 1.5)
	# The three shapes of a species share one painted picture.
	var tex: Array = []
	for v in 2:
		var st: Dictionary = VegetationStyleConfig.defaults()
		st["deciduous_variant_index"] = v
		st[VegetationCardFactory.KEY_LEAF_SPRAY] = "red_oak"
		var m := VegetationCardFactory.material_for_species("red_oak", st)
		tex.append(m.get_shader_parameter("albedo_tex"))
	_check("two shapes of an oak wear one leaf picture", tex[0] != null and tex[0] == tex[1])
	var other: Variant = VegetationCardFactory.material_for_species("sugar_maple", VegetationStyleConfig.defaults()).get_shader_parameter("albedo_tex")
	_check("a maple wears another", other != null and other != tex[0])
	var b1: Variant = VegetationCardFactory.bark_material_for_species("red_oak", VegetationStyleConfig.defaults()).get_shader_parameter("albedo_tex")
	_check("bark is not a leaf picture", b1 != null and b1 != tex[0])
