extends SceneTree

## Offline selftest for the water-feature pipeline (core/water/): the feature
## layer and its span edits, StreamNetwork resolution (OSM overrides, kinds,
## culvert spans, drainage links, outlets-first order), ChannelProfile (the
## running-minimum bed is monotone, the max-cut cap flags blocked stations, a
## tributary is floored at its junction), StreamHydraulics against a hand-
## computed trapezoid and the rational method, ChannelCarver (only lowers, the
## bed sits under the centreline, a brute-force reference agrees, incremental
## re-runs touch nothing / only a moved feature's footprint), and the delta
## stack (compose = channel + player; player undo never touches the channel),
## and StreamCurve (zero knobs = the waypoint line exactly; smoothing passes
## through every waypoint; meander lengthens the channel by the sine-generated
## sinuosity yet starts and ends on the waypoints, keeps confluences joined and
## leaves culvert spans straight; deterministic; the editor's waypoint map),
## and StreamRunoff (Kirpich / Hack pinned by hand, rain reaching a point over
## its time of concentration: rise, hold, recede; weighted accumulation down a
## chain; "dry between storms" dropping the kind's base flow; the pulse's
## delay and tail), StreamBasins (1-D pits, the 2-D fill against a
## paraboloid's exact volume, an open hollow, fill-and-soak) and erosion
## (shear and rate by hand, an eroded bed, erosion saved with the map),
## StreamSimLevel (the live-set rule in every case, player-shaped hollows, the
## mapped discharge and its easing, the saved setting) and DrainageCache (a
## byte-identical round trip, the key per input, order independence, damaged
## files rejected, pruning, cached == fresh through the worker's job).
##
## Run: Godot.exe.exe --headless --path . --script core/water/water_features_selftest.gd
## (run --import first after adding a class_name).

const EXPECTED_CHECKS := 187

var _fails := 0
var _checks := 0


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_layer()
	_test_network()
	_test_profile()
	_test_hydraulics()
	_test_carver()
	_test_stack()
	_test_osm_cache()
	_test_curves()
	_test_runoff()
	_test_basins_erosion()
	_test_sim_levels()
	_test_drainage_cache()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a runtime error aborted a test?)"
				% [_checks, EXPECTED_CHECKS])
	if _fails == 0:
		print("WATER FEATURES SELFTEST PASS  (%d checks)" % _checks)
	else:
		print("WATER FEATURES SELFTEST FAIL  (%d of %d checks failed)" % [_fails, _checks])
	quit(1 if _fails > 0 else 0)


func _near(a: float, b: float, eps: float = 1e-3) -> bool:
	return absf(a - b) <= eps


# ---------------------------------------------------------------------------

func _test_layer() -> void:
	var l := WaterFeatureLayer.new()
	var id := l.add_stream(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(20, 0)]),
		{"name": "Brook", "modes": ["surface", "culvert"]})
	_check("stream added", id == "ws_1")
	var rec := l.stream(id)
	_check("modes fit spans", (rec["modes"] as Array).size() == 2)
	# Insert a pin in the culvert span: both halves stay culvert.
	var ins := WaterFeatureLayer.insert_point(rec["points"], rec["modes"], 1, Vector2(15, 1))
	_check("insert adds a point", (ins["points"] as PackedVector2Array).size() == 4)
	_check("insert keeps the split span's mode", ins["modes"] == ["surface", "culvert", "culvert"])
	var rem := WaterFeatureLayer.remove_point(ins["points"], ins["modes"], 1)
	_check("remove merges into the span before", rem["modes"] == ["surface", "culvert"])
	var floor2 := WaterFeatureLayer.remove_point(
		PackedVector2Array([Vector2.ZERO, Vector2.ONE]), ["surface"], 0)
	_check("never below two points", (floor2["points"] as PackedVector2Array).size() == 2)
	l.set_osm_override(77, {"carve": false, "section": {"depth": 2.5}})
	l.set_osm_override(77, {"name": "Mill Race"})
	_check("override patches merge", l.osm_override(77).get("carve") == false
		and str(l.osm_override(77).get("name")) == "Mill Race")
	l.set_osm_override(77, {"carve": null, "section": null, "name": null})
	_check("null patches erase, empty override drops", l.osm_override(77).is_empty() and l.osm.is_empty())
	l.set_osm_override(5, {"hidden": true})
	l.set_setting("min_catchment_ha", 4.0)
	var path := "user://__water_features_selftest.json"
	_check("saves", l.save_to(path))
	var l2 := WaterFeatureLayer.new()
	_check("loads", l2.load_from(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var r2 := l2.stream("ws_1")
	_check("round trip keeps points", (r2.get("points", PackedVector2Array()) as PackedVector2Array).size() == 3)
	_check("round trip keeps modes + name", r2.get("modes") == ["surface", "culvert"] and r2.get("name") == "Brook")
	_check("round trip keeps overrides + settings",
		bool(l2.osm_override(5).get("hidden", false)) and float(l2.setting("min_catchment_ha")) == 4.0)
	_check("next id survives", l2.add_stream(PackedVector2Array([Vector2.ZERO, Vector2.ONE])) == "ws_2")


func _osm_line(osm_id: int, pts: Array, kind: String = "stream", extra: Dictionary = {}) -> Dictionary:
	var cl := PackedVector2Array()
	for p in pts:
		cl.append(p)
	var d := {"points": PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)]),
		"kind": kind, "tags": {"name": "OSM %d" % osm_id}, "centerline": cl,
		"half_width": 0.0, "osm_id": osm_id}
	for k in extra.keys():
		d[k] = extra[k]
	return d


func _test_network() -> void:
	var osm := [
		_osm_line(1, [Vector2(0, 0), Vector2(100, 0)], "river"),
		_osm_line(2, [Vector2(50, 80), Vector2(50, 2)], "stream", {"culvert": true}),
		_osm_line(3, [Vector2(-50, 0), Vector2(-60, 0)]),
		{"points": PackedVector2Array([Vector2(0, 0), Vector2(5, 0), Vector2(5, 5)]), "kind": "pond"},
	]
	var l := WaterFeatureLayer.new()
	l.set_osm_override(3, {"hidden": true})
	l.add_stream(PackedVector2Array([Vector2(30, -60), Vector2(30, -1)]), {"kind": "ditch"})
	var feats := StreamNetwork.resolve(osm, l)
	_check("hidden override and the pond drop out", feats.size() == 3)
	var by_id := {}
	for f in feats:
		by_id[f["id"]] = f
	_check("osm ids", by_id.has("osm:1") and by_id.has("osm:2") and by_id.has("ws_1"))
	_check("culvert way → culvert spans", by_id["osm:2"]["modes"] == ["culvert"])
	_check("kind section applies", _near(float(by_id["ws_1"]["section"]["bed_w"]),
		float(StreamNetwork.KIND_SECTIONS["ditch"]["bed_w"])))
	l.set_osm_override(1, {"section": {"depth": 3.0}})
	var f1: Dictionary = StreamNetwork.resolve(osm, l)[0]
	_check("per-feature section override wins", _near(float(f1["section"]["depth"]), 3.0)
		and bool(f1["overridden"]))
	var links := StreamNetwork.drainage_links(feats)
	_check("tributary drains into the river", str(links.get("osm:2", {}).get("into", "")) == "osm:1")
	_check("junction arc on the river", _near(float(links["osm:2"]["at_s"]), 50.0, 0.5))
	_check("river is an outlet", not links.has("osm:1"))
	var order := StreamNetwork.downstream_first_order(feats, links)
	var pos := {}
	for i in order.size():
		pos[order[i]["id"]] = i
	_check("outlets first", int(pos["osm:1"]) < int(pos["osm:2"]) and int(pos["osm:1"]) < int(pos["ws_1"]))
	var downhill := func(x: float, _z: float) -> float: return 100.0 - x
	_check("orientation test", StreamNetwork.runs_downhill(
		PackedVector2Array([Vector2(0, 0), Vector2(50, 0)]), downhill)
		and not StreamNetwork.runs_downhill(PackedVector2Array([Vector2(50, 0), Vector2(0, 0)]), downhill))


func _test_profile() -> void:
	# A 1 % slope with a 3 m bump the DEM put across the channel.
	var g := func(x: float, _z: float) -> float:
		return 50.0 - 0.01 * x + 3.0 * exp(-pow((x - 120.0) / 15.0, 2.0))
	var line := PackedVector2Array([Vector2(0, 0), Vector2(300, 0)])
	var p := ChannelProfile.compute(line, g, 1.0)
	var bed: PackedFloat32Array = p["bed"]
	_check("bed is monotone downstream", ChannelProfile.is_monotone(bed))
	_check("bed under the ground everywhere", _bed_below_ground(p))
	_check("bed starts a depth below the smoothed ground", _near(bed[0], 49.0, 0.25))
	_check("arc length", _near(float(p["length_m"]), 300.0, 0.01))
	# A 10 m wall with a 2 m cap: blocked, and flagged.
	var wall := func(x: float, _z: float) -> float:
		return 50.0 - 0.01 * x + (10.0 if absf(x - 150.0) < 30.0 else 0.0)
	var pc := ChannelProfile.compute(line, wall, 1.0, 2.0)
	var flagged := 0
	for v in (pc["blocked"] as PackedByteArray):
		flagged += int(v)
	_check("a cut past max_cut flags stations", flagged > 0)
	var pf := ChannelProfile.compute(line, g, 1.0, 8.0, 49.5)
	var pfb: PackedFloat32Array = pf["bed"]
	var pfg: PackedFloat32Array = pf["ground"]
	var never_above := true
	for i in pfb.size():
		if pfb[i] > pfg[i] - 0.5 + 1e-4:
			never_above = false
	var pond := 0
	for v in (pf["blocked"] as PackedByteArray):
		pond += int(v)
	_check("junction floor lifts the bed where the ground allows, never above it",
		pfb[0] >= 49.5 - 1e-3 and never_above and pond > 0)
	var at := ChannelProfile.bed_at(p, 150.0)
	_check("bed_at interpolates + slope positive", is_finite(at.x) and at.y > 0.0)


func _bed_below_ground(p: Dictionary) -> bool:
	var bed: PackedFloat32Array = p["bed"]
	var gr: PackedFloat32Array = p["ground"]
	for i in bed.size():
		if bed[i] > gr[i] + 1e-4:
			return false
	return true


func _test_hydraulics() -> void:
	# Hand calc: b = 2, z = 1.5, y = 0.5, S = 0.001, n = 0.040
	#   A = (2 + 0.75)·0.5 = 1.375 m²; P = 2 + 2·0.5·√3.25 = 3.80278 m
	#   R = 0.36158 m; R^(2/3) = 0.50754; Q = 25 · 1.375 · 0.50754 · 0.031623 = 0.5517 m³/s
	var q := StreamHydraulics.manning_q_m3s(2.0, 1.5, 0.5, 0.001, 0.040)
	_check("Manning trapezoid Q (hand calc)", _near(q, 0.5517, 0.002), "%.4f" % q)
	var y := StreamHydraulics.normal_depth_m(0.5517, 2.0, 1.5, 0.001, 0.040)
	_check("normal depth inverts Manning", _near(y, 0.5, 0.002), "%.4f" % y)
	var st := StreamHydraulics.state(551.7, 2.0, 1.5, 0.001, 0.040)
	_check("state: top width + velocity", _near(float(st["top_w_m"]), 3.5, 0.01)
		and _near(float(st["velocity_ms"]), 0.5517 / 1.375, 0.01))
	# Rational: C 0.25, 10 mm/h, 1 ha → 0.25·(10/1000/3600)·10000 = 0.006944 m³/s
	_check("rational method", _near(StreamHydraulics.runoff_m3s(10.0, 10000.0, 0.25), 0.006944, 1e-5))
	_check("discharge = base + runoff", _near(StreamHydraulics.discharge_lps(3.0, 10000.0, 10.0, 0.25), 9.944, 0.01))
	_check("no flow, no depth", StreamHydraulics.normal_depth_m(0.0, 2.0, 1.5, 0.01) == 0.0)
	_check("dry rain adds nothing", StreamHydraulics.runoff_m3s(0.0, 1e6) == 0.0)
	var deeper := StreamHydraulics.normal_depth_m(2.0, 2.0, 1.5, 0.001)
	_check("more flow, more depth", deeper > y)


func _plane_sampler() -> WaterGroundSampler:
	var g := func(x: float, z: float) -> float:
		return 40.0 - 0.02 * x + 0.05 * absf(z)   # a gentle V-valley along +x
	var s := WaterGroundSampler.from_fn(g)
	s.patch_half_m = 500.0
	return s


func _carve_feature(id: String, pts: Array, modes: Array = []) -> Dictionary:
	var line := PackedVector2Array()
	for p in pts:
		line.append(p)
	var ms := modes
	if ms.is_empty():
		for _i in line.size() - 1:
			ms.append("surface")
	return {"id": id, "source": "user", "osm_id": -1, "kind": "stream", "name": id,
		"points": line, "modes": ms,
		"section": {"bed_w": 3.0, "depth": 1.0, "bank_slope": 1.5, "max_cut": 5.0},
		"carve": true, "base_lps": 10.0, "covered": false, "overridden": false}


func _test_carver() -> void:
	var sampler := _plane_sampler()
	var f := _carve_feature("a", [Vector2(-100, 10), Vector2(200, 10)])
	var res := ChannelCarver.run({"features": [f], "sampler": sampler, "force_all": true})
	var tiles: Dictionary = res["tiles"]
	_check("carve produced tiles", not tiles.is_empty())
	var only_lowers := true
	for k in tiles.keys():
		for v in (tiles[k] as PackedFloat32Array):
			if v > 1e-6:
				only_lowers = false
	_check("carving only lowers", only_lowers)
	var stack := TerrainEditTiles.new()
	for k in tiles.keys():
		stack.set_tile_data(k, tiles[k])
	var prof: Dictionary = res["profiles"]["a"]
	var bed_mid := ChannelProfile.bed_at(prof, 150.0).x
	var surf := sampler.base_at(50.0, 10.0) + stack.sample_delta(50.0, 10.0)
	_check("bed under the centreline", _near(surf, bed_mid, 0.15), "%.3f vs %.3f" % [surf, bed_mid])
	_check("untouched beyond the banks", absf(stack.sample_delta(50.0, 60.0)) < 1e-6)
	# Brute-force reference at a bank sample: target = bed + (d − hb)/z.
	var x := 51.0
	var zq := 12.0
	var bed_here := ChannelProfile.bed_at(prof, x + 100.0).x
	var want := ChannelCarver.soft_cut(bed_here + ChannelCarver.section_offset(absf(zq - 10.0), 1.5, 1.5)
		- sampler.base_at(x, zq))
	_check("bank sample matches the reference", _near(stack.sample_delta(x, zq), want, 0.12),
		"%.3f vs %.3f" % [stack.sample_delta(x, zq), want])
	# Incremental: nothing changed → nothing touched.
	var res2 := ChannelCarver.run({"features": [f], "sampler": sampler,
		"prev_sigs": res["sigs"], "prev_footprints": res["footprints"]})
	_check("unchanged re-run touches nothing", (res2["touched"] as Array).is_empty())
	# A second, far feature moves → only its footprint is touched.
	var g := _carve_feature("b", [Vector2(-100, 300), Vector2(200, 300)])
	var res3 := ChannelCarver.run({"features": [f, g], "sampler": sampler,
		"prev_sigs": res["sigs"], "prev_footprints": res["footprints"]})
	var touched_a := false
	var fp_a: Array = res["footprints"]["a"]
	for k in res3["touched"]:
		if k in fp_a:
			touched_a = true
	_check("adding b leaves a's tiles alone", not touched_a and not (res3["touched"] as Array).is_empty())
	# A culvert span is not carved.
	var c := _carve_feature("c", [Vector2(-100, 10), Vector2(50, 10), Vector2(200, 10)], ["surface", "culvert"])
	var resc := ChannelCarver.run({"features": [c], "sampler": sampler, "force_all": true})
	var sc := TerrainEditTiles.new()
	for k in (resc["tiles"] as Dictionary).keys():
		sc.set_tile_data(k, resc["tiles"][k])
	_check("surface span carved, culvert span not",
		sc.sample_delta(0.0, 10.0) < -0.5 and absf(sc.sample_delta(150.0, 10.0)) < 1e-6)
	# carve off → no tiles.
	var resoff := ChannelCarver.run({"features": [f], "sampler": sampler, "carve_enabled": false,
		"force_all": true})
	_check("carve switch off carves nothing", (resoff["tiles"] as Dictionary).is_empty())
	# A steep (20 %) reach: no segment's end-cap may dig the next station's
	# lower bed into the one upstream of it (the old terrace artefact).
	var steep := WaterGroundSampler.from_fn(func(x: float, _z: float) -> float: return 60.0 - 0.2 * x)
	steep.patch_half_m = 500.0
	var fs := _carve_feature("s", [Vector2(-90, 0), Vector2(90, 0)])
	var ress := ChannelCarver.run({"features": [fs], "sampler": steep, "force_all": true})
	var ts := TerrainEditTiles.new()
	for k in (ress["tiles"] as Dictionary).keys():
		ts.set_tile_data(k, ress["tiles"][k])
	var worst := 0.0
	for xi in range(-40, 41):
		var xs := float(xi) * 1.5
		var want_bed := ChannelProfile.bed_at(ress["profiles"]["s"], xs + 90.0).x
		worst = maxf(worst, absf(steep.base_at(xs, 0.0) + ts.sample_delta(xs, 0.0) - want_bed))
	_check("steep reach: centreline == bed (no terraces)", worst < 0.06, "worst %.3f" % worst)
	# The section is C1: no step in value or slope at the toe, and the lip
	# soft-min is continuous with the deep cut.
	var e := 1e-4
	var r := minf(ChannelCarver.TOE_ROUND_M, 1.5)
	var toe_l := ChannelCarver.section_offset(1.5 - r - e, 1.5, 1.5)
	var toe_r := ChannelCarver.section_offset(1.5 + r + e, 1.5, 1.5)
	_check("toe blend is continuous", absf(toe_l) < 1e-3 and absf(toe_r - (r + e) / 1.5) < 1e-3)
	_check("lip soft-min meets the cut", absf(ChannelCarver.soft_cut(-3.0) + 3.0) < 1e-6
		and absf(ChannelCarver.soft_cut(3.0)) < 1e-6 and ChannelCarver.soft_cut(0.0) < 0.0)
	# Outside the patch → nothing.
	var far := _carve_feature("far", [Vector2(900, 900), Vector2(950, 900)])
	var resfar := ChannelCarver.run({"features": [far], "sampler": sampler, "force_all": true})
	_check("outside the hi-res patch carves nothing", (resfar["tiles"] as Dictionary).is_empty())


func _test_stack() -> void:
	var channel := TerrainEditTiles.new()
	var player := TerrainEditTiles.new()
	var composed := TerrainEditTiles.new()
	channel.set_delta_sample(3, 3, -2.0)
	player.set_delta_sample(3, 3, 0.5)
	player.set_delta_sample(80, 3, 1.0)
	var keys := {}
	for k in channel.consume_dirty():
		keys[k] = true
	for k in player.consume_dirty():
		keys[k] = true
	composed.compose_from([channel, player], keys.keys())
	_check("compose sums layers", _near(composed.get_delta_sample(3, 3), -1.5, 1e-5))
	_check("compose carries player-only tiles", _near(composed.get_delta_sample(80, 3), 1.0, 1e-5))
	# Player undo: a session over a player edit, then restore — channel intact.
	player.begin_session()
	player.set_delta_sample(3, 3, 4.0)
	var snap := player.end_session()
	player.apply_snapshot(snap)
	_check("player undo restores the player value", _near(player.get_delta_sample(3, 3), 0.5, 1e-5))
	_check("player undo never touches the channel", _near(channel.get_delta_sample(3, 3), -2.0, 1e-5))
	# Channel layer cleared → composed falls back to the player alone.
	var ckeys := channel.active_tiles()
	for k in ckeys:
		channel.set_tile_data(k, PackedFloat32Array())
	composed.compose_from([channel, player], ckeys)
	_check("clearing the channel leaves the player edit", _near(composed.get_delta_sample(3, 3), 0.5, 1e-5))
	# The one-pass mesher equals the reference mesher.
	var fn := func(x: float, z: float) -> float: return 0.1 * x + 0.05 * z
	var key: Vector2i = player.active_tiles()[0]
	var md := player.build_tile_mesh_data(key, fn, 0.0, 0.001, 0.5)
	var ref := player.build_tile_arrays(key, fn, 0.0, 0.001, 0.5)
	var hm_ref := player.build_tile_heightmap(key, fn, 0.0)
	var a_v: PackedVector3Array = (md["arrays"] as Array)[Mesh.ARRAY_VERTEX]
	var r_v: PackedVector3Array = ref[Mesh.ARRAY_VERTEX]
	var a_n: PackedVector3Array = (md["arrays"] as Array)[Mesh.ARRAY_NORMAL]
	var r_n: PackedVector3Array = ref[Mesh.ARRAY_NORMAL]
	var same := a_v.size() == r_v.size()
	for i in mini(a_v.size(), r_v.size()):
		if a_v[i].distance_to(r_v[i]) > 1e-4 or a_n[i].distance_to(r_n[i]) > 1e-4:
			same = false
			break
	_check("one-pass mesher == reference mesher", same)
	_check("one-pass heightmap == reference", (md["heightmap"] as PackedFloat32Array) == hm_ref)


func _test_osm_cache() -> void:
	# BuildingService is an autoload with no class_name — load the script so the
	# statics are reachable under --script.
	var BS: GDScript = load("res://core/terrain/building_service.gd")
	# A cache written before the centreline keys: the centreline comes back
	# from the buffered ribbon, with a stable pseudo id.
	var line := PackedVector2Array([Vector2(0, 0), Vector2(30, 5), Vector2(60, 0), Vector2(90, 12)])
	var ribbon := OsmWaterParser._buffer_polyline(line, 4.0)
	var d: Dictionary = BS._derive_centerline(ribbon)
	var cl: PackedVector2Array = d.get("centerline", PackedVector2Array())
	var ok := cl.size() == line.size()
	for i in mini(cl.size(), line.size()):
		if cl[i].distance_to(line[i]) > 1e-3:
			ok = false
	_check("centreline derived from an old-cache ribbon", ok)
	_check("half width derived", _near(float(d.get("half_width", 0.0)), 4.0, 1e-3))
	var raw := {"points": [], "tags": {"waterway": "stream", "tunnel": "culvert"}, "kind": "stream"}
	for p in ribbon:
		raw["points"].append([p.x, p.y])
	var item: Dictionary = BS._deser_item(raw, "water")
	_check("legacy cache item gets a pseudo id + culvert flag",
		int(item.get("osm_id", -1)) >= BS.PSEUDO_OSM_ID_BASE and bool(item.get("culvert", false)))
	# A v6 item written by THIS build round-trips its real keys.
	var fresh := {"points": ribbon, "tags": {"waterway": "stream"}, "kind": "stream",
		"centerline": line, "half_width": 4.0, "osm_id": 1234, "covered": true}
	var back: Dictionary = BS._deser_item(BS._ser_item(fresh), "water")
	_check("serializer keeps centreline / id / covered",
		(back.get("centerline", PackedVector2Array()) as PackedVector2Array).size() == 4
		and int(back.get("osm_id", -1)) == 1234 and bool(back.get("covered", false)))
	# Copies saved by the old parser are dropped on the way in; the file is not touched.
	var lake_pts: Array = [[0, 0], [90, 0], [90, 60], [0, 60], [0, 0]]
	var cached := {"water": [
		{"points": lake_pts, "tags": {"natural": "water"}, "kind": "lake"},
		{"points": lake_pts.duplicate(true), "tags": {"natural": "water"}, "kind": "lake"},
		{"points": lake_pts.duplicate(true), "tags": {"natural": "water"}, "kind": "lake"},
	]}
	var read: Dictionary = BS.deserialize_payload(cached)
	_check("copies in a saved cache come back once",
		(read["water"] as Array).size() == 1 and (cached["water"] as Array).size() == 3)
	# The strip's mask: shut spans stay shut and the stations deep in a drawn area go.
	var sf := {"points": PackedVector2Array([Vector2(-60, 30), Vector2(150, 30)]), "modes": ["surface"]}
	var ss := PackedFloat32Array()
	for k in 22:
		ss.append(float(k) * 10.0)
	var spts := PackedVector2Array()
	for k in 22:
		spts.append(Vector2(-60.0 + float(k) * 10.0, 30.0))
	var smask := StreamNetwork.surface_mask(sf, ss)
	var area := OsmWaterClean.area_record(PackedVector2Array([Vector2(1, 1), Vector2(89, 1), Vector2(89, 59), Vector2(1, 59)]))
	var cut := OsmWaterClean.mask_inside_areas(smask, spts, [area])
	_check("a stream through a lake is left out inside it, one station past the bank",
		cut[6] == 1 and cut[7] == 1 and cut[8] == 0 and cut[13] == 0 and cut[14] == 1 and cut[15] == 1 and cut[0] == 1,
		str(Array(cut)))


# ---------------------------------------------------------------------------

## Polyline length.
func _len(pts: PackedVector2Array) -> float:
	return StreamNetwork.polyline_length(pts)


## Largest distance of any point of `pts` from the polyline `line`.
func _max_off(pts: PackedVector2Array, line: PackedVector2Array) -> float:
	var m := 0.0
	for p in pts:
		m = maxf(m, float(StreamNetwork.nearest_on_line(line, p)["dist"]))
	return m


func _test_curves() -> void:
	# A zig-zag the way OSM digitises a desert wash: long straight runs.
	var zig := PackedVector2Array([Vector2(0, 0), Vector2(300, 80), Vector2(520, -60),
		Vector2(900, 40), Vector2(1200, -30)])
	var ident := StreamCurve.curve(zig, 0.0, 0.0, 80.0, 7)
	_check("curve: zero knobs return the waypoints", ident["points"] == zig)
	_check("curve: zero knobs map spans 1:1", (ident["seg"] as PackedInt32Array).size() == zig.size() - 1)

	var sm := StreamCurve.curve(zig, 1.0, 0.0, 80.0, 7)
	var smp: PackedVector2Array = sm["points"]
	var vtx: PackedInt32Array = sm["vtx"]
	var through := true
	for i in zig.size():
		if smp[vtx[i]].distance_to(zig[i]) > 1e-3:
			through = false
	_check("smoothing passes through every waypoint", through)
	# Rounded: the heading change between consecutive steps stays small
	# (the straight polyline turns 30+ degrees in one step at each vertex).
	var worst := 0.0
	for i in range(1, smp.size() - 1):
		var a := (smp[i] - smp[i - 1]).normalized()
		var b := (smp[i + 1] - smp[i]).normalized()
		worst = maxf(worst, rad_to_deg(a.angle_to(b)))
	_check("smoothing rounds the corners (<8 deg per 2 m step)", worst < 8.0, "worst %.1f" % worst)
	var seg: PackedInt32Array = sm["seg"]
	var mono := seg.size() == smp.size() - 1
	for i in range(1, seg.size()):
		if seg[i] < seg[i - 1]:
			mono = false
	_check("smoothed spans map to waypoint spans in order", mono)

	# Meander: the sine-generated curve is longer than its valley by ~1/J0(w).
	var lam := StreamCurve.wavelength_for_width(7.0)
	_check("wavelength ~11 widths", _near(lam, 77.0, 0.01))
	var straight := PackedVector2Array([Vector2(0, 0), Vector2(2000, 0)])
	var mid := StreamCurve.curve(straight, 0.0, 0.5, lam, 3)
	var hi := StreamCurve.curve(straight, 0.0, 1.0, lam, 3)
	var l_mid := _len(mid["points"])
	var l_hi := _len(hi["points"])
	var want_mid := 2000.0 / StreamCurve.bessel_j0(0.5 * StreamCurve.OMEGA_MAX)
	_check("meander 0.5 lengthens the channel about 1/J0(w)",
		l_mid > 2000.0 * 1.12 and l_mid < want_mid * 1.12, "%.0f m vs %.0f" % [l_mid, want_mid])
	_check("more meander, more sinuous", l_hi > l_mid * 1.4, "%.0f vs %.0f" % [l_hi, l_mid])
	var mp: PackedVector2Array = hi["points"]
	_check("meander starts on the first waypoint", mp[0].distance_to(straight[0]) < 1e-3)
	_check("meander ends on the last waypoint", mp[mp.size() - 1].distance_to(straight[1]) < 1e-3)
	var off := _max_off(mp, straight)
	_check("meander swings across the valley (> 0.3 wavelength)", off > lam * 0.3, "%.1f m" % off)
	# Goosenecks at w ~115 deg swing about one valley wavelength either side.
	_check("meander stays within 1.3 wavelengths of the valley", off < lam * 1.3, "%.1f m" % off)
	var again := StreamCurve.curve(straight, 0.0, 1.0, lam, 3)
	_check("meander is deterministic", again["points"] == hi["points"])
	var other := StreamCurve.curve(straight, 0.0, 1.0, lam, 4)
	_check("another stream bends differently", other["points"] != hi["points"])
	# Culvert span (vertices 1..2) stays on the straight line.
	var three := PackedVector2Array([Vector2(0, 0), Vector2(800, 0), Vector2(900, 0), Vector2(1800, 0)])
	var cv := StreamCurve.curve(three, 0.0, 1.0, lam, 5, PackedVector2Array(), [Vector2i(1, 2)])
	var cvp: PackedVector2Array = cv["points"]
	var cseg: PackedInt32Array = cv["seg"]
	var culvert_off := 0.0
	for i in cseg.size():
		if cseg[i] == 1:
			culvert_off = maxf(culvert_off, absf(cvp[i].y))
	_check("a culvert span runs straight", culvert_off < 0.5, "%.2f m" % culvert_off)

	# Network: the map's meander curves both streams, the tributary still
	# drains into the main channel, the editor still sees the waypoints.
	var layer := WaterFeatureLayer.new()
	layer.set_setting("curve_meander", 0.8)
	var main_id := layer.add_stream(PackedVector2Array([Vector2(0, 0), Vector2(1500, 0)]), {"name": "Main"})
	var trib_id := layer.add_stream(PackedVector2Array([Vector2(700, 600), Vector2(700, 0)]), {"name": "Trib"})
	var feats := StreamNetwork.resolve([], layer)
	var by := {}
	for f in feats:
		by[(f as Dictionary)["id"]] = f
	var fm: Dictionary = by[main_id]
	_check("resolved feature keeps its waypoints", (fm["ctrl_points"] as PackedVector2Array).size() == 2)
	_check("resolved centreline is curved", (fm["points"] as PackedVector2Array).size() > 50)
	var links := StreamNetwork.drainage_links(feats)
	_check("tributary still drains into the curved main channel",
		str((links.get(trib_id, {}) as Dictionary).get("into", "")) == main_id)
	# A stream's own value wins over the map's; zero keeps it straight.
	layer.update_stream(main_id, {"meander": 0.0, "smooth": 0.0})
	var feats2 := StreamNetwork.resolve([], layer)
	var fm2: Dictionary = {}
	for f in feats2:
		if (f as Dictionary)["id"] == main_id:
			fm2 = f
	_check("a stream's own zero meander keeps it straight", (fm2["points"] as PackedVector2Array).size() == 2)
	layer.update_stream(main_id, {"meander": null, "smooth": null})
	_check("clearing the stream's own values falls back to the map", not layer.stream(main_id).has("meander"))


func _test_runoff() -> void:
	# Kirpich metric: 1000 m at 1 % -> 0.0195 * 1000^0.77 * 0.01^-0.385 = 23.4 min.
	_check("kirpich Tc pinned", _near(StreamRunoff.kirpich_tc_h(1000.0, 0.01) * 60.0, 23.45, 0.1),
		"%.2f min" % (StreamRunoff.kirpich_tc_h(1000.0, 0.01) * 60.0))
	_check("kirpich: steeper is faster", StreamRunoff.kirpich_tc_h(1000.0, 0.05) < StreamRunoff.kirpich_tc_h(1000.0, 0.01))
	_check("hack length: 1 sq mi -> 1.4 mi", _near(StreamRunoff.hack_length_m(StreamRunoff.MI2_M2), 1.4 * StreamRunoff.MI_M, 0.5))
	# Station Tc grows down a channel.
	var s_arr := PackedFloat32Array([0.0, 500.0, 1000.0, 2000.0])
	var g := PackedFloat32Array([110.0, 105.0, 100.0, 90.0])
	var area := PackedFloat32Array([1e4, 1e5, 5e5, 1e6])
	var tcs := StreamRunoff.station_tc_h(s_arr, g, g, area)
	_check("Tc grows downstream", tcs[3] > tcs[1] and tcs[1] >= tcs[0])
	# A constant rain's window mean is that rain, whatever the window.
	var const_rain := func(_h: float) -> float: return 12.0
	var pre := StreamRunoff.history_prefix(const_rain, 100.0, 40)
	_check("window mean of steady rain", _near(StreamRunoff.window_mean(pre, 1.3), 12.0, 1e-3))
	# Rain that started 30 min ago reaches a 1 h-Tc point at half strength.
	var started := func(h: float) -> float: return 10.0 if h >= 99.5 else 0.0
	var pre2 := StreamRunoff.history_prefix(started, 100.0, 40)
	_check("rising limb: half a Tc in, half the flow", _near(StreamRunoff.window_mean(pre2, 1.0), 5.0, 0.5),
		"%.2f" % StreamRunoff.window_mean(pre2, 1.0))
	_check("a short-Tc point is already full", _near(StreamRunoff.window_mean(pre2, 0.25), 10.0, 0.5))
	# history_prefix_values (rain sampled first, WaterNetwork.rain_mmh_series)
	# gives the same prefix bit for bit.
	var wavy := func(h: float) -> float: return maxf(0.0, 7.3 * sin(h * 1.7) + 1.1 * cos(h * 5.3))
	var vals := PackedFloat64Array()
	for k in 40:
		vals.append(float(wavy.call(100.0 - (float(k) + 0.5) * StreamRunoff.HISTORY_STEP_H)))
	_check("history prefix from sampled values is the same",
		StreamRunoff.history_prefix_values(vals) == StreamRunoff.history_prefix(wavy, 100.0, 40))
	# Storm hydrograph: 10 mm/h from 0 to 2 h at a 1 h-Tc point.
	_check("storm: rising", _near(StreamRunoff.storm_mean(0.0, 2.0, 10.0, 0.5, 1.0), 5.0, 1e-3))
	_check("storm: full", _near(StreamRunoff.storm_mean(0.0, 2.0, 10.0, 1.5, 1.0), 10.0, 1e-3))
	_check("storm: receding", _near(StreamRunoff.storm_mean(0.0, 2.0, 10.0, 2.5, 1.0), 5.0, 1e-3))
	_check("storm: gone", StreamRunoff.storm_mean(0.0, 2.0, 10.0, 3.1, 1.0) == 0.0)
	_check("storm: not yet", StreamRunoff.storm_mean(5.0, 6.0, 10.0, 4.0, 1.0) == 0.0)
	# A storm's water reaches a point 2 h down the channel only after 2 h.
	_check("storm travels: nothing before it arrives",
		StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 1.9, 2.0, 0.1) == 0.0)
	_check("storm travels: it arrives",
		StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 2.4, 2.0, 0.1) > 0.0)
	# Its volume is the storm's, however far it has travelled (spread or not).
	var vol := 0.0
	var t := 0.0
	while t < 6.0:
		vol += StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, t, 2.0, 0.1) * 0.01
		t += 0.01
	# What ran off is the storm less the ground's first 3 mm.
	_check("storm travels: volume kept", _near(vol, 60.0 * 0.25 - StreamRunoff.INITIAL_LOSS_MM, 0.3), "%.2f mm" % vol)
	# The delay: 3 mm at 60 mm/h is 3 min before anything runs off at all.
	_check("storm pulse: a delay before runoff",
		StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 0.04, 0.0, 0.1) == 0.0
		and StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 0.08, 0.0, 0.1) > 0.0)
	# The tail: after the rain the flow drains away, it does not stop dead.
	var at_end := StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 0.25, 0.0, 0.1)
	var later := StreamRunoff.storm_arrival_mean(0.0, 0.25, 60.0, 0.4, 0.0, 0.1)
	_check("storm pulse: a draining tail", later > 0.05 * at_end and later < at_end, "%.2f -> %.2f" % [at_end, later])
	# Rises smoothly: halfway up the rise it is below the full rate.
	_check("storm pulse: rises gradually",
		StreamRunoff.storm_arrival_mean(0.0, 1.0, 60.0, 0.15, 0.0, 0.2) < 60.0 * 0.7)
	# Weighted accumulation down a chain 0 -> 1 -> 2 (cell 1 rained on).
	var recv := PackedInt32Array([1, 2, -1])
	var order := PackedInt32Array([2, 1, 0])   # ascending: outlet first
	var acc := StreamRunoff.weighted_accumulate(recv, order, PackedFloat32Array([0.0, 1.0, 0.0]))
	_check("storm area flows downstream only", acc[0] == 0.0 and acc[1] == 1.0 and acc[2] == 1.0)
	# The sparse form (only cells downstream of the patch) equals the dense one
	# bit for bit on a real routed grid: a tilted valley with noise.
	var valley := func(x: float, z: float) -> float:
		return absf(x) * 0.08 - z * 0.02 + sin(x * 0.37) * 0.3 + cos(z * 0.29 + x * 0.11) * 0.25
	var grid := FlowRouting.analyze(valley, 80.0, 5.0, [])
	var gn := int(grid["n"])
	var src := PackedInt32Array()
	var wts := PackedFloat32Array()
	wts.resize(gn * gn)
	for r in range(4, 12):
		for c in range(6, 15):
			src.append(r * gn + c)
			wts[r * gn + c] = 1.0
	var dense := StreamRunoff.weighted_accumulate(grid["recv"], grid["order"], wts)
	var sparse := StreamRunoff.sparse_accumulate(grid["recv"],
		StreamRunoff.order_rank(grid["order"]), src)
	var same := dense.size() == sparse.size()
	var top := 0.0
	for i in dense.size():
		top = maxf(top, dense[i])
		if dense[i] != sparse[i]:
			same = false
	# The one-pass surface mask == mode_at station by station (with the mouth
	# rule), on a line with a culvert span in the middle.
	var mf := {"points": PackedVector2Array([Vector2(0, 0), Vector2(40, 0), Vector2(80, 0), Vector2(120, 0)]),
		"modes": ["surface", "culvert", "surface"]}
	var ms := PackedFloat32Array()
	for k in 61:
		ms.append(float(k) * 2.0)
	var mmask := StreamNetwork.surface_mask(mf, ms)
	var mok := true
	for i in ms.size():
		var want := StreamNetwork.mode_at(mf, ms[i]) == "surface"
		if not want and i > 0:
			want = StreamNetwork.mode_at(mf, maxf(ms[i] - 0.01, 0.0)) == "surface"
		if (mmask[i] == 1) != want:
			mok = false
	_check("surface mask == mode_at per station", mok and mmask[30] == 0 and mmask[0] == 1)
	_check("storm area: sparse accumulate == dense", same and top > 4.0, "same %s, max %.0f" % [same, top])
	# Dry between storms: the kind default goes, an authored base flow stays.
	var layer := WaterFeatureLayer.new()
	var a_id := layer.add_stream(PackedVector2Array([Vector2(0, 0), Vector2(100, 0)]), {"kind": "stream"})
	var b_id := layer.add_stream(PackedVector2Array([Vector2(0, 50), Vector2(100, 50)]), {"kind": "stream", "base_lps": 7.0})
	layer.set_setting("dry_between_storms", true)
	var by := {}
	for f in StreamNetwork.resolve([], layer):
		by[(f as Dictionary)["id"]] = f
	_check("dry: a default stream carries nothing", float((by[a_id] as Dictionary)["base_lps"]) == 0.0)
	_check("dry: an authored base flow stays", float((by[b_id] as Dictionary)["base_lps"]) == 7.0)


func _test_basins_erosion() -> void:
	# Shear on a 2 m bed, 2:1 banks, 0.5 m deep, 1 %: R = 1.5 / 4.236 m.
	var tau := StreamHydraulics.bed_shear_pa(2.0, 2.0, 0.5, 0.01)
	_check("bed shear by hand", _near(tau, 34.73, 0.1), "%.2f Pa" % tau)
	_check("erosion rate above critical", _near(StreamHydraulics.erosion_rate_mps(tau),
		StreamHydraulics.ERODE_KD * (tau - StreamHydraulics.ERODE_TAU_C_PA), 1e-9))
	_check("a trickle erodes nothing", StreamHydraulics.erosion_rate_mps(
		StreamHydraulics.bed_shear_pa(2.0, 2.0, 0.02, 0.005)) == 0.0)
	# An eroded profile sits deeper by the cut.
	var line := PackedVector2Array([Vector2(0, 0), Vector2(200, 0)])
	var slope_fn := func(x: float, _z: float) -> float: return 100.0 - 0.01 * x
	var ero := PackedFloat32Array()
	for _k in 22:
		ero.append(0.5)
	var p0 := ChannelProfile.compute(line, slope_fn, 0.7)
	var p1 := ChannelProfile.compute(line, slope_fn, 0.7, 6.0, NAN, ChannelProfile.STEP_M,
		ChannelProfile.SMOOTH_RADIUS_M, 0.0, ero)
	var b0: PackedFloat32Array = p0["bed"]
	var b1: PackedFloat32Array = p1["bed"]
	_check("erosion deepens the carved bed", _near(b0[50] - b1[50], 0.5, 0.05), "%.2f m" % (b0[50] - b1[50]))
	_check("an eroded bed still runs downhill", ChannelProfile.is_monotone(b1))
	var lay := WaterFeatureLayer.new()
	lay.erosion["ws_1"] = PackedFloat32Array([0.0, 0.25, 0.5])
	var lay2 := WaterFeatureLayer.new()
	lay2.deserialize(JSON.parse_string(JSON.stringify(lay.serialize())))
	_check("erosion is saved with the map", _near(lay2.erosion_of("ws_1")[2], 0.5, 1e-3))
	# 1-D pits: a dip at stations 3-4 under a rim of 4.7.
	var g := PackedFloat32Array([5.0, 4.9, 4.8, 4.0, 3.9, 4.7, 4.6, 4.5])
	var carved := PackedByteArray([1, 1, 1, 1, 1, 1, 1, 1])
	var pits := StreamBasins.find_pits(g, carved)
	_check("a dip along the channel is a pit", pits.size() == 1)
	if pits.size() == 1:
		var pit: Dictionary = pits[0]
		_check("the pit spills at its rim", _near(float(pit["spill_y"]), 4.7, 1e-4) and int(pit["i_low"]) == 4)
	_check("a channel running downhill has no pits",
		StreamBasins.find_pits(PackedFloat32Array([5.0, 4.8, 4.6, 4.4]), carved).is_empty())
	_check("uncarved stations are not pits",
		StreamBasins.find_pits(g, PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0])).is_empty())
	# 2-D fill of a paraboloid bowl z = r^2/100 - 1 to the rim z = 0 (R 10 m):
	# volume pi R^2 h / 2 = 157 m3.
	var bowl := func(x: float, z: float) -> float: return (x * x + z * z) / 100.0 - 1.0
	var fl := StreamBasins.flood(Vector2.ZERO, 0.0, bowl, 0.5, 30.0)
	_check("bowl fill is closed", not bool(fl["open"]))
	_check("bowl volume ~ pi R^2 h / 2", _near(float(fl["volume_m3"]), PI * 100.0 * 0.5, 157.0 * 0.05),
		"%.1f m3" % float(fl["volume_m3"]))
	_check("bowl level for half the volume is below the rim",
		StreamBasins.level_for_volume(fl["stage"], float(fl["volume_m3"]) * 0.5) < -0.1)
	var flat_low := func(_x: float, _z: float) -> float: return -1.0
	_check("a hollow that never closes is open", bool(StreamBasins.flood(Vector2.ZERO, 0.0, flat_low, 1.0, 20.0)["open"]))
	# A dam across the outlet keeps a fill from running out along a channel.
	var trench := func(x: float, z: float) -> float:
		return -1.0 if absf(z) < 2.0 and x > -10.0 else (x * x + z * z) / 100.0 - 1.0
	_check("an open trench leaks", bool(StreamBasins.flood(Vector2.ZERO, 0.0, trench, 0.5, 30.0)["open"]))
	_check("dammed at the spill it is closed", not bool(StreamBasins.flood(Vector2.ZERO, 0.0, trench, 0.5, 30.0,
		[[Vector2(9.5, -5.0), Vector2(9.5, 5.0)]])["open"]))
	# Fill and soak: 10 L/s fills a 157 m3 bowl, then it soaks away slowly.
	var v := 0.0
	var st: PackedVector3Array = fl["stage"]
	var cap := float(fl["volume_m3"])
	for _i in 300:
		v = StreamBasins.step_volume(v, 10.0, 0.1, st, cap)
	_check("inflow fills the basin to its capacity, no further", _near(v, cap, 1e-3))
	var v2 := StreamBasins.step_volume(v, 0.0, 1.0, st, cap)
	_check("without inflow it soaks away slowly", v2 < v and v2 > v * 0.9)


# ---------------------------------------------------------------------------
# F-044 slice 2: simulation levels and the saved drainage grid
# ---------------------------------------------------------------------------

func _test_sim_levels() -> void:
	var fids: Array = ["a", "b", "c"]
	var none := {}
	_check("unknown level reads as auto", StreamSimLevel.normalize("bogus") == "auto"
		and StreamSimLevel.normalize(null) == "auto" and StreamSimLevel.normalize(3) == "auto")
	_check("known levels keep their name", StreamSimLevel.normalize("mapped") == "mapped"
		and StreamSimLevel.normalize("live") == "live" and StreamSimLevel.normalize("auto") == "auto")
	_check("auto with nothing in use is all mapped", StreamSimLevel.live_set("auto", fids, none).is_empty())
	_check("mapped level is never live",
		StreamSimLevel.live_set("mapped", fids, {"in_use": true, "flow_view": true, "erosion": true,
			"storm_reach": {"a": true}, "player_basin": {"b": true}}).is_empty())
	var lv := StreamSimLevel.live_set("live", fids, none)
	_check("live level is everything, in full", lv.size() == 3
		and int(lv["a"]) == StreamSimLevel.SIM_FULL and int(lv["c"]) == StreamSimLevel.SIM_FULL)
	_check("a Water tool in use makes auto live everywhere",
		StreamSimLevel.live_set("auto", fids, {"in_use": true}).size() == 3)
	_check("the Flow view makes auto live everywhere",
		StreamSimLevel.live_set("auto", fids, {"flow_view": true}).size() == 3)
	_check("erosion makes auto live everywhere",
		StreamSimLevel.live_set("auto", fids, {"erosion": true}).size() == 3)
	var storm := StreamSimLevel.live_set("auto", fids, {"storm_reach": {"a": true}})
	_check("a storm makes only the streams it reaches live",
		storm.size() == 1 and int(storm["a"]) == StreamSimLevel.SIM_FULL)
	var basin := StreamSimLevel.live_set("auto", fids, {"player_basin": {"b": true}})
	_check("a player basin keeps only its basins live",
		basin.size() == 1 and int(basin["b"]) == StreamSimLevel.SIM_BASINS)
	var both := StreamSimLevel.live_set("auto", fids, {"storm_reach": {"b": true}, "player_basin": {"b": true, "c": true}})
	_check("a storm beats a player basin on the same stream",
		int(both["b"]) == StreamSimLevel.SIM_FULL and int(both["c"]) == StreamSimLevel.SIM_BASINS and not both.has("a"))
	_check("a stream that is not in the list is never live",
		StreamSimLevel.live_set("auto", ["a"], {"storm_reach": {"zz": true}}).is_empty())
	_check("basins: full keeps all, basins keeps the player's, none keeps nothing",
		StreamSimLevel.wants_basin(StreamSimLevel.SIM_FULL, false)
		and StreamSimLevel.wants_basin(StreamSimLevel.SIM_BASINS, true)
		and not StreamSimLevel.wants_basin(StreamSimLevel.SIM_BASINS, false)
		and not StreamSimLevel.wants_basin(StreamSimLevel.SIM_NONE, true))
	# Storm window: from the start to the end plus the longest channel's time and an hour.
	var tail := StreamRunoff.TC_MAX_H + 1.0
	_check("a storm is active inside its window and until its water has run down",
		StreamSimLevel.storm_active(10.0, 12.0, 11.0) and StreamSimLevel.storm_active(10.0, 12.0, 12.0 + tail - 0.01)
		and not StreamSimLevel.storm_active(10.0, 12.0, 9.99) and not StreamSimLevel.storm_active(10.0, 12.0, 12.0 + tail + 0.01)
		and not StreamSimLevel.storm_active(10.0, 12.0, NAN))
	_check("a storm reaches a stream when any station has area",
		StreamSimLevel.storm_reaches(PackedFloat32Array([0.0, 0.0, 5.0]))
		and not StreamSimLevel.storm_reaches(PackedFloat32Array([0.0, 0.0])) and not StreamSimLevel.storm_reaches(null))
	# Player-shaped hollows.
	_check("a 0.1 m edit makes a hollow the player's",
		StreamSimLevel.player_shaped(PackedFloat32Array([0.0, 0.0, -0.1])) and StreamSimLevel.player_shaped(PackedFloat32Array([0.2])))
	_check("a smaller edit or none does not",
		not StreamSimLevel.player_shaped(PackedFloat32Array([0.0, 0.05, -0.09])) and not StreamSimLevel.player_shaped(PackedFloat32Array()))
	# The mapped discharge.
	_check("mapped flow with no rain is the base flow", _near(StreamSimLevel.mapped_q_lps(3.0, 50000.0, 0.0), 3.0, 1e-6))
	_check("mapped flow is the rational method on the eased rain",
		_near(StreamSimLevel.mapped_q_lps(1.0, 10000.0, 10.0),
			1.0 + StreamHydraulics.runoff_m3s(10.0, 10000.0) * 1000.0, 1e-6))
	var last := -1.0
	var mono := true
	for r in [0.0, 1.0, 4.0, 12.0, 40.0]:
		var q := StreamSimLevel.mapped_q_lps(0.5, 20000.0, r)
		if q < last:
			mono = false
		last = q
	_check("mapped flow only grows with the rain", mono)
	# Easing: the rain of the last hour, from a history prefix (index k = 5 min x (k + 0.5) back).
	var steady := PackedFloat32Array([0.0])
	for _k in 24:
		steady.append(steady[steady.size() - 1] + 6.0)
	_check("steady rain eases to itself", _near(StreamSimLevel.eased_rain_mmh(steady), 6.0, 1e-4))
	var burst := PackedFloat32Array([0.0])
	for k in 24:
		burst.append(burst[burst.size() - 1] + (12.0 if k < 6 else 0.0))
	_check("half an hour of 12 mm/h eases to 6 over the hour", _near(StreamSimLevel.eased_rain_mmh(burst), 6.0, 1e-4))
	var dry := PackedFloat32Array([0.0])
	for _k in 24:
		dry.append(0.0)
	_check("a dry history eases to nothing", StreamSimLevel.eased_rain_mmh(dry) == 0.0
		and StreamSimLevel.eased_rain_mmh(PackedFloat32Array()) == 0.0)
	var mq := StreamSimLevel.mapped_qs(2.0, PackedFloat32Array([0.0, 1000.0, 4000.0]), 5, 8.0)
	_check("a mapped feature reads its catchment at each station, the last area past the end",
		mq.size() == 5 and _near(mq[0], 2.0, 1e-6) and mq[1] > mq[0] and mq[2] > mq[1] and _near(mq[4], mq[2], 1e-6))
	var bq := StreamSimLevel.mapped_qs(2.0, PackedFloat32Array(), 3, 8.0)
	_check("a feature with no catchment is its base flow", bq.size() == 3 and _near(bq[1], 2.0, 1e-6))
	_check("flow_moved: never meshed, a wet or dry change, a big move, and a small one",
		StreamSimLevel.flow_moved(-1.0, 5.0, 0.35, 0.5)
		and StreamSimLevel.flow_moved(0.2, 3.0, 0.35, 0.5) and StreamSimLevel.flow_moved(3.0, 0.1, 0.35, 0.5)
		and StreamSimLevel.flow_moved(10.0, 14.0, 0.35, 0.5)
		and not StreamSimLevel.flow_moved(10.0, 13.0, 0.35, 0.5) and not StreamSimLevel.flow_moved(0.1, 0.2, 0.35, 0.5))
	# The setting.
	var lay := WaterFeatureLayer.new()
	_check("the default level is auto", str(lay.setting("sim_level")) == "auto")
	lay.set_setting("sim_level", "live")
	var lay2 := WaterFeatureLayer.new()
	lay2.deserialize(JSON.parse_string(JSON.stringify(lay.serialize())))
	_check("the level is saved with the map", StreamSimLevel.normalize(lay2.setting("sim_level")) == "live")
	lay2.set_setting("sim_level", "something odd")
	_check("an unknown saved level reads as auto", StreamSimLevel.normalize(lay2.setting("sim_level")) == "auto")
	_check("the level has plain words", StreamSimLevel.label_of("auto") == "Auto"
		and StreamSimLevel.label_of("mapped") == "Simple" and StreamSimLevel.label_of("live") == "Full")


## A coarse-grid sampler (no height function, so the drainage can be keyed): a
## shallow valley with a bowl in it.
func _grid_sampler() -> WaterGroundSampler:
	var s := WaterGroundSampler.new()
	var res := 17
	s.coarse_res = res
	s.coarse_extent_m = 320.0
	s.center_elev = 0.0
	s.coarse.resize(res * res)
	for j in res:
		for i in res:
			var x := (float(i) / float(res - 1) - 0.5) * 320.0
			var z := (float(j) / float(res - 1) - 0.5) * 320.0
			s.coarse[j * res + i] = 40.0 - 0.05 * z + 0.0004 * x * x
	return s


func _test_drainage_cache() -> void:
	var folder := "user://test_drainage_cache_%d" % Time.get_ticks_usec()
	DrainageCache.dir_override = folder
	var half := 120.0
	var cell := 6.0
	var lines: Array = [PackedVector2Array([Vector2(0, -100), Vector2(0, 100)])]
	var base := _grid_sampler()
	var key := DrainageCache.key_for(base, half, cell, lines)
	_check("a grid sampler has a 32 character key", key.length() == DrainageCache.KEY_LEN)
	_check("the same inputs give the same key", DrainageCache.key_for(_grid_sampler(), half, cell, lines) == key)
	_check("a sampler made from a function is never cached",
		DrainageCache.key_for(WaterGroundSampler.from_fn(func(_x: float, _z: float) -> float: return 0.0), half, cell, lines).is_empty())
	_check("the half extent changes the key", DrainageCache.key_for(base, half + 6.0, cell, lines) != key)
	_check("the cell size changes the key", DrainageCache.key_for(base, half, cell + 1.0, lines) != key)
	_check("the burn lines change the key",
		DrainageCache.key_for(base, half, cell, []) != key
		and DrainageCache.key_for(base, half, cell, [PackedVector2Array([Vector2(0, -100), Vector2(1, 100)])]) != key)
	var s2 := _grid_sampler()
	s2.coarse[40] += 0.01
	_check("one coarse height changes the key", DrainageCache.key_for(s2, half, cell, lines) != key)
	var s3 := _grid_sampler()
	s3.center_elev = 1.0
	_check("the centre elevation changes the key", DrainageCache.key_for(s3, half, cell, lines) != key)
	var s4 := _grid_sampler()
	s4.flat_y = 2.0
	_check("the flat height changes the key", DrainageCache.key_for(s4, half, cell, lines) != key)
	var s5 := _grid_sampler()
	s5.detail = PackedFloat32Array([1.0, 2.0, 3.0, 4.0])
	s5.detail_cols = 2
	s5.detail_rows = 2
	s5.detail_extent_m = 50.0
	var key5 := DrainageCache.key_for(s5, half, cell, lines)
	_check("a detail grid changes the key", key5 != key)
	s5.detail[2] = 3.5
	_check("one detail height changes the key", DrainageCache.key_for(s5, half, cell, lines) != key5)
	var s6 := _grid_sampler()
	s6.roofs = [{"a": 1, "b": [1.0, 2.0]}]
	var key6 := DrainageCache.key_for(s6, half, cell, lines)
	var s7 := _grid_sampler()
	var rd := {}
	rd["b"] = [1.0, 2.0]
	rd["a"] = 1
	s7.roofs = [rd]
	_check("openings change the key, in any dictionary order", key6 != key and DrainageCache.key_for(s7, half, cell, lines) == key6)
	# Tile layers: a tile changes the key, the order tiles were made in does not.
	var s8 := _grid_sampler()
	var t8 := TerrainEditTiles.new()
	t8.set_delta_sample(3, 3, 0.5)
	t8.set_delta_sample(200, 40, -0.4)
	s8.layers = [t8]
	var key8 := DrainageCache.key_for(s8, half, cell, lines)
	var s9 := _grid_sampler()
	var t9 := TerrainEditTiles.new()
	t9.set_delta_sample(200, 40, -0.4)
	t9.set_delta_sample(3, 3, 0.5)
	s9.layers = [t9]
	_check("a tile layer changes the key", key8 != key)
	_check("the order the tiles were edited in does not", DrainageCache.key_for(s9, half, cell, lines) == key8)
	t9.set_delta_sample(3, 3, 0.6)
	_check("a tile's data changes the key", DrainageCache.key_for(s9, half, cell, lines) != key8)
	# The real analysis, on the grid sampler, through the file.
	var fresh := FlowRouting.analyze(Callable(base, "surface_at"), half, cell, lines)
	fresh["rank"] = StreamRunoff.order_rank(fresh["order"])
	var bytes := DrainageCache.encode(key, fresh)
	var back := DrainageCache.decode(bytes, key)
	_check("a grid survives the file byte for byte",
		not back.is_empty() and back["filled"] == fresh["filled"] and back["recv"] == fresh["recv"]
		and back["acc"] == fresh["acc"] and back["order"] == fresh["order"] and int(back["n"]) == int(fresh["n"])
		and float(back["cell_m"]) == float(fresh["cell_m"]) and float(back["half_m"]) == float(fresh["half_m"]))
	_check("a file is not read under another key", DrainageCache.decode(bytes, "0".repeat(32)).is_empty())
	_check("a truncated file is rejected", DrainageCache.decode(bytes.slice(0, bytes.size() - 40), key).is_empty()
		and DrainageCache.decode(bytes.slice(0, 20), key).is_empty() and DrainageCache.decode(PackedByteArray(), key).is_empty())
	var bad := bytes.duplicate()
	bad[bad.size() - 5] = (bad[bad.size() - 5] + 1) % 256
	_check("a damaged payload is rejected", DrainageCache.decode(bad, key).is_empty())
	var bad2 := bytes.duplicate()
	bad2[0] = 0x58
	var bad3 := bytes.duplicate()
	bad3[4] = (bad3[4] + 1) % 256
	_check("a wrong magic or version is rejected", DrainageCache.decode(bad2, key).is_empty() and DrainageCache.decode(bad3, key).is_empty())
	# Reading and writing on disk, pruning to three per site.
	var token := DrainageCache.site_token(48.4321, -122.1234)
	var other := DrainageCache.site_token(48.4321, -122.1226)
	_check("nothing is cached before a write", DrainageCache.read(token, key).is_empty())
	_check("a grid is written", DrainageCache.write(token, key, fresh))
	var disk := DrainageCache.read(token, key)
	_check("a grid read back from disk has its rank and matches",
		not disk.is_empty() and disk["recv"] == fresh["recv"] and disk["rank"] == fresh["rank"] and disk["acc"] == fresh["acc"])
	DrainageCache.write(other, key, fresh)
	var keys: Array = [key]
	for k in 4:
		var kk := "%032x" % (k + 1)
		keys.append(kk)
		DrainageCache.write(token, kk, fresh)
		OS.delay_msec(1100)
	_check("only the newest three files of a site are kept", DrainageCache.site_files(token).size() == DrainageCache.KEEP)
	_check("the file just written is kept", FileAccess.file_exists(DrainageCache.path_for(token, keys[keys.size() - 1])))
	_check("another site's files are left alone", DrainageCache.site_files(other).size() == 1
		and not DrainageCache.read(other, key).is_empty())
	DrainageCache.invalidate_site(48.4321, -122.1234)
	_check("the cache reset drops one site's files and not the other's",
		DrainageCache.site_files(token).is_empty() and DrainageCache.site_files(other).size() == 1)
	# The worker's job: from the file == from the analysis.
	var job := {"sampler": base, "half": half, "lines": lines, "min_area": 800.0, "cache": {"token": token}}
	var first: Dictionary = WaterNetwork._drainage_job(job)
	var second: Dictionary = WaterNetwork._drainage_job(job)
	_check("the first run analyses and the second reads the file",
		int(first["from_disk_ms"]) < 0 and int(second["from_disk_ms"]) >= 0)
	var g1: Dictionary = first["grid"]
	var g2: Dictionary = second["grid"]
	_check("a cached drainage job gives the same grid and channels as a fresh one",
		g1["recv"] == g2["recv"] and g1["acc"] == g2["acc"] and g1["filled"] == g2["filled"]
		and g1["order"] == g2["order"] and g1["rank"] == g2["rank"] and (first["channels"] as Array).size() == (second["channels"] as Array).size())
	var plain: Dictionary = WaterNetwork._drainage_job({"sampler": base, "half": half, "lines": lines, "min_area": 800.0})
	_check("a job with no cache folder analyses and writes nothing",
		int(plain["from_disk_ms"]) < 0 and (plain["grid"] as Dictionary)["recv"] == g1["recv"])
	var d := DirAccess.open(folder)
	if d != null:
		d.list_dir_begin()
		var fn := d.get_next()
		while fn != "":
			DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/%s" % [folder, fn]))
			fn = d.get_next()
		d.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))
	DrainageCache.dir_override = ""
