extends RefCounted

## The city's map data on a real world (F-058 phase 1), with REAL clicks (sandbox):
##   tools\harness.ps1 -World cordes -RunScript res://tools/checks/city_fetch_check.gd -Label city_fetch -Timeout 600
## Also -World berlin (95 ramps, 19,000 street lamps: what a big pack costs) and
## -World w6ad922917357 (Bombay Beach: no ramps, so its roads must not change).
## The first run at a place downloads both packs (about 50 s each on a public
## server); later runs read them off the disk, except the one asked for here.
## Settings -> Terrain -> Streets and power: a world made before this has it off
## and downloads nothing; a click on Download again with no network says why and
## changes nothing; a click on "Use mapped ramps" brings the ramps into the roads
## and the road graph; a second click gives the old roads back, bit for bit.

const HI := preload("res://core/terrain/harness/harness_input.gd")
const WAIT_S := 260.0

## Writes down every frame, and what happened when, so a long frame can be laid at
## the right door (a world goes on settling for a minute after its load).
class FrameLog extends Node:
	var frames: Array = []   # [end usec, ms]
	var marks: Array = []    # [usec, what]
	var _last := 0

	func _process(_dt: float) -> void:
		var now := Time.get_ticks_usec()
		if _last > 0:
			frames.append([now, float(now - _last) / 1000.0])
		_last = now

	func mark(what: String) -> void:
		marks.append([Time.get_ticks_usec(), what])

	## The longest frame ending within `s` seconds after each mark.
	func after_marks(s: float) -> Dictionary:
		var out := {}
		for m: Array in marks:
			var worst := 0.0
			for f: Array in frames:
				if f[0] >= m[0] and f[0] <= m[0] + int(s * 1.0e6):
					worst = maxf(worst, f[1])
			out[m[1]] = snappedf(worst, 0.1)
		return out

	func worst() -> float:
		var w := 0.0
		for f: Array in frames:
			w = maxf(w, f[1])
		return w


var _fails: Array = []
var _dir := "user://screenshots/city_fetch"
var _tree: SceneTree
var _loader: Node


func _ok(cond: bool, what: String) -> void:
	print("cityfetch %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


func _grab(name: String) -> void:
	await RenderingServer.frame_post_draw
	_tree.root.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _roads_name() -> String:
	return "%x" % var_to_bytes(_loader.call("get_osm_roads")).hex_encode().hash()


func _ramps() -> int:
	var n := 0
	for r: Dictionary in _loader.call("get_osm_roads"):
		if str(r.get("highway_type", "")).ends_with("_link"):
			n += 1
	return n


func _ramp_ways(g: RoadGraph) -> int:
	var n := 0
	for w: Dictionary in g.ways:
		if str(w.get("cls", "")).ends_with("_link"):
			n += 1
	return n


func _until_idle(service: Node) -> void:
	var t0 := Time.get_ticks_msec()
	while service.call("is_busy") and Time.get_ticks_msec() - t0 < int(WAIT_S * 1000.0):
		await _tree.process_frame
	await _wait(1.2)


func run(main: Node, harness: Node) -> Dictionary:
	_tree = main.get_tree()
	if harness != null and "shots_dir" in harness and str(harness.get("shots_dir")).begins_with("user://"):
		_dir = str(harness.get("shots_dir"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	_loader = main.get_node_or_null("TerrainLoader")
	var service := _tree.root.get_node_or_null("CityOsmService")
	if _loader == null or service == null:
		_ok(false, "the terrain and the map data service are up")
		return {"ok": false, "failures": _fails}
	var vp := main.get_viewport()
	var rt: CityRuntime = _loader.call("city")
	if rt.streets_on():   # a world made with it on, or switched on by the player
		rt.set_streets(false)
		await _wait(1.0)
	else:
		_ok(rt.packs.is_empty() and not service.call("is_busy"), "off: nothing was downloaded with the world")
	var roads0 := _roads_name()
	var n0: int = (_loader.call("get_osm_roads") as Array).size()
	var path0 := str(_loader.call("_road_cache_path"))
	_ok(_ramps() == 0 and str(_loader.call("roads_rev")).is_empty() and not path0.contains("_city"),
		"off: %d mapped roads, no ramps, the usual road graph file" % n0)

	# ---- the settings block ----------------------------------------------------
	if is_instance_valid(CursorController):
		CursorController.set_paused(true)
	main.call("open_settings_page", "Terrain")
	await _wait(0.6)
	var settings: Node = null
	for n in main.find_children("*", "", true, false):
		if n.has_method("reveal_control") and n.has_method("open_page"):
			settings = n
			break
	var panel := main.find_child("CityPanel", true, false) as Control
	_ok(panel != null and settings != null, "Streets and power is on the Terrain page")
	if panel == null or settings == null:
		return {"ok": false, "failures": _fails}
	var again := panel.find_child("city_refresh", true, false) as Button
	var chk := panel.find_child("city_streets", true, false) as CheckBox
	var words := panel.find_child("city_status_streets", true, false) as Label
	await settings.call("reveal_control", again)
	await _wait(0.4)
	_ok(chk.is_visible_in_tree() and not chk.button_pressed, "the box starts unticked")
	await _grab("01_before")

	# ---- no network --------------------------------------------------------------
	service.set("offline_for_test", true)
	service.set("retry_backoff_s", 0.05)
	await HI.click(vp, HI.center_of(again))
	await _until_idle(service)
	_ok(words.text.contains("no answer from the map server"), "with no network it says so (\"%s\")" % words.text)
	_ok(not again.disabled and _roads_name() == roads0, "and can be asked again; the roads are as they were")
	service.set("offline_for_test", false)
	service.set("retry_backoff_s", 4.0)

	# ---- on ----------------------------------------------------------------------
	# The water and the forest go on settling after a load: their long frames are not ours.
	var calm := 0.0
	var t0 := Time.get_ticks_msec()
	while calm < 4.0 and Time.get_ticks_msec() - t0 < 60000:
		var f0 := Time.get_ticks_usec()
		await _tree.process_frame
		var dt := float(Time.get_ticks_usec() - f0) / 1.0e6
		calm = calm + dt if dt < 0.12 else 0.0
	var ground: Node = _loader.get("_buildings_root")
	await settings.call("reveal_control", chk)
	await _wait(0.3)
	var log := FrameLog.new()
	_tree.root.add_child(log)
	await _wait(1.0)
	var landed := func(kind: String, _key: String, _pack: Dictionary) -> void: log.mark("%s pack" % kind)
	service.connect("pack_ready", landed)
	log.mark("click on")
	await HI.click(vp, HI.center_of(chk))
	await _wait(0.1)
	_ok(rt.streets_on(), "a click on Use mapped ramps switches it on")
	await _until_idle(service)
	service.disconnect("pack_ready", landed)
	print("cityfetch: packs %s" % service.get("stats"))
	_ok(_loader.get("_buildings_root") == ground, "and no house was built again")
	_ok(rt.packs.size() == 2, "both packs are here (streets: \"%s\"; grid: \"%s\")" % [words.text, rt.status_text("grid")])
	if rt.packs.has(CityOsmParse.STREETS):
		var links := CityOsmParse.count(rt.packs[CityOsmParse.STREETS], "links")
		var ramps := _ramps()
		_ok(ramps == links and (_loader.call("get_osm_roads") as Array).size() == n0 + links,
			"%d mapped ramps, all among the roads" % ramps)
		if OS.get_environment("CITY_MIN_RAMPS").is_valid_int():
			_ok(ramps >= OS.get_environment("CITY_MIN_RAMPS").to_int(), "at least as many as expected here")
		var g: RoadGraph = _loader.call("road_graph")
		var with_ramps := _roads_name()
		_loader.call("_rebind_osm_registration", false)   # what a load does with the saved pack
		_ok(_ramps() == links and _roads_name() == with_ramps, "a load lays in the same roads as the switch")
		if links > 0:
			_ok(str(_loader.call("_road_cache_path")) != path0, "the road graph with ramps has a file of its own")
			_ok(_ramp_ways(g) > 0, "%d ramps are in the road graph" % _ramp_ways(g))
			_ok(_joined(g) >= 0.5, "%.0f %% of the ramps' ends meet another road" % (_joined(g) * 100.0))
		else:
			_ok(_roads_name() == roads0 and str(_loader.call("_road_cache_path")) == path0,
				"no ramps here: roads and road graph are exactly as before")
	await settings.call("reveal_control", again)
	await _wait(0.4)
	await _grab("02_on")
	var audit := UiAudit.run(vp)
	print("cityfetch: %s" % UiAudit.summary_line(audit))
	_ok(int(audit.get("errors", 0)) == 0, "the page passes the layout audit")

	# ---- off again -----------------------------------------------------------------
	await settings.call("reveal_control", chk)
	await _wait(0.3)
	log.mark("click off")
	await HI.click(vp, HI.center_of(chk))
	await _wait(1.2)
	var after := log.after_marks(1.0)
	log.queue_free()
	print("cityfetch: longest frame in the second after each: %s; in all %.0f ms" % [after, log.worst()])
	_ok(after.size() == 4 and float(after.values().max()) < 400.0,
		"neither click nor pack holds the game up (%s ms)" % after)
	_ok(not rt.streets_on() and _roads_name() == roads0 and str(_loader.call("_road_cache_path")) == path0,
		"a second click gives the old roads back, bit for bit")
	var back: RoadGraph = _loader.call("road_graph")
	_ok(back != null and _ramp_ways(back) == 0, "and the road graph without ramps")
	_ok(FileAccess.file_exists(rt.layer.path), "the choice is in the world's file")
	HI.key(vp, KEY_ESCAPE)
	await _wait(0.4)
	return {"ok": _fails.is_empty(), "failures": _fails}


## The share of ramp ends (inside the graph's square) that another way also uses.
func _joined(g: RoadGraph) -> float:
	var roads: Array = _loader.call("get_osm_roads")
	var used := {}
	for r: Dictionary in roads:
		for p: Vector2 in r["points"]:
			var k := Vector2i((p * 100.0).round())
			used[k] = int(used.get(k, 0)) + 1
	var ends := 0
	var met := 0
	for r: Dictionary in roads:
		if not str(r.get("highway_type", "")).ends_with("_link"):
			continue
		var pts: PackedVector2Array = r["points"]
		for p: Vector2 in [pts[0], pts[pts.size() - 1]]:
			ends += 1
			if int(used[Vector2i((p * 100.0).round())]) > 1:
				met += 1
	print("cityfetch: ramp ends %d, joined %d; graph %d nodes, %d edges" % [ends, met, g.node_count(), g.edge_count()])
	return float(met) / float(maxi(ends, 1))
