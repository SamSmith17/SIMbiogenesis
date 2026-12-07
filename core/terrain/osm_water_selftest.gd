extends SceneTree

## Headless tests for OSM water ring assembly + river buffering.
## Run: godot --headless --path . --script core/terrain/osm_water_selftest.gd

const EXPECTED_CHECKS := 88
const BuildingServiceScript := preload("res://core/terrain/building_service.gd")

var _failures := 0
var _checks := 0


func _initialize() -> void:
	_test_ring_assembly()
	_test_lake_with_islands()
	_test_river_buffer()
	_test_waterway_dedupe()
	_test_flat_water_level()
	_test_ribbon_lateral()
	_test_water_flow_model()
	_test_no_probes_one_look()
	_test_copies_dropped_on_read()
	_test_copies_speed()
	_test_islands_dropped()
	_test_union()
	_test_ranking_under_the_cap()
	_test_strip_mask()
	_test_drawn_areas_and_cap()
	if EXPECTED_CHECKS > 0 and _checks != EXPECTED_CHECKS:
		_failures += 1
		print("  FAIL: ran %d checks, expected %d (a test function aborted?)" % [_checks, EXPECTED_CHECKS])
	if _failures == 0:
		print("OSM WATER SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("OSM WATER SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


func _test_ring_assembly() -> void:
	var nodes := {
		1: Vector2(-116.0, 33.0),
		2: Vector2(-115.9, 33.0),
		3: Vector2(-115.9, 33.1),
		4: Vector2(-116.0, 33.1),
	}
	var ways := {
		10: {"nodes": [1, 2]},
		11: {"nodes": [2, 3]},
		12: {"nodes": [3, 4]},
		13: {"nodes": [4, 1]},
	}
	var ring := OsmWaterParser._assemble_ring([10, 11, 12, 13], ways, nodes, 33.05, -115.95)
	_check("ring closes", ring.size() >= 4)
	_check("ring area > 0", OsmWaterParser._polygon_area(ring) > 1000.0,
		"area=%.0f" % OsmWaterParser._polygon_area(ring))


## A lake with many islands is ONE polygon and takes no time (its islands used
## to double the pieces each: 20 of them hung the load).
func _test_lake_with_islands() -> void:
	var nodes := {}
	var ways := {}
	var members: Array = []
	var add := func(wid: int, lon: float, lat: float, d: float, role: String) -> void:
		var base := wid * 10
		nodes[base] = Vector2(lon - d, lat - d)
		nodes[base + 1] = Vector2(lon + d, lat - d)
		nodes[base + 2] = Vector2(lon + d, lat + d)
		nodes[base + 3] = Vector2(lon - d, lat + d)
		ways[wid] = {"id": wid, "nodes": [base, base + 1, base + 2, base + 3, base]}
		members.append({"type": "way", "ref": wid, "role": role})
	add.call(1, -8.09, 40.44, 0.02, "outer")
	for i in 24:
		add.call(100 + i, -8.105 + 0.0012 * float(i), 40.44, 0.0002, "inner")
	var rel := {"type": "relation", "tags": {"type": "multipolygon", "natural": "water"}, "members": members}
	var t0 := Time.get_ticks_msec()
	var water := OsmWaterParser.extract_water(nodes, ways, [], [rel], [], 40.44, -8.09)
	_check("a lake with 24 islands is one water body", water.size() == 1, "got %d" % water.size())
	_check("and parses at once", Time.get_ticks_msec() - t0 < 500, "%d ms" % (Time.get_ticks_msec() - t0))
	_check("its area is the lake's", water.size() == 1
		and OsmWaterParser._polygon_area((water[0] as Dictionary)["points"]) > 1.0e7)


func _test_river_buffer() -> void:
	var line := PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(200, 0)])
	var ribbon := OsmWaterParser._buffer_polyline(line, 10.0)
	_check("river ribbon verts", ribbon.size() >= 6, "got %d" % ribbon.size())
	_check("river ribbon area", OsmWaterParser._polygon_area(ribbon) > 3500.0,
		"area=%.0f" % OsmWaterParser._polygon_area(ribbon))


func _test_waterway_dedupe() -> void:
	var lake := PackedVector2Array([
		Vector2(-30, -20), Vector2(230, -20), Vector2(230, 20), Vector2(-30, 20)])
	var existing: Array = [{"points": lake, "kind": "riverbank", "tags": {}}]
	var centerline := PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(200, 0)])
	_check("centerline inside lake is covered",
		OsmWaterParser._centerline_covered_by_water(centerline, existing))
	var outside := PackedVector2Array([Vector2(0, 80), Vector2(100, 80), Vector2(200, 80)])
	_check("offset centerline not covered",
		not OsmWaterParser._centerline_covered_by_water(outside, existing))


func _test_flat_water_level() -> void:
	# Low percentile sits near the basin floor, ignoring high banks.
	var banks := PackedFloat32Array([10.0, 11.0, 12.0, 40.0, 10.5])
	var level: float = WaterBuilder._water_level(banks)
	_check("water level near basin floor", level <= 11.0, "level=%.2f" % level)
	_check("water level not below lowest bank", level >= 10.0, "level=%.2f" % level)
	# A single abnormally low DEM dip should not drag the level down to it.
	var dip := PackedFloat32Array([10.0, 10.0, 10.0, 10.0, -50.0])
	var level2: float = WaterBuilder._water_level(dip)
	_check("water level robust to single dip", level2 >= 9.0, "level=%.2f" % level2)

	# Two bodies must triangulate against their own vertices (no cross-body indices).
	var elev := PackedFloat32Array()
	elev.resize(4)
	elev.fill(5.0)
	var a := PackedVector2Array([Vector2(-50, -50), Vector2(-10, -50), Vector2(-10, -10), Vector2(-50, -10)])
	var b := PackedVector2Array([Vector2(10, 10), Vector2(50, 10), Vector2(50, 50), Vector2(10, 50)])
	var node := WaterBuilder.build_water_node(
		[{"points": a}, {"points": b}], elev, 2, 400.0, 5.0)
	_check("two water bodies build a node", node != null)
	if node != null:
		var mi := node.get_child(0)
		var mesh: ArrayMesh = mi.mesh
		_check("water mesh has one surface", mesh.get_surface_count() == 1)
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		_check("two bodies are a grid each (more than 8 verts)", verts.size() > 8, "got %d" % verts.size())
		var in_range := true
		for i in idx:
			if i < 0 or i >= verts.size():
				in_range = false
		_check("every index is a vertex of the mesh", in_range)
		var area := 0.0
		for t in range(0, idx.size(), 3):
			area += absf((verts[idx[t + 1]] - verts[idx[t]]).cross(verts[idx[t + 2]] - verts[idx[t]]).y) * 0.5
		_check("two 40 m squares cover about 3200 m2", absf(area - 3200.0) < 3200.0 * 0.04, "got %.0f" % area)
		var flat := true
		var y0 := verts[0].y
		for v in verts:
			if absf(v.y - y0) > 0.001:
				flat = false
		_check("water surface is flat", flat)
		node.free()


func _test_ribbon_lateral() -> void:
	var line := PackedVector2Array([Vector2(0, 0), Vector2(100, 0)])
	var left := WaterBuilder._ribbon_lateral_uv2(Vector2(50, 10), line, 10.0)
	var right := WaterBuilder._ribbon_lateral_uv2(Vector2(50, -10), line, 10.0)
	_check("left bank lateral +", left.x > 0.8, "got %.2f" % left.x)
	_check("right bank lateral -", right.x < -0.8, "got %.2f" % right.x)
	_check("lateral stores half_w", absf(left.y - 10.0) < 0.01)


func _test_water_flow_model() -> void:
	var ws := _MockWeather.new()
	var dry := WaterFlowModel.compute(ws, 1, 1, 0.0, 0.0)
	_check("dry low hydro", float(dry.get("hydro", 1.0)) < 0.05)
	ws.rain_24h = 30.0
	var wet := WaterFlowModel.compute(ws, 6, 1, 12.0, 0.0)
	_check("rain raises width",
		float(wet.get("width_scale", 0.0)) > float(dry.get("width_scale", 0.0)))
	ws.rain_24h = 0.0
	ws.temp_c = 12.0
	var melt := WaterFlowModel.compute(ws, 4, 1, 12.0, 1.5)
	_check("melt raises level", float(melt.get("level_m", 0.0)) > 0.15)


func _test_no_probes_one_look() -> void:
	var elev := PackedFloat32Array()
	elev.resize(4)
	elev.fill(5.0)
	var lake := PackedVector2Array([
		Vector2(-40, -30), Vector2(40, -30), Vector2(40, 30), Vector2(-40, 30)])
	var river := PackedVector2Array([
		Vector2(-100, -5), Vector2(100, -5), Vector2(100, 5), Vector2(-100, 5)])
	var tier0 := WaterLook.tier()
	WaterLook.set_tier(WaterLook.TIER_REFLECTIVE)
	var node := WaterBuilder.build_water_node(
		[
			{"points": lake, "kind": "lake"},
			{"points": river, "kind": "river"},
		], elev, 2, 400.0, 5.0)
	_check("water with lake builds", node != null)
	if node == null:
		return
	# Reflections are the water shader's own (F-044 slice 6): no probes.
	_check("no reflection probe container", node.get_node_or_null("WaterProbes") == null)
	_check("no ReflectionProbe under the water",
		node.find_children("*", "ReflectionProbe", true, false).is_empty())
	var lake_mi := node.get_node_or_null("WaterSurface") as MeshInstance3D
	var river_mi := node.get_node_or_null(WaterBuilder.RIVER_NODE_PREFIX) as MeshInstance3D
	var lake_mat: ShaderMaterial = lake_mi.material_override as ShaderMaterial if lake_mi != null else null
	var river_mat: ShaderMaterial = river_mi.material_override as ShaderMaterial if river_mi != null else null
	_check("the lake draws with the still shader of the tier", lake_mat != null
		and lake_mat.shader == WaterLook.shader_for(WaterLook.STILL, WaterLook.TIER_REFLECTIVE))
	_check("the river draws with the river shader of the tier", river_mat != null
		and river_mat.shader == WaterLook.shader_for(WaterLook.RIVER, WaterLook.TIER_REFLECTIVE))
	_check("both on the water render layer", lake_mi != null and river_mi != null
		and lake_mi.layers == WaterBuilder.WATER_RENDER_LAYER and river_mi.layers == WaterBuilder.WATER_RENDER_LAYER)
	if lake_mat != null:
		lake_mat.set_shader_parameter("flow_level_m", 0.25)
	var swapped := WaterLook.set_tier(WaterLook.TIER_SIMPLE)
	_check("Simple swaps both materials to the no-screen shaders", swapped >= 2 and lake_mat != null and river_mat != null
		and lake_mat.shader == WaterLook.shader_for(WaterLook.STILL, WaterLook.TIER_SIMPLE)
		and river_mat.shader == WaterLook.shader_for(WaterLook.RIVER, WaterLook.TIER_SIMPLE)
		and lake_mat.shader.resource_path.ends_with("terrain_water_simple.gdshader"), str(swapped))
	_check("a swap keeps the material's parameters", lake_mat != null
		and is_equal_approx(float(lake_mat.get_shader_parameter("flow_level_m")), 0.25))
	WaterLook.set_tier(WaterLook.TIER_CLEAR)
	_check("Clear to Full is one shader: nothing to swap", WaterLook.set_tier(WaterLook.TIER_FULL) == 0
		and lake_mat != null and lake_mat.shader.resource_path.ends_with("terrain_water.gdshader"))
	_check("WaterBuilder makes no probes",
		not FileAccess.get_file_as_string("res://core/terrain/water_builder.gd").contains("ReflectionProbe.new"))
	node.free()
	WaterLook.set_tier(tier0)


# ---------------------------------------------------------------------------
# Clean data (OsmWaterClean)
# ---------------------------------------------------------------------------

func _ring(cx: float, cy: float, w: float, h: float) -> Array:
	return [[cx - w, cy - h], [cx + w, cy - h], [cx + w, cy + h], [cx - w, cy + h], [cx - w, cy - h]]


func _item(points: Array, tags: Dictionary, kind: String = "lake") -> Dictionary:
	return {"points": points, "tags": tags, "kind": kind}


func _poly(cx: float, cy: float, w: float, h: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for p in _ring(cx, cy, w, h):
		pts.append(Vector2(p[0], p[1]))
	return pts


func _body(cx: float, cy: float, w: float, h: float, kind: String = "lake",
		extra: Dictionary = {}) -> Dictionary:
	var d := {"points": _poly(cx, cy, w, h), "kind": kind, "tags": {"natural": "water"}}
	d.merge(extra, true)
	return d


func _test_copies_dropped_on_read() -> void:
	var lake_tags := {"natural": "water", "water": "lake"}
	var base := _ring(0, 0, 50, 40)
	var rotated: Array = base.slice(2, 4) + base.slice(0, 2)
	rotated.append(rotated[0])
	var reversed: Array = base.duplicate()
	reversed.reverse()
	var stream := {"points": _ring(300, 300, 30, 4), "kind": "stream",
		"tags": {"waterway": "stream"}, "centerline": [[270, 300], [330, 300]], "half_width": 4.0}
	var raw := {"water": [
		_item(base, lake_tags), _item(base.duplicate(), lake_tags), _item(rotated, lake_tags),
		_item(reversed, lake_tags),
		_item(base, {"natural": "water", "water": "pond"}),   # same corners, other tags: kept
		stream, stream.duplicate(true),                       # lines are never dropped
		_item(_ring(200, 0, 20, 20), lake_tags),
	]}
	var payload := BuildingServiceScript.deserialize_payload(raw)
	var water: Array = payload["water"]
	_check("copies of one lake (rotated, reversed) read as one, lines and other tags kept",
		water.size() == 5, "got %d" % water.size())
	_check("the first of the copies keeps its place",
		water.size() > 0 and (water[0] as Dictionary)["tags"] == lake_tags)
	var lines := 0
	for w in water:
		if (w as Dictionary).has("centerline"):
			lines += 1
	_check("both waterway lines survive", lines == 2, "got %d" % lines)
	_check("a clean list comes out the same size",
		OsmWaterClean.drop_copies_raw([_item(base, lake_tags), _item(_ring(200, 0, 20, 20), lake_tags)]).size() == 2)
	# The parsed form agrees.
	var parsed := [_body(0, 0, 50, 40), _body(0, 0, 50, 40), _body(0, 0, 50, 40, "pond")]
	_check("parsed copies are dropped by kind", OsmWaterClean.drop_copies(parsed).size() == 2)


func _test_copies_speed() -> void:
	var unique: Array = []
	for i in 22:
		var r := 20.0 + float(i) * 3.0
		var ring: Array = []
		for k in 15:
			var a := TAU * float(k) / 15.0
			ring.append([float(i) * 300.0 + cos(a) * r, sin(a) * r])
		ring.append(ring[0])
		unique.append(_item(ring, {"natural": "water", "water": "river"}, "river"))
	var raw: Array = []
	for n in 16384:
		raw.append(unique[n % 22])
	var t0 := Time.get_ticks_msec()
	var out := OsmWaterClean.drop_copies_raw(raw)
	var ms := Time.get_ticks_msec() - t0
	_check("16k copies leave the 22 different polygons", out.size() == 22, "got %d" % out.size())
	_check("and are sorted out quickly", ms < 3000, "%d ms" % ms)


func _test_islands_dropped() -> void:
	var rel := {"natural": "water", "water": "lake", "type": "multipolygon", "name": "Mere"}
	var items := [
		{"points": _poly(0, 0, 100, 100), "kind": "lake", "tags": rel},
		{"points": _poly(20, 20, 8, 8), "kind": "lake", "tags": rel},          # an island, same tags
		{"points": _poly(-30, 10, 6, 6), "kind": "lake", "tags": rel},         # another
		{"points": _poly(-30, 10, 3, 3), "kind": "pond", "tags": {"natural": "water", "water": "pond"}},  # a real pond
		{"points": _poly(60, -60, 5, 5), "kind": "lake", "tags": {"natural": "water", "water": "lake"}},  # a way with no relation
		{"points": _poly(400, 0, 20, 20), "kind": "lake", "tags": rel},        # a second lake, outside
	]
	var out := OsmWaterClean.drop_inner_same_tags(items)
	_check("islands that came back with the lake's tags are dropped", out.size() == 4, "got %d" % out.size())
	var kinds := []
	for it in out:
		kinds.append(str((it as Dictionary)["kind"]))
	_check("the pond on the island stays", kinds.count("pond") == 1)
	var way_tags := {"natural": "water", "water": "lake"}
	var ways := [
		{"points": _poly(0, 0, 100, 100), "kind": "lake", "tags": way_tags},
		{"points": _poly(20, 20, 8, 8), "kind": "lake", "tags": way_tags},
	]
	_check("a closed way inside another way is not an island",
		OsmWaterClean.drop_inner_same_tags(ways).size() == 2)
	var line := {"points": _poly(0, 0, 10, 10), "kind": "stream", "tags": {"waterway": "stream"},
		"centerline": PackedVector2Array([Vector2(-10, 0), Vector2(10, 0)])}
	_check("waterway lines are never dropped as inner",
		OsmWaterClean.drop_inner_same_tags([items[0], line]).size() == 2)


func _test_union() -> void:
	# Two lakes half over each other: one body, the larger's tags.
	var a := _body(0, 0, 50, 50)
	var b := _body(60, 0, 30, 30)
	var out := OsmWaterClean.draw_list([a, b], Vector2.ZERO, 200)
	_check("overlapping lakes become one body", out.size() == 1, "got %d" % out.size())
	if out.size() == 1:
		var ring: PackedVector2Array = (out[0] as Dictionary)["points"]
		_check("covering both", absf(OsmWaterClean._area(ring) - 12400.0) < 1.0,
			"area %.0f" % OsmWaterClean._area(ring))
	# The data the loader keeps is untouched.
	_check("the live items are not edited", (a["points"] as PackedVector2Array).size() == 5
		and (b["points"] as PackedVector2Array).size() == 5)
	_check("a body inside another of unknown level stays separate",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(5, 5, 10, 10)], Vector2.ZERO, 200).size() == 2)
	var flat := func(_pts: PackedVector2Array) -> float:
		return 3.0
	var one := OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(5, 5, 10, 10)], Vector2.ZERO, 200, flat)
	_check("at the same level it is the same water, with the larger's outline", one.size() == 1
		and absf(OsmWaterClean._area((one[0] as Dictionary)["points"]) - 10000.0) < 1.0)
	var isle := func(pts: PackedVector2Array) -> float:
		return 3.0 if OsmWaterClean._area(pts) > 5000.0 else 6.0
	_check("a pond on an island above the lake stays",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(5, 5, 10, 10)], Vector2.ZERO, 200, isle).size() == 2)
	_check("bodies only touching stay separate",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(100, 0, 50, 50)], Vector2.ZERO, 200).size() == 2)
	_check("a sliver of overlap stays separate",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(99.95, 0, 50, 50)], Vector2.ZERO, 200).size() == 2)
	var at_level := func(pts: PackedVector2Array) -> float:
		return 10.0 if pts[0].x < -40.0 else 14.0
	_check("lakes whose banks sit at other levels are not merged",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30)], Vector2.ZERO, 200, at_level).size() == 2)
	var same_level := func(_pts: PackedVector2Array) -> float:
		return 10.0
	_check("lakes at one level are",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30)], Vector2.ZERO, 200, same_level).size() == 1)
	_check("a body with a level of its own is never merged",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30, "pond", {"level_m": 3.0})], Vector2.ZERO, 200).size() == 2)
	_check("nor a player's pond",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30, "pond", {"user": true})], Vector2.ZERO, 200).size() == 2)
	_check("nor a pond on the graph",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30, "pond", {"tag": "osm_water_60_0"})], Vector2.ZERO, 200).size() == 2)
	_check("still and flowing water stay apart",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50), _body(60, 0, 30, 30, "river")], Vector2.ZERO, 200).size() == 2)
	_check("two river areas that overlap are one",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50, "river"), _body(60, 0, 30, 30, "river")], Vector2.ZERO, 200).size() == 1)
	var ribbon := _body(60, 0, 30, 30, "river", {"centerline": PackedVector2Array([Vector2(30, 0), Vector2(90, 0)])})
	_check("a waterway ribbon is never merged",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50, "river"), ribbon], Vector2.ZERO, 200).size() == 2)
	_check("covered and culvert reaches have no surface",
		OsmWaterClean.draw_list([_body(0, 0, 50, 50, "river", {"covered": true}),
			_body(300, 0, 50, 50, "river", {"culvert": true})], Vector2.ZERO, 200).is_empty())


func _test_ranking_under_the_cap() -> void:
	var items: Array = []
	for i in 40:
		items.append(_body(2000.0 + float(i) * 120.0, 3000.0, 10.0, 10.0, "pond"))   # puddles far away
	items.append(_body(15.0, 5.0, 8.0, 8.0, "pond"))        # a pond beside the player
	items.append(_body(900.0, 0.0, 400.0, 20.0, "river"))   # a river past the site, LAST in the file
	var out := OsmWaterClean.draw_list(items, Vector2.ZERO, 10)
	_check("the cap holds", out.size() == 10, "got %d" % out.size())
	var has_pond := false
	var has_river := false
	var last_idx := -1
	var in_order := true
	for it in out:
		var d: Dictionary = it
		var idx := items.find(d)
		if idx >= 0:
			if idx < last_idx:
				in_order = false
			last_idx = idx
		if d == items[40]:
			has_pond = true
		if d == items[41]:
			has_river = true
	_check("the pond beside the player stays", has_pond)
	_check("the big river stays though it is last in the file", has_river)
	_check("survivors keep file order", in_order)
	var again := OsmWaterClean.draw_list(items, Vector2.ZERO, 10)
	var same := again.size() == out.size()
	for i in mini(again.size(), out.size()):
		same = same and again[i] == out[i]
	_check("the same input ranks the same way", same)
	# Pinned bodies stay whatever their rank.
	var pinned := _body(2000.0, -3000.0, 6.0, 6.0, "pond", {"level_m": 2.0, "tag": "t"})
	var with_pinned := OsmWaterClean.draw_list(items + [pinned], Vector2.ZERO, 10)
	_check("a body the simulation drives always stays", with_pinned.has(pinned))
	# Nearness is from the outline, not the middle.
	var inside := OsmWaterClean.distance_to_ring(_poly(0, 0, 100, 100), Vector2(10, 10))
	var outside := OsmWaterClean.distance_to_ring(_poly(0, 0, 100, 100), Vector2(150, 0))
	_check("distance is 0 inside and to the bank outside", inside == 0.0 and absf(outside - 50.0) < 0.01,
		"%.2f %.2f" % [inside, outside])


func _test_strip_mask() -> void:
	var pts := PackedVector2Array()
	for i in 21:
		pts.append(Vector2(float(i) * 5.0, 0.0))   # stations 0..100 m
	var mask := PackedByteArray()
	mask.resize(pts.size())
	mask.fill(1)
	var lake := OsmWaterClean.area_record(_poly(60, 0, 18, 20))   # x 42..78
	var out := OsmWaterClean.mask_inside_areas(mask, pts, [lake])
	# Stations 45..75 are inside (i = 9..15); 9 and 15 keep an outside neighbour.
	_check("the strip runs one station into the area", out[9] == 1 and out[15] == 1)
	_check("and is gone beyond that", out[10] == 0 and out[12] == 0 and out[14] == 0)
	_check("outside the area it is as it was", out[8] == 1 and out[16] == 1 and out[0] == 1 and out[20] == 1)
	_check("no area, no change", OsmWaterClean.mask_inside_areas(mask, pts, []) == mask)
	# Where the ground stands over the drawn surface there is no water to yield to.
	var level_lake := OsmWaterClean.area_record(lake["points"], PackedFloat32Array([2.0]))
	var low := func(_x: float, _z: float) -> float:
		return 1.0
	var high := func(_x: float, _z: float) -> float:
		return 3.0
	_check("the strip yields where the lake stands over the ground",
		OsmWaterClean.mask_inside_areas(mask, pts, [level_lake], low) == out)
	_check("and stays where the ground stands over the lake",
		OsmWaterClean.mask_inside_areas(mask, pts, [level_lake], high) == mask)
	# A river is a grid sheet: heights on the nodes inside the water (NAN
	# elsewhere), here a slope of 1 m per metre of x over a 10 m square.
	var ys := PackedFloat32Array()
	ys.resize(25)
	ys.fill(NAN)
	for gj in range(1, 4):
		for gi in range(1, 4):
			ys[gj * 5 + gi] = float(gi - 1) * 5.0
	var grid := {"ox": -5.0, "oz": -5.0, "cell": 5.0, "nx": 5, "nz": 5, "ys": ys, "sig": hash(ys)}
	var sloped := OsmWaterClean.area_record(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)]),
		PackedFloat32Array(), grid)
	var run := PackedVector2Array()
	for i in 12:
		run.append(Vector2(-1.5 + float(i), 5.0))
	var all := PackedByteArray()
	all.resize(12)
	all.fill(1)
	# Surface 2 m over the ground: the strip runs RIVER_RUN_ON stations in (the
	# river comes down to the stream there), then yields.
	var well_above := func(x: float, _z: float) -> float:
		return x - 2.0
	var kept := OsmWaterClean.mask_inside_areas(all, run, [sloped], well_above)
	_check("the strip yields under a grid river however high it stands",
		kept == PackedByteArray([1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0]), str(kept))
	var buried := func(x: float, _z: float) -> float:
		return x + 0.5
	_check("and stays where the ground stands over the river",
		OsmWaterClean.mask_inside_areas(all, run, [sloped], buried) == all)
	_check("a grid river's height is read off its nodes, bilinear",
		absf(OsmWaterClean.surface_y(sloped, Vector2(3, 1)) - 3.0) < 0.001
		and absf(OsmWaterClean.surface_y(sloped, Vector2(3, 9)) - 3.0) < 0.001)
	_check("beside the water it takes the nodes that have water",
		absf(OsmWaterClean.surface_y(sloped, Vector2(-1.0, 5.0)) - 0.0) < 0.001
		and OsmWaterClean.surface_y(sloped, Vector2(-30.0, 5.0)) == INF)
	var sloped2 := OsmWaterClean.area_record(sloped["points"], PackedFloat32Array(), grid.duplicate())
	_check("grid records with the same heights share a signature",
		OsmWaterClean.areas_signature([sloped]) == OsmWaterClean.areas_signature([sloped2]))
	var far := OsmWaterClean.area_record(_poly(60, 500, 20, 20))
	_check("an area elsewhere changes nothing", OsmWaterClean.mask_inside_areas(mask, pts, [far]) == mask)
	var shut := mask.duplicate()
	shut[3] = 0
	var out2 := OsmWaterClean.mask_inside_areas(shut, pts, [lake])
	_check("a station already shut stays shut", out2[3] == 0)
	_check("the signature moves with the areas",
		OsmWaterClean.areas_signature([lake]) != OsmWaterClean.areas_signature([lake, far])
		and OsmWaterClean.areas_signature([lake]) == OsmWaterClean.areas_signature([lake.duplicate()]))
	# ~20k stations and a few hundred areas stay cheap.
	var long_pts := PackedVector2Array()
	for i in 20000:
		long_pts.append(Vector2(float(i) * 0.5, float(i % 7)))
	var big_mask := PackedByteArray()
	big_mask.resize(long_pts.size())
	big_mask.fill(1)
	var many: Array = []
	for k in 300:
		many.append(OsmWaterClean.area_record(_poly(float(k) * 33.0, 3.0, 12.0, 12.0)))
	var t0 := Time.get_ticks_msec()
	var big_out := OsmWaterClean.mask_inside_areas(big_mask, long_pts, many)
	var ms := Time.get_ticks_msec() - t0
	var gone := 0
	for v in big_out:
		if v == 0:
			gone += 1
	_check("20k stations against 300 areas", ms < 1500 and gone > 0, "%d ms, %d gone" % [ms, gone])


func _test_drawn_areas_and_cap() -> void:
	var elev := PackedFloat32Array()
	elev.resize(4)
	elev.fill(5.0)
	# 250 ponds in file order, then a river: the old cap of 200 never got to it.
	var waters: Array = []
	for i in 250:
		waters.append(_body(-900.0 + float(i % 25) * 70.0, -900.0 + float(i / 25) * 70.0, 12.0, 12.0, "pond"))
	var river := _body(0.0, 0.0, 800.0, 25.0, "river")
	waters.append(river)
	var node := WaterBuilder.build_water_node(waters, elev, 2, 4000.0, 5.0,
		PackedFloat32Array(), 0, 0.0, 0.0, Vector2.ZERO)
	_check("a crowded site builds", node != null)
	var river_seen := false
	for a_v in WaterBuilder.last_drawn_areas:
		if (a_v as Dictionary)["rect"].size.x > 1000.0:
			river_seen = true
	_check("the river beside the site is drawn although 250 ponds came first", river_seen)
	_check("the body cap holds", WaterBuilder.last_drawn_areas.size() <= WaterBuilder.MAX_BODIES,
		"got %d" % WaterBuilder.last_drawn_areas.size())
	if node != null:
		node.free()
	# A pond with a level of its own is drawn, but the strip does not yield to it.
	var driven := _body(0, 0, 40, 40, "pond", {"level_m": 4.0, "tag": "osm_water_0_0"})
	var plain := _body(300, 0, 40, 40, "lake")
	var node2 := WaterBuilder.build_water_node([driven, plain], elev, 2, 4000.0, 5.0)
	_check("a level-driven pond is left out of the strip mask", WaterBuilder.last_drawn_areas.size() == 1,
		"got %d" % WaterBuilder.last_drawn_areas.size())
	if node2 != null:
		node2.free()


class _MockWeather:
	var rain_24h := 0.0
	var temp_c := 5.0

	func rain_24h_mm(_month: int, _day: int, _hour: float) -> float:
		return rain_24h

	func temperature_c(_month: int, _day: int, _hour: float) -> float:
		return temp_c
