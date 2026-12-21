extends SceneTree

## Offline selftest for the city's map data (F-058 phase 1): the Overpass text
## and what is kept of an answer, ramps joining the v6 roads (and nothing at all
## changing with them off), road names, the world's file, and the service and
## runtime with no network. Fixtures are made up, round 48.4321, -122.1234.
##
## Run: Godot.exe.exe --headless --path . --script core/city/city_selftest.gd
##      (--import first: the City* files are class_names)

const EXPECTED_CHECKS := 81

const LAT := 48.4321
const LON := -122.1234
const TMP := "user://city_selftest_tmp"
const SERVICE := preload("res://core/city/city_osm_service.gd")
const BUILDINGS := preload("res://core/terrain/building_service.gd")

var _fails := 0
var _checks := 0


## Stands in for TerrainLoader: counts how often the roads were asked for again.
class FakeLoader extends Node:
	var moved := 0

	func on_city_roads_changed() -> void:
		moved += 1


func _check(name: String, cond: bool, detail: String = "") -> void:
	_checks += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [name, detail])


func _initialize() -> void:
	_test_query()
	_test_streets()
	_test_grid()
	_test_bad_answers()
	_test_vertices_meet()
	_test_rules()
	_test_merge()
	_test_graph()
	_test_layer()
	_test_file()
	_test_wiring()
	await process_frame
	await _test_service()
	await _test_runtime()
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		push_error("FAIL: ran %d checks, expected %d (a test function stopped early?)" % [_checks, EXPECTED_CHECKS])
	print("city_selftest: %d checks, %s" % [_checks, "PASS" if _fails == 0 else "%d FAILURE(S)" % _fails])
	quit(0 if _fails == 0 else 1)


# --- fixtures ---------------------------------------------------------------------

## A point `x` m east and `z` m south of the fixture's centre.
func _ll(x: float, z: float) -> Dictionary:
	return {"lat": LAT - z / 111320.0, "lon": LON + x / (111320.0 * cos(deg_to_rad(LAT)))}


func _way(id: int, pts: Array, tags: Dictionary) -> Dictionary:
	var g: Array = []
	for p: Array in pts:
		g.append(_ll(p[0], p[1]))
	return {"type": "way", "id": id, "tags": tags, "geometry": g}


func _node(id: int, x: float, z: float, tags: Dictionary) -> Dictionary:
	var d := _ll(x, z)
	d.merge({"type": "node", "id": id, "tags": tags})
	return d


func _streets_doc() -> Dictionary:
	return {"elements": [
		_way(11, [[0, 0], [60, 20], [120, 80]], {"highway": "motorway_link", "oneway": "yes", "lanes": "2", "note": "x"}),
		_way(12, [[120, 80], [160, 140]], {"highway": "trunk_link"}),
		_way(13, [[0, 50], [40, 50], [80, 50]], {"power": "minor_line", "voltage": "12000"}),
		_way(14, [[200, 0], [228, 0], [228, 15], [200, 15], [200, 0]], {"leisure": "pitch", "sport": "basketball"}),
		_way(15, [[-300, 0], [300, 0]], {"railway": "rail", "gauge": "1435"}),
		_way(16, [[5, 5]], {"highway": "primary_link"}),
		_way(17, [[0, 0], [1, 1]], {"highway": "residential"}),
		{"type": "relation", "id": 18, "tags": {"leisure": "pitch", "sport": "tennis"}, "members": [
			{"type": "way", "role": "outer", "geometry": [_ll(0, 0), _ll(20, 0), _ll(20, 30), _ll(0, 0)]},
			{"type": "way", "role": "inner", "geometry": [_ll(5, 5), _ll(6, 5), _ll(6, 6), _ll(5, 5)]}]},
		_node(101, 10, 10, {"highway": "street_lamp", "support": "pole"}),
		_node(102, 40, 50, {"power": "pole"}),
		_node(103, 80, 50, {"power": "pole", "highway": "street_lamp"}),
		_node(102, 40, 50, {"power": "pole"}),
		_node(104, 0, 0, {"highway": "traffic_signals"}),
		_node(105, 3, 3, {"highway": "stop", "direction": "forward"}),
		_node(106, 3, 9, {"highway": "bus_stop"}),
		_node(107, 3, 9, {}),
	]}


func _streets_pack() -> Dictionary:
	return CityOsmParse.parse(CityOsmParse.STREETS, _streets_doc(), LAT, LON)["pack"]


## A v6-shaped payload whose second road ends where the first ramp starts.
func _raw() -> Dictionary:
	var at := CityOsmParse.local_m(LAT, LON, LAT, LON)
	return {"roads": [
		{"points": PackedVector2Array([Vector2(-200, 0), at]), "half_width_m": 8.0, "highway_type": "motorway",
			"tags": {"highway": "motorway"}},
		{"points": PackedVector2Array([Vector2(0, -90), at, Vector2(0, 90)]), "half_width_m": 4.0,
			"highway_type": "residential", "tags": {"highway": "residential"}}],
		"buildings": [{"idx": 0}]}


# --- the packs --------------------------------------------------------------------

func _test_query() -> void:
	var box := GeoMath.bbox_for(LAT, LON, 1000.0)
	var s := CityOsmParse.query(CityOsmParse.STREETS, box)
	var g := CityOsmParse.query(CityOsmParse.GRID, box)
	_check("streets asks for ramps, lamps, poles, pitches and rail", s.contains("_link$") and s.contains("street_lamp")
		and s.contains('"power"="pole"') and s.contains('"leisure"="pitch"') and s.contains('"railway"="rail"'))
	_check("grid asks for lines, towers and substations", g.contains('"power"="line"') and g.contains('"power"="tower"')
		and g.contains('"power"="substation"'))
	for q: String in [s, g]:
		_check("brackets balance", q.count("(") == q.count(")") and q.count("[") == q.count("]") and q.count('"') % 2 == 0)
	_check("the box is south, west, north, east", s.contains("(%f,%f,%f,%f)" % [box["south"], box["west"], box["north"], box["east"]]))
	_check("streets does not ask for the lines of the wider grid", not s.contains('"power"="line"'))


func _test_streets() -> void:
	var out := CityOsmParse.parse(CityOsmParse.STREETS, _streets_doc(), LAT, LON)
	var p: Dictionary = out["pack"]
	_check("streets parse", bool(out["ok"]) and CityOsmParse.is_pack(p, CityOsmParse.STREETS))
	_check("two ramps: one with a single point and a plain street are left out", CityOsmParse.count(p, "links") == 2)
	_check("ids, points and tags", int(p["links"][0]["id"]) == 11 and (p["links"][0]["points"] as PackedVector2Array).size() == 3
		and str(p["links"][0]["tags"]["lanes"]) == "2")
	_check("tags nobody uses are dropped", not (p["links"][0]["tags"] as Dictionary).has("note"))
	_check("points are metres, east and south positive",
		((p["links"][0]["points"] as PackedVector2Array)[2]).distance_to(Vector2(120, 80)) < 1.0)
	_check("minor lines and rail", CityOsmParse.count(p, "minor_lines") == 1 and CityOsmParse.count(p, "rail") == 1)
	_check("a pitch way and a pitch relation's outer ring", CityOsmParse.count(p, "pitches") == 2
		and str(p["pitches"][1]["tags"]["sport"]) == "tennis")
	_check("lamps, with a pole that carries one counted as both", CityOsmParse.count(p, "lamps") == 2
		and CityOsmParse.count(p, "poles") == 2)
	_check("a node sent twice is kept once", (p["poles"]["id"] as PackedInt64Array) == PackedInt64Array([102, 103]))
	_check("signals and stop signs, not bus stops", CityOsmParse.count(p, "junctions") == 2)
	_check("node tags by index", str(p["junctions"]["tags"][1]["direction"]) == "forward")
	_check("the summary carries counts and no coordinates", CityOsmParse.summary(p).begins_with("links 2")
		and not CityOsmParse.summary(p).contains("48.4"))
	_check("parsing twice gives the same pack", var_to_str(p) == var_to_str(_streets_pack()))
	_check("a pack of one kind is not the other", not CityOsmParse.is_pack(p, CityOsmParse.GRID))


func _test_grid() -> void:
	var out := CityOsmParse.parse(CityOsmParse.GRID, {"elements": [
		_way(21, [[-5000, 0], [5000, 0]], {"power": "line", "voltage": "230000", "cables": "3", "operator": "Made Up Power"}),
		_way(22, [[0, 0], [50, 0], [50, 50], [0, 0]], {"power": "substation", "voltage": "230000;69000"}),
		_way(23, [[0, 0], [50, 0]], {"power": "minor_line"}),
		_node(201, 0, 0, {"power": "tower", "structure": "lattice"}),
		_node(202, 0, 0, {"power": "transformer"}),
		_node(203, 400, 0, {"power": "pole"})]}, LAT, LON)
	var p: Dictionary = out["pack"]
	_check("grid parse", bool(out["ok"]) and CityOsmParse.is_pack(p, CityOsmParse.GRID))
	_check("lines keep voltage, cables and operator", CityOsmParse.count(p, "lines") == 1
		and str(p["lines"][0]["tags"]["voltage"]) == "230000" and str(p["lines"][0]["tags"]["operator"]) == "Made Up Power")
	_check("one substation", CityOsmParse.count(p, "substations") == 1)
	_check("towers and line poles, not transformers", CityOsmParse.count(p, "towers") == 2)


func _test_bad_answers() -> void:
	var half := _streets_doc()
	half["remark"] = "runtime error: Query timed out"
	var r := CityOsmParse.parse(CityOsmParse.STREETS, half, LAT, LON)
	_check("an answer Overpass gave up on is a failure", not bool(r["ok"]) and str(r["reason"]) == "timeout"
		and (r["pack"] as Dictionary).is_empty())
	_check("nonsense is a failure", not bool(CityOsmParse.parse(CityOsmParse.STREETS, null, LAT, LON)["ok"])
		and not bool(CityOsmParse.parse(CityOsmParse.STREETS, {"elements": 3}, LAT, LON)["ok"])
		and not bool(CityOsmParse.parse("other", {"elements": []}, LAT, LON)["ok"]))
	var none := CityOsmParse.parse(CityOsmParse.STREETS, {"elements": []}, LAT, LON)
	_check("a town with nothing in it is an answer", bool(none["ok"]) and CityOsmParse.is_pack(none["pack"], CityOsmParse.STREETS))
	var odd := CityOsmParse.parse(CityOsmParse.STREETS, {"elements": [7, {"type": "way"}, {"type": "node", "id": 1,
		"tags": {"highway": "street_lamp"}}, {"type": "relation", "tags": {"leisure": "pitch"}}]}, LAT, LON)
	_check("broken pieces are skipped", bool(odd["ok"]) and CityOsmParse.count(odd["pack"], "lamps") == 0)


## A ramp's vertices come out exactly as BuildingService's do for the same nodes,
## or the road graph would not join them.
func _test_vertices_meet() -> void:
	var elements: Array = []
	var refs: Array = []
	var geo: Array = []
	for i in 12:
		var ll := _ll(37.13 * float(i) - 190.0, 11.07 * float(i * i) - 333.0)
		elements.append({"type": "node", "id": 900 + i, "lat": ll["lat"], "lon": ll["lon"]})
		refs.append(900 + i)
		geo.append(ll)
	elements.append({"type": "way", "id": 1, "nodes": refs, "tags": {"highway": "motorway"}})
	var v6: Dictionary = BUILDINGS._parse_overpass({"elements": elements}, LAT, LON, false)
	var ours := CityOsmParse.parse(CityOsmParse.STREETS, {"elements": [
		{"type": "way", "id": 2, "geometry": geo, "tags": {"highway": "motorway_link"}}]}, LAT, LON)
	var a: PackedVector2Array = v6["roads"][0]["points"]
	var b: PackedVector2Array = ours["pack"]["links"][0]["points"]
	_check("the same nodes give the same vertices, bit for bit", a.size() == 12 and a == b)


# --- the rules --------------------------------------------------------------------

func _test_rules() -> void:
	var ramps := CityRules.ramp_roads(_streets_pack()["links"])
	_check("ramps are road records", ramps.size() == 2 and str(ramps[0]["highway_type"]) == "motorway_link"
		and int(ramps[0]["id"]) == 11 and ramps[0]["points"] is PackedVector2Array)
	_check("two lanes and shoulders", is_equal_approx(float(ramps[0]["half_width_m"]), (2.0 * 3.66 + 3.0) * 0.5))
	_check("one lane when nothing is said", is_equal_approx(float(ramps[1]["half_width_m"]), (3.66 + 3.0) * 0.5))
	_check("a mapped width wins", is_equal_approx(CityRules.ramp_half_width({"width": "9 m", "lanes": "1"}), 4.5))
	_check("a silly lane count is held", CityRules.ramp_half_width({"lanes": "99"}) < 13.0
		and CityRules.ramp_half_width({"lanes": "none"}) > 3.0)
	var roads: Array = _raw()["roads"]
	_check("a road with an OSM id is named by it", CityRules.road_id(ramps[0]) == "w11")
	var g0 := CityRules.road_id(roads[0])
	_check("one without is named by its shape", g0.begins_with("g") and g0 != CityRules.road_id(roads[1]))
	var other := (roads[0] as Dictionary).duplicate(true)
	other["tags"]["name"] = "Renamed"
	_check("a new tag does not rename it", CityRules.road_id(other) == g0)
	other["highway_type"] = "trunk"
	_check("two roads with the same ends and another class differ", CityRules.road_id(other) != g0)
	var bent := (roads[0] as Dictionary).duplicate(true)
	bent["points"] = PackedVector2Array([Vector2(-200, 0), Vector2(-90, 30), (roads[0]["points"] as PackedVector2Array)[1]])
	_check("and so do two between the same ends with another shape", CityRules.road_id(bent) != g0)
	var rev := CityRules.ramps_rev(ramps)
	_check("the ramps have a name, the same each time", not rev.is_empty()
		and rev == CityRules.ramps_rev(CityRules.ramp_roads(_streets_pack()["links"])))
	ramps[0]["half_width_m"] = float(ramps[0]["half_width_m"]) + 0.5
	_check("a change of width alone moves it", CityRules.ramps_rev(ramps) != rev)
	_check("no ramps, no name", CityRules.ramps_rev([]).is_empty())


func _test_merge() -> void:
	var raw := _raw()
	var before := var_to_str(raw)
	var ramps := CityRules.ramp_roads(_streets_pack()["links"])
	_check("no ramps: the very same payload", is_same(CityRules.with_ramps(raw, []), raw))
	var on := CityRules.with_ramps(raw, ramps)
	_check("ramps come after the mapped roads", (on["roads"] as Array).size() == 4
		and is_same(on["roads"][0], raw["roads"][0]) and int(on["roads"][2]["id"]) == 11)
	_check("the ground is levelled for the mapped roads only", CityRules.without_ramps(on["roads"]) == raw["roads"])
	_check("the payload given is untouched", var_to_str(raw) == before)
	_check("the rest is shared", is_same(on["buildings"], raw["buildings"]))
	_check("merging twice gives the same list", var_to_str(on["roads"]) == var_to_str(CityRules.with_ramps(raw, ramps)["roads"]))
	_check("a ramp already there is not doubled", is_same(CityRules.with_ramps(on, ramps), on))
	var no_id := raw.duplicate(true)
	var same := (ramps[0] as Dictionary).duplicate(true)
	same.erase("id")
	(no_id["roads"] as Array).append(same)
	_check("nor one known only by its shape", (CityRules.with_ramps(no_id, ramps)["roads"] as Array).size() == 4)
	_check("an empty payload stays empty", CityRules.with_ramps({}, ramps).is_empty())
	var moved := OsmRegistration.offset_payload(on, 10.0, 0.0)
	_check("ramps slide with the map's own shift", is_equal_approx(
		(moved["roads"][2]["points"] as PackedVector2Array)[0].x, (on["roads"][2]["points"] as PackedVector2Array)[0].x + 10.0))


func _test_graph() -> void:
	var raw := _raw()
	var ramps := CityRules.ramp_roads(_streets_pack()["links"])
	var on := CityRules.with_ramps(raw, ramps)
	var opts := {"centre": Vector2.ZERO, "half": 1000.0, "mode": "car"}
	var g0 := RoadGraph.build(raw["roads"], opts)
	var g1 := RoadGraph.build(on["roads"], opts)
	_check("the road graph's name moves with ramps, and not without",
		RoadGraph.payload_signature(on["roads"]) != RoadGraph.payload_signature(raw["roads"])
		and RoadGraph.payload_signature(CityRules.with_ramps(raw, [])["roads"]) == RoadGraph.payload_signature(raw["roads"]))
	_check("cars can use the ramps", g1.edge_count() > g0.edge_count()
		and g1.nearest_edge(Vector2(140, 110), 5.0).size() > 0)
	# Two ramps, four different points; the first is the road's own, so three are new.
	_check("a ramp joins the road where it leaves it", g1.node_count() == g0.node_count() + 3,
		"%d, %d" % [g0.node_count(), g1.node_count()])
	var foot := RoadGraph.build(on["roads"], {"centre": Vector2.ZERO, "half": 1000.0, "mode": "foot"})
	_check("nobody walks up a ramp", foot.nearest_edge(Vector2(140, 110), 5.0).is_empty())


# --- the world's file -------------------------------------------------------------

func _test_layer() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var p := TMP + "/city.json"
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string('{"v": 1, "own": [{"id": "y1"}], "reach_m": 3000}')
	f.close()
	var l := CityLayer.new()
	_check("a world with no file and no stamp: off", not l.is_on(CityLayer.STREETS))
	l.load_from(p)
	_check("a file that does not say keeps the default", not l.is_on(CityLayer.STREETS))
	l.defaults_on = true
	_check("a world made since starts on", l.is_on(CityLayer.STREETS))
	l.set_on(CityLayer.STREETS, false)
	var l2 := CityLayer.new()
	l2.defaults_on = true
	l2.load_from(p)
	_check("switched off is remembered over the default", not l2.is_on(CityLayer.STREETS))
	_check("keys of a newer build are kept", l2.serialize().has("own") and int(l2.serialize()["reach_m"]) == 3000)
	l2.set_on("nonsense", true)
	_check("an unknown switch is not written", not l2.serialize().has("nonsense"))
	f = FileAccess.open(p, FileAccess.WRITE)
	f.store_string("[1, 2]")
	f.close()
	l2.load_from(p)
	_check("a file of the wrong shape: the defaults", l2.is_on(CityLayer.STREETS) and l2.serialize().size() == 1)
	_check("one file per world", CityLayer.path_for(LAT, LON).get_file().begins_with("city"))


func _test_file() -> void:
	var p := TMP + "/x.pack"
	var pack := _streets_pack()
	SERVICE._write_file(p, pack)
	var back: Dictionary = SERVICE._read_file(p, CityOsmParse.STREETS)
	_check("a pack survives the disk exactly", bool(back["ok"]) and var_to_str(back["pack"]) == var_to_str(pack))
	_check("no half-written file is left", not FileAccess.file_exists(p + ".tmp"))
	_check("asked for as the other kind it is refused", not bool(SERVICE._read_file(p, CityOsmParse.GRID)["ok"]))
	_check("the key carries kind, version, place and size, and no other town's",
		SERVICE.key_for("grid", LAT, LON, 30000.0) == "city_grid_v1_48.4321_-122.1234_30000")


## Nothing in the energy, water, people or save-render code reads the city.
func _test_wiring() -> void:
	var hits := PackedStringArray()
	for dir: String in ["res://power_system", "res://core/population", "res://core/sim", "res://system_graph", "res://core/simkit"]:
		_scan(dir, hits)
	_check("the simulation does not read the city", hits.is_empty(), ", ".join(hits))
	var loader := FileAccess.get_file_as_string("res://core/terrain/terrain_loader.gd")
	_check("ramps go in where the map's shift is applied", loader.contains("city().merged(_osm_vectors_raw)"))
	_check("and the road flattening leaves them out", loader.contains("CityRules.without_ramps(_osm_vectors.get(\"roads\", []))"))
	var ps := FileAccess.get_file_as_string("res://project.godot")
	_check("the service is an autoload", ps.contains('CityOsmService="*res://core/city/city_osm_service.gd"'))


func _scan(dir: String, hits: PackedStringArray) -> void:
	for sub in DirAccess.get_directories_at(dir):
		_scan(dir + "/" + sub, hits)
	for fn in DirAccess.get_files_at(dir):
		if fn.ends_with(".gd"):
			var t := FileAccess.get_file_as_string(dir + "/" + fn)
			if t.contains("CityRuntime") or t.contains("CityOsm") or t.contains("CityRules") or t.contains("core/city"):
				hits.append(fn)


# --- the service and the runtime, with no network ----------------------------------

func _test_service() -> void:
	var s := SERVICE.new()
	s.name = "CityOsmService"
	s.offline_for_test = true
	s.retry_backoff_s = 0.01
	root.add_child(s)
	var got: Array = []
	s.pack_failed.connect(func(kind: String, _key: String, reason: String) -> void: got.append([kind, reason]))
	s.pack_ready.connect(func(kind: String, _key: String, _pack: Dictionary) -> void: got.append([kind, "ready"]))
	# A place nobody has: no saved copy, and the download fails after its retries.
	s.request_pack(CityOsmParse.STREETS, 1.2345, 2.3456, 1000.0, false, true)
	s.request_pack(CityOsmParse.STREETS, 1.2345, 2.3456, 1000.0)
	s.request_pack(CityOsmParse.GRID, 1.2345, 2.3456, 1000.0)
	s.request_pack(CityOsmParse.GRID, 1.2345, 2.3456, 1000.0)
	_check("one at a time, the same thing asked twice waits once", s._queue.size() == 2, str(s._queue.size()))
	for _i in 200:
		if not s.is_busy():
			break
		await create_timer(0.02).timeout
	_check("saved copy only: none; then both downloads fail, in order",
		got == [["streets", "none"], ["streets", "network"], ["grid", "network"]], str(got))
	# An answer handled by hand: read on a worker, nothing written (no path).
	var body := JSON.stringify(_streets_doc()).to_utf8_buffer()
	var out: Dictionary = SERVICE._read_reply(body, CityOsmParse.STREETS, LAT, LON, "")
	_check("a reply becomes a pack with its date", bool(out["ok"]) and int(out["pack"]["unix"]) > 1700000000)


func _test_runtime() -> void:
	var s := root.get_node("CityOsmService")
	var fake := FakeLoader.new()
	root.add_child(fake)
	var rt := CityRuntime.new()
	rt.setup(fake, LAT, LON, 1000.0, 90000.0)
	fake.add_child(rt)
	var raw := _raw()
	var key := str(s.call("key_for", CityOsmParse.STREETS, LAT, LON, 1000.0))
	rt._on_pack(CityOsmParse.STREETS, key, _streets_pack())
	_check("off: the payload itself, no name, nobody told", is_same(rt.merged(raw), raw) and rt.roads_rev().is_empty()
		and fake.moved == 0)
	rt.set_streets(true)
	_check("on: the ramps are in, and the loader is told once", (rt.merged(raw)["roads"] as Array).size() == 4
		and not rt.roads_rev().is_empty() and fake.moved == 1, str(fake.moved))
	rt._on_pack(CityOsmParse.STREETS, key, _streets_pack())
	_check("the same pack again changes nothing", fake.moved == 1)
	rt._on_pack(CityOsmParse.STREETS, str(s.call("key_for", CityOsmParse.STREETS, 8.4321, LON, 1000.0)),
		CityOsmParse.empty_pack(CityOsmParse.STREETS))
	_check("another town's pack is not taken", (rt.merged(raw)["roads"] as Array).size() == 4)
	rt._on_failed(CityOsmParse.STREETS, key, "busy")
	_check("a failed download keeps the ramps and says why", (rt.merged(raw)["roads"] as Array).size() == 4
		and rt.status_text(CityOsmParse.STREETS).contains("2 ramps") and rt.status_text(CityOsmParse.STREETS).contains("busy"))
	rt.set_streets(false)
	_check("off again: the payload itself, and the loader is told", is_same(rt.merged(raw), raw) and fake.moved == 2)
	fake.queue_free()
	s.queue_free()
	for fn in DirAccess.get_files_at(TMP):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP + "/" + fn))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP))
