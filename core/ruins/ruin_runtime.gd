class_name RuinRuntime
extends Node

## Ruins and reclamation in a running world (F-045): a child of TerrainLoader
## ("Ruins", TerrainLoader.ruins()). It holds the world's records (RuinLayer),
## gives the shaders the world's condition as three globals at the clock's date,
## lets the street's materials take the look only while something is ruined, and
## rebuilds only the blocks whose own records changed. While a sun and shade
## study measures the street nothing is missing from it (`ruin_look.w` 0).
##
## Look only: nothing in the simulation reads any of it. Houses the player placed
## are never touched.

const NODE_NAME := "Ruins"
const TICK_S := 0.25
const REBUILD_WAIT_S := 0.4
const SAVE_WAIT_S := 1.0
const GLOBALS := ["ruin_world", "ruin_damage", "ruin_look"]
## SolarAccessStudy joins STUDY_GROUP and calls `refresh` on GROUP when it starts and ends.
const GROUP := "ruin_runtimes"
const STUDY_GROUP := "solar_access_studies"

var layer := RuinLayer.new()

var _loader: Node
var _main: Node
var _acc := 0.0
var _active := false
var _pushed := {}
var _wet := 0.5
var _wet_rev := -1
var _tags := {}
var _everywhere := false
var _rebuild_in := -1.0
var _save_in := -1.0
var _marks_key := ""
var _ground: RuinGroundRuntime
var _succession: RuinSuccessionRuntime
var _heroes: RuinHeroRuntime
# ---- disasters and marks (phase 6) ----
## Built blocks waiting their turn: [[block key, tags]...]; a few a frame.
var _rebuild_queue: Array = []
var _past_jobs: Array = []
## Blocks built again for house records since the start (checks read it).
var blocks_rebuilt := 0
var _rebuild_done := {}
var _queue_all := false
var _fields_rev := 0
var _hits: Dictionary = {}          # {field id: {tag: damage}}
var _hits_sig := ""
var _hits_task := -1
var _hits_task_sig := ""
var _hits_out := {}
var _passed_key := "-"
var _rec_task := -1
var _rec_job: Dictionary = {}
var _rec_out := {}
var _poll_acc := 0.0
var _flood_job: Dictionary = {}
## Worst frame time this runtime caused (ms), for checks.
var worst_step_ms := 0.0


## `load_file` false = a fresh start: nothing is read, edits are still kept.
func setup(loader: Node, main: Node, path: String, load_file: bool) -> void:
	_loader = loader
	_main = main
	layer.load_from(path if load_file else "")
	layer.path = path
	layer.world_changed.connect(_on_world_changed)
	layer.baked_changed.connect(_on_baked_changed)
	layer.fields_changed.connect(_on_fields_changed)
	add_to_group(GROUP)
	_ground = RuinGroundRuntime.new()
	_ground.name = "Ground"
	_ground.setup(self, loader)
	add_child(_ground)
	_succession = RuinSuccessionRuntime.new()
	_succession.name = "Succession"
	_succession.setup(self, loader)
	add_child(_succession)
	_heroes = RuinHeroRuntime.new()
	_heroes.name = "Heroes"
	_heroes.setup(self, loader)
	add_child(_heroes)


func _process(delta: float) -> void:
	if _rebuild_in >= 0.0:
		_rebuild_in -= delta
		if _rebuild_in < 0.0:
			_rebuild()
	if not _rebuild_queue.is_empty():
		_step_rebuild_queue()
	if _save_in >= 0.0:
		_save_in -= delta
		if _save_in < 0.0:
			flush()
	_step_fields(delta)
	_acc += delta
	if _acc >= TICK_S:
		_acc = 0.0
		refresh()


func _exit_tree() -> void:
	for t: int in [_hits_task, _rec_task]:
		if t >= 0:
			WorkerThreadPool.wait_for_task_completion(t)
	for j: Dictionary in _past_jobs:
		WorkerThreadPool.wait_for_task_completion(int(j["task"]))
	_past_jobs.clear()
	_hits_task = -1
	_rec_task = -1
	flush()
	# Globals outlive the scene.
	for g: String in GLOBALS:
		if _pushed.get(g, Vector4.ZERO) != Vector4.ZERO:
			RenderingServer.global_shader_parameter_set(g, Vector4.ZERO)
	_pushed.clear()


func flush() -> void:
	_save_in = -1.0
	if layer.dirty:
		layer.save()


## The calendar as one number, from the world's own clock.
func now_y() -> float:
	if _main == null or not is_instance_valid(_main) or _main.get("year") == null:
		return 2026.0
	return RuinModel.cal_year(int(_main.get("year")), float(_main.get("day_of_year")), float(_main.get("day_time")))


## Brings the shaders up to the clock and the records. Cheap when nothing moved.
func refresh() -> void:
	var y := now_y()
	var on := layer.needs_look(y)
	if on != _active:
		_active = on
		apply_to_street()
	var tier := 2
	if _main != null and is_instance_valid(_main) and _main.get("graphics_quality") != null:
		tier = int(_main.get("graphics_quality"))
	if on:
		_read_wetness()
	var vecs := RuinModel.world_vecs(layer.world, y, _wet, tier, not study_running(), on)
	for g: String in GLOBALS:
		var v: Vector4 = vecs[g]
		if not v.is_equal_approx(_pushed.get(g, Vector4.ZERO)):
			_pushed[g] = v
			RenderingServer.global_shader_parameter_set(g, v)
	_refresh_lights(y)


## Is the ruined look being drawn?
func is_active() -> bool:
	return _active


## A sun and shade study draws the street from the sun's place and compares
## depths: holes in walls and roofs would change what it measures.
func study_running() -> bool:
	if not is_inside_tree():
		return false
	for n in get_tree().get_nodes_in_group(STUDY_GROUP):
		if n.has_method("is_running") and n.call("is_running"):
			return true
	return false


## What was last given to the shaders (a global cannot be read back).
func pushed() -> Dictionary:
	return _pushed.duplicate()


## What one mapped house is, now (RuinModel.effective).
func condition_of(tag: String, centroid: Vector2) -> Dictionary:
	return RuinModel.effective(layer.world, layer.own_for(tag, centroid), now_y())


## Shelter consequence (phase 7): with "Ruined roofs let the rain in" on, a
## mapped house whose roof is more than half gone keeps nothing off. `facts` as
## RuinLayer.state_at. False whenever the consequence is off.
func roof_gone(tag: String, centroid: Vector2, facts: Dictionary = {}) -> bool:
	if not layer.consequence_on("shelter"):
		return false
	var f := facts
	if not f.has("wet"):
		f = facts.duplicate()
		f["wet"] = _wet
	return bool(layer.state_at(tag, now_y(), centroid, f)["roof_gone"])


## What the street builder asks for each house: its own record, packed. An empty
## Callable while no house has one.
func own_callable() -> Callable:
	return own_color if layer.has_own() else Callable()


func own_color(tag: String, centroid: Vector2) -> Color:
	return RuinModel.pack(layer.own_for(tag, centroid))


## The loader calls this whenever it has made or re-dressed the street: new
## materials start plain (ruin_receive 0).
func apply_to_street() -> void:
	if _loader == null or not is_instance_valid(_loader):
		return
	var blocks := BuildingBuilder.block_meshes(_loader.get("_buildings_root"))
	var done := {}
	for mi in blocks:
		_dress(mi, done)
	for mi in _custom_houses():
		_dress(mi, done)
	_marks_key = ""


func _dress(mi: MeshInstance3D, done: Dictionary) -> void:
	for i in mini(mi.get_surface_override_material_count(), 2):
		var m := mi.get_surface_override_material(i)
		if m != null and not done.has(m):
			done[m] = true
			BuildingBuilder.set_ruin_look(m, _active)


func _custom_houses() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var root: Variant = _loader.get("_custom_buildings_root")
	if is_instance_valid(root) and root is Node:
		for c in (root as Node).get_children():
			if c is MeshInstance3D:
				out.append(c)
	return out


# ---------------------------------------------------------------- lights ----

## Nobody lives in a house left two years ago. The street's own points follow
## the world by themselves (building_glow.gdshader); houses with a record of
## their own are marked here, and styled houses are told to stay dark.
func _refresh_lights(y: float) -> void:
	var key := "%s|%d|%s" % [layer.bake_sig(), floori(y * 4.0), hash(layer.world)] if _active else "off"
	if key == _marks_key or _loader == null or not is_instance_valid(_loader):
		return
	var root: Variant = _loader.get("_buildings_root")
	if not is_instance_valid(root):
		return
	_marks_key = key
	var glow := (root as Node).get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	BuildingBuilder.mark_glow(glow, _chip_rule)
	for mi in _custom_houses():
		var dark := false
		if _active:
			var tag := str(mi.name).trim_prefix("B_")
			dark = float(condition_of(tag, _centre_of_tag(tag))["years"]) >= RuinModel.DARK_YEARS
		mi.set_meta("ruin_dark", dark)


func _chip_rule(tag: String, centroid: Vector2) -> float:
	if not layer.has_own():
		return BuildingBuilder.CHIP_WORLD
	var own := layer.own_for(tag, centroid)
	if RuinModel.is_blank(own):
		return BuildingBuilder.CHIP_WORLD
	var eff := RuinModel.effective(layer.world, own, now_y())
	# A house a disaster burnt out or unroofed is dark too.
	var dmg: Dictionary = eff["dmg"]
	var dark := float(eff["years"]) >= RuinModel.DARK_YEARS or float(dmg.get("fire", 0.0)) >= 0.5 \
		or float(dmg.get("wind", 0.0)) >= 0.7
	return BuildingBuilder.CHIP_DARK if dark else BuildingBuilder.CHIP_LIT


## The rounded middle a tag carries ("bldg_<x>_<z>").
static func _centre_of_tag(tag: String) -> Vector2:
	var p := tag.split("_")
	return Vector2(float(p[1]), float(p[2])) if p.size() == 3 else Vector2.ZERO


# ---------------------------------------------------------------- changes ----

func _on_world_changed() -> void:
	_save_in = SAVE_WAIT_S
	refresh()


func _on_baked_changed(tags: PackedStringArray, everywhere: bool) -> void:
	_save_in = SAVE_WAIT_S
	for t in tags:
		_tags[t] = true
	_everywhere = _everywhere or everywhere
	_rebuild_in = REBUILD_WAIT_S


func _rebuild() -> void:
	_rebuild_in = -1.0
	if _loader == null or not is_instance_valid(_loader):
		return
	var tags := PackedStringArray(_tags.keys())
	var all := _everywhere
	_tags.clear()
	_everywhere = false
	if all:
		_rebuild_queue.clear()
		_loader.call("rebuild_street_for_ruins", tags, true)
		refresh()
		return
	# A block at a time (a city's disaster can touch dozens): a frame stays short.
	var by_key := {}
	for t in tags:
		for key: Vector2i in blocks_of_tags(PackedStringArray([t])):
			# A packed array read out of a Dictionary is a copy: append, then put it back.
			var arr: PackedStringArray = by_key.get(key, PackedStringArray())
			arr.append(t)
			by_key[key] = arr
	var keys: Array = by_key.keys()
	keys.sort()
	for key: Vector2i in keys:
		_rebuild_queue.append([key, by_key[key]])
	_rebuild_done.clear()
	_step_rebuild_queue()


## Builds queued blocks again until REBUILD_BUDGET_MS is spent (at least one).
const REBUILD_BUDGET_MS := 14.0


func _step_rebuild_queue() -> void:
	var t0 := Time.get_ticks_usec()
	var did := false
	while not _rebuild_queue.is_empty():
		if did and float(Time.get_ticks_usec() - t0) / 1000.0 > REBUILD_BUDGET_MS:
			break
		var item: Array = _rebuild_queue.pop_front()
		var key: Vector2i = item[0]
		if _rebuild_done.has(key):
			continue
		var tags: PackedStringArray = item[1]
		if tags.is_empty():
			continue
		for k2: Vector2i in blocks_of_tags(tags):
			_rebuild_done[k2] = true
		_loader.call("rebuild_street_for_ruins", tags, false)
		blocks_rebuilt += 1
		did = true
	worst_step_ms = maxf(worst_step_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	if _rebuild_queue.is_empty():
		_rebuild_done.clear()
		refresh()


## The plants and rubble's keeper (checks read it).
## The hero ruins near the site centre (Phase 5).
func heroes() -> RuinHeroRuntime:
	return _heroes


func succession() -> RuinSuccessionRuntime:
	return _succession


## The ground mask's keeper (checks read it).
func ground() -> RuinGroundRuntime:
	return _ground


## Rebuild pending or not (checks wait on it).
func is_busy() -> bool:
	return _rebuild_in >= 0.0 or not _rebuild_queue.is_empty() or _hits_task >= 0 \
		or _hits_sig != _fields_sig() or _rec_task >= 0 or not _flood_job.is_empty() or not _past_jobs.is_empty() \
		or (not layer.fields.is_empty() and _passed_key != _passed_key_now())


## The street blocks a house can be in: its tag holds its middle to the metre.
static func blocks_of_tags(tags: PackedStringArray) -> Dictionary:
	var out := {}
	for t in tags:
		var c := _centre_of_tag(t)
		for dx: float in [-0.51, 0.51]:
			for dz: float in [-0.51, 0.51]:
				out[Vector2i(floori((c.x + dx) / BuildingBuilder.BLOCK_M), floori((c.y + dz) / BuildingBuilder.BLOCK_M))] = true
	return out


# ---------------------------------------------------------------- weather ----

func _read_wetness() -> void:
	var ws := get_node_or_null("/root/WeatherService")
	if ws == null or not ws.has_method("monthly_precip_mm"):
		return
	var rev := int(ws.get("data_rev")) if ws.get("data_rev") != null else 0
	if rev == _wet_rev:
		return
	_wet_rev = rev
	var months: Array = ws.call("monthly_precip_mm")
	var total := NAN if months.is_empty() else 0.0
	for mm: float in months:
		total += mm
	_wet = RuinModel.wetness(total)


# ------------------------------------------------- disasters and marks ----
# (phase 6) A disaster the clock passes leaves a saved RuinDamage field; the
# fields the clock has passed become per-house damage records (layer
# field_recs), so the street's own CUSTOM1 carries them and no new global is
# needed. Houses are sampled on a worker; only the blocks whose houses changed
# are built again. Houses the player placed are never in it (mapped houses
# only). Nothing in the simulation reads it.

const POLL_S := 1.0
const STORM_HALF_M := 2000.0
## A storm that never blew harder than this near the site leaves no mark.
const STORM_MIN_MS := 25.0
const FLOOD_GROUND_PER_FRAME := 3000
## Never more than this of a frame on the ground under a flood.
const FLOOD_GROUND_BUDGET_MS := 6.0


func _on_fields_changed() -> void:
	_fields_rev += 1
	_save_in = SAVE_WAIT_S


func _fields_sig() -> String:
	if layer.fields.is_empty():
		return "none"
	var half := float(_loader.get("_detail_half_extent")) if _loader != null and is_instance_valid(_loader) else 0.0
	var n := (_loader.call("get_osm_buildings") as Array).size() if _loader != null and is_instance_valid(_loader) else 0
	return "%d|%d|%.0f" % [_fields_rev, n, half]


func _step_fields(delta: float) -> void:
	if _loader == null or not is_instance_valid(_loader):
		return
	# Houses x fields, on a worker.
	if _hits_task >= 0 and WorkerThreadPool.is_task_completed(_hits_task):
		WorkerThreadPool.wait_for_task_completion(_hits_task)
		_hits_task = -1
		_hits = (_hits_out.get("hits", {}) as Dictionary).duplicate()
		_hits_sig = _hits_task_sig
		_passed_key = "-"
	var sig := _fields_sig()
	if _hits_task < 0 and sig != _hits_sig:
		if sig == "none":
			_hits = {}
			_hits_sig = sig
			_passed_key = "-"
		else:
			_start_hits(sig)
	_apply_passed()
	if _rec_task >= 0 and WorkerThreadPool.is_task_completed(_rec_task):
		_finish_record()
	if not _flood_job.is_empty():
		_step_flood_job()
	if not _past_jobs.is_empty():
		_step_past_jobs()
	_poll_acc += delta
	if _poll_acc >= POLL_S:
		_poll_acc = 0.0
		_poll_events()


func _start_hits(sig: String) -> void:
	var half := float(_loader.get("_detail_half_extent"))
	var houses: Array = (_loader.call("get_osm_buildings") as Array).duplicate()
	var prepared: Array = []
	for f: Dictionary in layer.fields:
		prepared.append(RuinDamage.prepare(f))
	_hits_out = {}
	_hits_task_sig = sig
	_hits_task = WorkerThreadPool.add_task(_hits_work.bind(houses, prepared, half, _hits_out), false, "ruin damage hits")


static func _hits_work(houses: Array, prepared: Array, half: float, out: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	var hits := {}
	for pf: Dictionary in prepared:
		hits[str(pf["id"])] = {}
	var sq := Rect2(-half, -half, half * 2.0, half * 2.0)
	for h: Variant in houses:
		if not (h is Dictionary):
			continue
		var poly: PackedVector2Array = (h as Dictionary).get("points", PackedVector2Array())
		if poly.size() < 3:
			continue
		var c := BuildingBuilder.poly_centroid(poly)
		if half > 0.0 and not sq.has_point(c):
			continue
		var tag := BuildingBuilder.tag_at(c)
		var mat := -1
		for pf: Dictionary in prepared:
			if not (pf["box"] as Rect2).grow(RuinDamage.FIRE_RING_M * 2.0).has_point(c):
				continue
			if mat < 0:
				mat = RuinModel.wall_mat(BuildingBuilder.resolve_wall_mode((h as Dictionary).get("tags", {}), poly, tag))
			var v := RuinDamage.fragility(str(pf["cause"]), RuinDamage.sample_house(pf, poly), mat,
				RuinDamage.coin(tag, str(pf["id"])))
			if v > 0.0:
				(hits[str(pf["id"])] as Dictionary)[tag] = v
	out["hits"] = hits
	out["ms"] = Time.get_ticks_msec() - t0


## The fields the clock has passed, made into house records when that set moves.
func _apply_passed() -> void:
	var meta := RuinDamage.meta_of(layer.fields)
	var key := _passed_key_now()
	if key == _passed_key:
		return
	_passed_key = key
	var t0 := Time.get_ticks_usec()
	layer.set_field_recs(RuinDamage.merge(_hits, meta, now_y()))
	worst_step_ms = maxf(worst_step_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	refresh()


func _passed_key_now() -> String:
	return "%s|%s" % [_hits_sig, ",".join(RuinDamage.passed(RuinDamage.meta_of(layer.fields), now_y()))]


## {fields, passed, houses_hit, recs, hits_ms}, for checks and the panel.
func damage_state() -> Dictionary:
	var meta := RuinDamage.meta_of(layer.fields)
	var per := {}
	for id: String in _hits:
		per[id] = (_hits[id] as Dictionary).size()
	return {"fields": layer.fields.size(), "passed": RuinDamage.passed(meta, now_y()),
		"houses_hit": per, "recs": layer.field_recs.size(), "hits_ms": int(_hits_out.get("ms", 0)),
		"recording": _rec_task >= 0 or not _flood_job.is_empty(), "worst_step_ms": worst_step_ms}


## The houses one field touched: {tag: damage}.
func field_hits(id: String) -> Dictionary:
	return _hits.get(id, {})


func _year_of_abs_h(h: float) -> float:
	var clock: Variant = _main.get("clock") if _main != null and is_instance_valid(_main) else null
	if clock == null:
		return now_y()
	return RuinDamage.cal_year_of_date(clock.call("abs_hours_to_date", h))


# ------------------------------------------------------ recorded events ----

func _poll_events() -> void:
	var ew := get_node_or_null("/root/ExtremeWeather")
	if ew == null or _main == null or not is_instance_valid(_main):
		return
	var rules := get_node_or_null("/root/GameplayRules")
	var ew_on := rules != null and bool(rules.get("extreme_weather_enabled"))
	if ew_on:
		_drop_deleted(ew)
	if not bool(layer.world.get("marks", false)) or _rec_task >= 0:
		return
	var now_h := float(_main.call("get_absolute_hours"))
	for ev: Dictionary in ew.call("storm_events"):
		var id := "storm:%s" % str(ev.get("id", ""))
		if _known(id) or StormEvent.end_h(ev) > now_h:
			continue
		var core := StormEvent.has_core(str(ev.get("kind", "")))
		_rec_job = {"id": id, "cause": "wind", "src": str(ev.get("source", "")),
			"at_y": _year_of_abs_h(StormEvent.end_h(ev)), "label": str(ev.get("label", "")), "half": STORM_HALF_M,
			"centre": SiteCentre.xz(_loader)}
		_rec_out = {}
		_rec_task = WorkerThreadPool.add_task(_swath_work.bind(ev.duplicate(true), SiteCentre.xz(_loader),
			STORM_HALF_M, RuinDamage.N if core else 64, _rec_out), false, "ruin storm swath")
		return
	var fr: Variant = ew.call("fire_runtime")
	for ev: Dictionary in ew.call("wildfires"):
		var id := "fire:%s" % str(ev.get("id", ""))
		if _known(id) or WildfireEvent.end_h(ev) > now_h or fr == null:
			continue
		var map: Dictionary = fr.call("map_of", str(ev.get("id", "")))
		if map.is_empty():
			fr.call("want", str(ev.get("id", "")))
			continue
		_rec_job = {"id": id, "cause": "fire", "src": str(ev.get("source", "")),
			"at_y": _year_of_abs_h(WildfireEvent.end_h(ev)), "label": str(ev.get("label", ""))}
		_rec_out = {}
		_rec_task = WorkerThreadPool.add_task(_fire_work.bind(map, _rec_out), false, "ruin fire field")
		return
	var flr: Variant = ew.call("flood_runtime")
	for ev: Dictionary in ew.call("floods"):
		var id := "flood:%s" % str(ev.get("id", ""))
		if _known(id) or FloodEvent.end_h(ev) > now_h or flr == null:
			continue
		var map: Dictionary = flr.call("map_of", str(ev.get("id", "")))
		if map.is_empty() or not map.has("peak"):
			flr.call("want", str(ev.get("id", "")))
			continue
		_rec_job = {"id": id, "cause": "flood", "src": str(ev.get("source", "")),
			"at_y": _year_of_abs_h(FloodEvent.end_h(ev)), "label": str(ev.get("label", ""))}
		_rec_out = {}
		var land: Dictionary = map["land"]
		_rec_task = WorkerThreadPool.add_task(_flood_work.bind(map["peak"], int(land["n"]), float(land["cell"]),
			_rec_out), false, "ruin flood field")
		return


func _known(id: String) -> bool:
	return not layer.field_of(id).is_empty() or layer.checked.has(id)


## An event the player deleted takes its marks; one that only dropped off the
## generated list keeps them.
func _drop_deleted(ew: Node) -> void:
	var live := {}
	for ev: Dictionary in ew.call("storm_events"):
		live["storm:%s" % str(ev.get("id", ""))] = true
	for ev: Dictionary in ew.call("wildfires"):
		live["fire:%s" % str(ev.get("id", ""))] = true
	for ev: Dictionary in ew.call("floods"):
		live["flood:%s" % str(ev.get("id", ""))] = true
	for f: Dictionary in layer.fields.duplicate():
		if bool(f.get("authored", false)) or str(f.get("src", "")) == "generated":
			continue
		if not live.has(str(f["id"])):
			layer.remove_field(str(f["id"]))


static func _swath_work(ev: Dictionary, centre: Vector2, half: float, n: int, out: Dictionary) -> void:
	var map := StormSwath.build(ev, centre, half, n)
	out["vals"] = RuinDamage.from_swath(map)
	out["n"] = n
	out["half"] = half
	out["centre"] = centre


static func _fire_work(map: Dictionary, out: Dictionary) -> void:
	var r := RuinDamage.from_fire_map(map, RuinDamage.N)
	out["vals"] = r["vals"]
	out["n"] = RuinDamage.N
	out["half"] = r["half"]
	out["centre"] = r["centre"]


static func _flood_work(peak: PackedFloat32Array, land_n: int, cell: float, out: Dictionary) -> void:
	var r := RuinDamage.from_flood_map(peak, land_n, cell, RuinDamage.N)
	out["vals"] = r["vals"]
	out["n"] = RuinDamage.N
	out["half"] = r["half"]
	out["centre"] = r["centre"]


func _finish_record() -> void:
	WorkerThreadPool.wait_for_task_completion(_rec_task)
	_rec_task = -1
	var job := _rec_job
	_rec_job = {}
	var vals: PackedFloat32Array = _rec_out.get("vals", PackedFloat32Array())
	var mx := 0.0
	for v in vals:
		mx = maxf(mx, v)
	var weak := mx <= 0.0 or (str(job["cause"]) == "wind" and mx < STORM_MIN_MS)
	if weak:
		layer.note_checked(str(job["id"]))
		_save_in = SAVE_WAIT_S
		return
	var f := RuinDamage.encode(str(job["id"]), str(job["cause"]), float(job["at_y"]), vals, int(_rec_out["n"]),
		float(_rec_out["half"]), _rec_out["centre"], {"label": job["label"], "src": job["src"]})
	if not layer.add_field(f):
		layer.note_checked(str(job["id"]))


# ------------------------------------------------------ authored events ----

## "Add a past disaster" (the Ruins panel): kind tornado | quake | fire | flood
## at a point, `opts` {year, strength 0..1, width_m, heading_deg, radius_m,
## level_m, label}. Returns the field's id ("" refused). A flood reads the
## ground first, over a few frames.
func add_past_disaster(kind: String, at: Vector2, opts: Dictionary = {}) -> String:
	var year := clampf(float(opts.get("year", floorf(now_y()))), RuinModel.YEAR_MIN, RuinModel.YEAR_MAX)
	var st := clampf(float(opts.get("strength", 0.6)), 0.0, 1.0)
	var n := RuinDamage.N
	var idx := 1
	while not layer.field_of("past_%d" % idx).is_empty() or _past_pending("past_%d" % idx):
		idx += 1
	var id := "past_%d" % idx
	var seed_v := hash(id) & 0xFFFF
	var label := str(opts.get("label", ""))
	var half := 0.0
	var cause := ""
	var args: Array = []
	match kind:
		"tornado":
			cause = "wind"
			half = RuinDamage.TORNADO_LEN_M * 0.6
			var peak := float(opts.get("peak_ms", 30.0 + 65.0 * st))
			args = [at, float(opts.get("heading_deg", 45.0)), float(opts.get("width_m", 250.0)), peak, half, n, seed_v]
			if label.is_empty():
				label = "Tornado, %d" % int(year)
		"quake":
			cause = "quake"
			half = RuinDamage.QUAKE_HALF_M
			args = [at, float(opts.get("mmi", 5.0 + 6.5 * st)), half, n]
			if label.is_empty():
				label = "Earthquake, %d" % int(year)
		"fire":
			cause = "fire"
			var r := float(opts.get("radius_m", 100.0 + 600.0 * st))
			half = maxf(r + RuinDamage.FIRE_EDGE_M + 150.0, 200.0)
			args = [at, r, half, n, seed_v]
			if label.is_empty():
				label = "Fire, %d" % int(year)
		"flood":
			if not _flood_job.is_empty():
				return ""
			var lvl := float(opts.get("level_m", 0.3 + 3.0 * st))
			var g0 := float(_loader.call("ground_height_at", at.x, at.y))
			var fh := float(opts.get("half_m", 800.0))
			var gr := PackedFloat32Array()
			gr.resize(n * n)
			_flood_job = {"id": id, "at": at, "half": fh, "level_y": g0 + lvl, "year": year, "i": 0,
				"ground": gr, "label": label if not label.is_empty() else "Flood, %d" % int(year)}
			return id
		_:
			return ""
	# The field is drawn on a worker; it lands in the layer a frame or two later.
	var out := {}
	var job := {"id": id, "cause": cause, "year": year, "half": half, "at": at, "label": label, "out": out}
	job["task"] = WorkerThreadPool.add_task(_past_work.bind(kind, args, out), false, "ruin past disaster")
	_past_jobs.append(job)
	return id


static func _past_work(kind: String, args: Array, out: Dictionary) -> void:
	match kind:
		"tornado":
			out["vals"] = RuinDamage.tornado_vals(args[0], args[1], args[2], args[3], args[4], args[5], args[6])
		"quake":
			out["vals"] = RuinDamage.quake_vals(args[0], args[1], args[2], args[3])
		"fire":
			out["vals"] = RuinDamage.fire_vals(args[0], args[1], args[2], args[3], args[4])


func _past_pending(id: String) -> bool:
	for j: Dictionary in _past_jobs:
		if str(j["id"]) == id:
			return true
	return str(_flood_job.get("id", "")) == id


func _step_past_jobs() -> void:
	var left: Array = []
	for j: Dictionary in _past_jobs:
		if not WorkerThreadPool.is_task_completed(int(j["task"])):
			left.append(j)
			continue
		WorkerThreadPool.wait_for_task_completion(int(j["task"]))
		var t0 := Time.get_ticks_usec()
		var out: Dictionary = j["out"]
		var f := RuinDamage.encode(str(j["id"]), str(j["cause"]), float(j["year"]), out.get("vals", PackedFloat32Array()),
			RuinDamage.N, float(j["half"]), j["at"], {"label": j["label"], "authored": true})
		layer.add_field(f)
		worst_step_ms = maxf(worst_step_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	_past_jobs = left


func _step_flood_job() -> void:
	var t0 := Time.get_ticks_usec()
	var n := RuinDamage.N
	var job := _flood_job
	var g: PackedFloat32Array = job["ground"]
	var i := int(job["i"])
	var stop := mini(n * n, i + FLOOD_GROUND_PER_FRAME)
	while i < stop:
		var p := RuinDamage.cell_xz(n, float(job["half"]), job["at"], i % n, i / n)
		g[i] = float(_loader.call("ground_height_at", p.x, p.y))
		i += 1
		if (i & 63) == 0 and float(Time.get_ticks_usec() - t0) / 1000.0 > FLOOD_GROUND_BUDGET_MS:
			break
	job["ground"] = g
	job["i"] = i
	worst_step_ms = maxf(worst_step_ms, float(Time.get_ticks_usec() - t0) / 1000.0)
	if i < n * n:
		return
	_flood_job = {}
	var vals := RuinDamage.flood_vals(g, float(job["level_y"]))
	var f := RuinDamage.encode(str(job["id"]), "flood", float(job["year"]), vals, n, float(job["half"]),
		job["at"], {"label": job["label"], "authored": true})
	layer.add_field(f)


func remove_field(id: String) -> bool:
	return layer.remove_field(id)
