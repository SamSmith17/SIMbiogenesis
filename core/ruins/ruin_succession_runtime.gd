class_name RuinSuccessionRuntime
extends Node

## Ruins and reclamation (F-045 Phase 4b): the plants and the rubble of a ruined
## street. A child of RuinRuntime. The points come from RuinSuccession (pure, on a
## WorkerThreadPool task); the MultiMeshes are made a few at a time, one per frame
## (FramePacer), into two roots under Terrain: "RuinSuccession" (trees, shrubs, grass
## tufts) and "RuinRubble". Each root has a "World" group (follows the world's years)
## and an "Own" group (painted regions and houses with a date of their own: follows the
## calendar). Records are built SORTED by birth, so which plants stand is a count:
## moving the years only changes `visible_instance_count` and the `growth_year` of the
## group's materials. Nothing is rebuilt, nothing is saved, nothing in the simulation
## reads any of it. Hidden with "Show vegetation" off (the roots are in VEG_ROOT_NAMES).

const TICK_S := 0.25
const CHECK_S := 0.5
const COUNT_STEP := 0.05
const GROUP_NAMES := ["World", "Own"]
const SHRUB_DETAIL := 0.5
const SHRUB_END_M := 260.0
const TUFT_SHADER := "res://vegetation/ruins/ruin_tuft.gdshader"

var enabled := true
## Checks turn this on: one line a job.
var log := false
## For checks: MultiMeshInstances made, builds started, the order check, how long it took.
var mm_made := 0
var builds := 0
var unsorted := 0
var last_ms := 0
var last_counts := {}
var max_job_ms := 0.0

var _ruins: RuinRuntime
var _loader: Node
var _acc := 0.0
var _chk := 0.0
var _waited := 0
var _bwait := 0
var _task := -1
var _out := {}
var _task_sig := ""
var _built_sig := ""
var _building := false
var _jobs: Array = []
var _settings: Dictionary = {}
var _tracked: Array = []
var _mats: Array = [[], []]
var _ages := [-1.0, -1.0]
var _dups := {}
var _tuft_mats: Array = [null, null]
var _rubble_mat: StandardMaterial3D
var _t_start := 0


func setup(ruins: RuinRuntime, loader: Node) -> void:
	_ruins = ruins
	_loader = loader


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_release_overrides()


func is_built() -> bool:
	return not _built_sig.is_empty() and not _building


func is_busy() -> bool:
	return _task >= 0 or _building or not _jobs.is_empty() or _waited > 0


func stats() -> Dictionary:
	var shown := {"plant": 0, "grass": 0, "rubble": 0}
	var total := {"plant": 0, "grass": 0, "rubble": 0}
	for t: Dictionary in _tracked:
		var mm := t["mm"] as MultiMesh
		if mm == null:
			continue
		total[t["kind"]] += int(t["n"])
		shown[t["kind"]] += int(t["shown"])
	return {"mm_made": mm_made, "builds": builds, "unsorted": unsorted, "jobs": _jobs.size(),
		"shown": shown, "total": total, "mmis": _tracked.size(), "ages": _ages.duplicate(),
		"overrides": (_mats[0] as Array).size() + (_mats[1] as Array).size()}


## The age a group follows right now (world: the ruin's years, own: the calendar).
func age_of(group: int) -> float:
	return float(_ages[group])


## The MultiMeshInstances under both roots (checks).
func multimeshes() -> Array[MultiMeshInstance3D]:
	var out: Array[MultiMeshInstance3D] = []
	for t: Dictionary in _tracked:
		if is_instance_valid(t["mi"]):
			out.append(t["mi"])
	return out


func _process(delta: float) -> void:
	if log and delta > 0.2:
		print("ruin-succession: LONG frame %.0f ms (task %s, jobs left %d, building %s, last job %s)" % [delta * 1000.0, str(_task >= 0), _jobs.size(), str(_building), _last_job])
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_finish()
	if not _jobs.is_empty():
		if FramePacer.claim("ruin_succession_build", _bwait):
			_bwait = 0
			var t0 := Time.get_ticks_usec()
			var jb: Dictionary = _jobs.pop_front()
			_last_job = "%s %s" % [str(jb["type"]), str(jb.get("sp", ""))]
			var mm0 := mm_made
			_run_job(jb)
			var jms := float(Time.get_ticks_usec() - t0) / 1000.0
			max_job_ms = maxf(max_job_ms, jms)
			if log and jms > 15.0:
				print("ruin-succession: SLOW job %s %s %.1f ms (%d MultiMeshes, %d records)" % [str(jb["type"]), str(jb.get("sp", "")), jms, mm_made - mm0, (jb.get("recs", []) as Array).size()])
			if _jobs.is_empty():
				_done()
		else:
			_bwait += 1
	_acc += delta
	if _acc >= TICK_S:
		_acc = 0.0
		_update(false)
	_chk += delta
	if _chk >= CHECK_S or _waited > 0:
		_chk = 0.0
		_check()


# ------------------------------------------------------------------ build ----

func _wanted() -> bool:
	if not enabled or _ruins == null or not is_instance_valid(_ruins) or _loader == null \
			or not is_instance_valid(_loader):
		return false
	var lay := _ruins.layer
	return bool(lay.world.get("on", false)) or lay.has_own()


func _tier() -> int:
	var main: Variant = _ruins.get("_main")
	if main != null and is_instance_valid(main) and main.get("graphics_quality") != null:
		return int(main.get("graphics_quality"))
	return 2


func signature() -> String:
	if _loader == null or not is_instance_valid(_loader):
		return ""
	var lay := _ruins.layer
	var w := lay.world
	var c := SiteCentre.xz(_loader)
	return "%s|%d|%d|%s|%d|%d|%d|%d|%d|%d,%d" % [str(_loader.call("roads_rev")) if _loader.has_method("roads_rev") else "",
		(_loader.call("get_osm_roads") as Array).size(),
		(_loader.call("get_osm_buildings") as Array).size(), lay.bake_sig(),
		RuinSuccession.verdancy_step(float(w.get("verdancy", 0.5))), int(bool(w.get("overgrowth", true))),
		int(bool(w.get("rubble", true))), int(bool(w.get("on", false))), _tier(),
		roundi(c.x / 64.0), roundi(c.y / 64.0)]


func _check() -> void:
	if not _wanted():
		if not _built_sig.is_empty() or _building or not _jobs.is_empty():
			_clear()
		_waited = 0
		return
	var sig := signature()
	if sig.is_empty() or sig == _built_sig or sig == _task_sig or (_building and sig == _pending_sig):
		_waited = 0
		return
	if _task >= 0:
		return
	if _building or not _jobs.is_empty():
		_clear()   # the street changed while it was being built
	if not FramePacer.claim("ruin_succession", _waited):
		_waited += 1
		return
	_waited = 0
	_start(sig)


func _start(sig: String) -> void:
	var lay := _ruins.layer
	var tier := _tier()
	var prof := RenderProfile.ruin_profile(tier)
	var lat := float(_loader.get("_lat"))
	var inp_seed := int(roundf(lat * 1000.0)) & 0xFFFF
	var regions: Array = []
	for r: Dictionary in lay.regions:
		regions.append({"poly": r["poly"], "rec": (r["rec"] as Dictionary).duplicate(true)})
	var inp := {
		"houses": (_loader.call("get_osm_buildings") as Array).duplicate(),
		"roads": (_loader.call("get_osm_roads") as Array).duplicate(),
		"water": (_loader.get("_water_data") as Array).duplicate(),
		"regions": regions, "recs": lay.recs_all().duplicate(true), "world": lay.world.duplicate(),
		"now_y": _ruins.now_y(), "centre": SiteCentre.xz(_loader), "radius": float(prof["radius_m"]),
		"seed": int(roundf(lat * 1000.0)) & 0xFFFF,
		"caps": {"woody": int(prof["woody"]), "grass": int(prof["grass"]), "rubble": int(prof["rubble"])},
		"trees": RuinSuccession.pick_species(RuinSuccession.allowed(RuinSuccession.PIONEER_TREES, lat), int(inp_seed), 3),
		"shrubs": RuinSuccession.pick_species(RuinSuccession.allowed(RuinSuccession.PIONEER_SHRUBS, lat), int(inp_seed), 2),
	}
	_out.clear()
	_task_sig = sig
	_t_start = Time.get_ticks_msec()
	builds += 1
	_task = WorkerThreadPool.add_task(_work.bind(inp, _out), false, "ruin succession points")
	if log:
		print("ruin-succession: points task started (%d houses, %d roads)" % [(inp["houses"] as Array).size(), (inp["roads"] as Array).size()])


static func _work(inp: Dictionary, out: Dictionary) -> void:
	var excl := VegExclusionBuilder.build_index(
		VegExclusionBuilder.build_all(inp["houses"], [], inp["water"], 0.25, 0.0, 1.5, true, false),
		maxf(2000.0, float(inp["radius"]) * 2.0))
	inp["excl"] = excl
	var res := RuinSuccession.generate(inp)
	out.merge(res, true)
	out["done"] = true


func _finish() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var sig := _task_sig
	_task_sig = ""
	var t_fin := Time.get_ticks_msec()
	var res := _out.duplicate()
	if res.is_empty() or not _wanted():
		return
	_clear()
	_building = true
	_built_sig = ""
	_pending_sig = sig
	for g in 2:
		_ages[g] = RuinSuccession.age_for(g, _ruins.layer.world, _ruins.now_y())
	if log:
		print("ruin-succession: points done in %d ms" % (Time.get_ticks_msec() - _t_start))
	var woody: Array = res["woody"]
	var grass: Array = res["grass"]
	var rubble: Array = res["rubble"]
	last_counts = {"woody": woody.size(), "grass": grass.size(), "rubble": rubble.size(),
		"houses": int(res.get("n_houses", 0))}
	_jobs.append({"type": "settings"})
	for g in 2:
		var ws: Array = woody.filter(func(r: Dictionary) -> bool: return int(r["group"]) == g)
		var per_sp := {}
		for r: Dictionary in ws:
			var key := str(r["sp"]) + "|" + str(int(r["kind"]))
			if not per_sp.has(key):
				per_sp[key] = []
			(per_sp[key] as Array).append(r)
		for key: String in per_sp:
			var bits := key.split("|")
			var chunks := RuinSuccession.by_chunk(per_sp[key], RuinSuccession.WOODY_CHUNK_M)
			for ck: Vector2i in chunks:
				_jobs.append({"type": "woody", "group": g, "sp": bits[0], "shrub": int(bits[1]) == RuinSuccession.KIND_SHRUB,
					"cx": ck.x, "cz": ck.y, "recs": chunks[ck]})
		var gs: Array = grass.filter(func(r: Dictionary) -> bool: return int(r["group"]) == g)
		var gch := RuinSuccession.by_chunk(gs, RuinSuccession.GRASS_CHUNK_M)
		for ck: Vector2i in gch:
			_jobs.append({"type": "grass", "group": g, "cx": ck.x, "cz": ck.y, "recs": gch[ck]})
		for v in 2:
			var rs: Array = rubble.filter(func(r: Dictionary) -> bool: return int(r["group"]) == g and int(r["variant"]) == v)
			var rch := RuinSuccession.by_chunk(rs, RuinSuccession.RUBBLE_CHUNK_M)
			for ck: Vector2i in rch:
				_jobs.append({"type": "rubble", "group": g, "variant": v, "cx": ck.x, "cz": ck.y, "recs": rch[ck]})
	if log:
		print("ruin-succession: jobs listed in %d ms (%d jobs)" % [Time.get_ticks_msec() - t_fin, _jobs.size()])
	if _jobs.size() == 1:
		_jobs.clear()
		_building = false
		_built_sig = sig
		last_ms = Time.get_ticks_msec() - _t_start


var _pending_sig := ""
var _last_job := ""


func _done() -> void:
	_building = false
	_built_sig = _pending_sig
	last_ms = Time.get_ticks_msec() - _t_start
	_update(true)
	if _loader != null and is_instance_valid(_loader) and _loader.has_method("_apply_vegetation_visibility"):
		_loader.call("_apply_vegetation_visibility")


func _terrain() -> Node3D:
	var main: Variant = _loader.get("_main")
	if main == null or not is_instance_valid(main):
		return null
	return (main as Node).get_node_or_null("Terrain") as Node3D


func _root(root_name: String) -> Node3D:
	var terrain := _terrain()
	if terrain == null:
		return null
	var root := terrain.get_node_or_null(root_name) as Node3D
	if root == null:
		root = Node3D.new()
		root.name = root_name
		terrain.add_child(root)
	return root


func _group_node(root_name: String, group: int) -> Node3D:
	var root := _root(root_name)
	if root == null:
		return null
	var n := root.get_node_or_null(GROUP_NAMES[group]) as Node3D
	if n == null:
		n = Node3D.new()
		n.name = GROUP_NAMES[group]
		root.add_child(n)
	return n


func _env() -> Node:
	return get_tree().root.get_node_or_null("VegetationEnvironmentSync") if is_inside_tree() else null


func _run_job(job: Dictionary) -> void:
	if log:
		print("ruin-succession: job %s %s (%d left) %d ms" % [str(job["type"]), str(job.get("sp", job.get("group", ""))), _jobs.size(), int(max_job_ms)])
	match str(job["type"]):
		"settings":
			var s: Dictionary = _loader.call("_auto_veg_runtime_settings")
			_settings = AutoVegetationRuntime.neutralized_settings(s)
		"woody":
			_job_woody(job)
		"grass":
			_job_grass(job)
		"rubble":
			_job_rubble(job)


func _ground() -> Callable:
	return Callable(_loader, "_ground_height_at")


func _job_woody(job: Dictionary) -> void:
	var g := int(job["group"])
	var gn := _group_node(RuinSuccession.ROOT_NAME, g)
	if gn == null:
		return
	var species := str(job["sp"])
	var shrub := bool(job["shrub"])
	var st := RuinSuccession.settings_for(_settings, species, g, shrub)
	var bs := VegSpeciesCatalog.settings_with_variant(species, st, VegetationCardFactory.SPECS)
	var recs: Array = []
	for r: Dictionary in job["recs"]:
		recs.append({"x": r["x"], "z": r["z"], "yaw": float(r["r"]) * TAU,
			"scale": (0.8 + 0.45 * float(r["r"])) if not shrub else (0.75 + 0.6 * float(r["r"])),
			"born_y": float(r["birth"]) + VegGrowthModel.BASE_YEAR})
	var before := gn.get_child_count()
	var family := VegetationCardFactory.mesh_family(species)
	var vis_end := float(bs.get("auto_visibility_end_m", 1200.0))
	if family == "deciduous" or family == "pine":
		VegetationRuntime._build_canopy_lod_bulk_batches(gn, species, recs, _ground(), false, bs,
			vis_end, int(job["cx"]), int(job["cz"]))
	elif family == "shrub" and VegetationCardFactory.shrub_builder_on(bs):
		# ONE mesh, one batch a chunk (the street's own shrubs have three detail bands, three
		# variants and 32 m cells: 75 MultiMeshes for 37 bushes). A bush in a ruin is looked at
		# from a few metres up to the street's length, so one middle detail does.
		var sk := bs.duplicate()
		sk["shrub_variant_index"] = 0
		sk[VegetationRuntime.KEY_BATCH_SUFFIX] = "v0"
		var mesh := VegetationCardFactory.shrub_mesh(species, sk, SHRUB_DETAIL)
		VegetationRuntime.stamp_growth_pivot(mesh, null, 0.0)
		VegetationRuntime._build_canopy_single_batch(gn, species, recs, _ground(), false, sk, SHRUB_END_M,
			VegetationCardFactory.CanopyLodTier.NEAR, int(job["cx"]), int(job["cz"]), -1.0, mesh, "",
			Vector2(6.0, 24.0), [["c", recs]])
	else:
		return
	for i in range(before, gn.get_child_count()):
		var mi := gn.get_child(i) as MultiMeshInstance3D
		if mi != null:
			_adopt(mi, g, species)


## Gives the batch its own meshes and materials (the generated forest shares the
## cached ones, and its year is the calendar's), registers it, and notes its births.
func _adopt(mi: MultiMeshInstance3D, group: int, species: String) -> void:
	mm_made += 1
	var mm := mi.multimesh
	var mesh := mm.mesh
	if mesh != null:
		var key := "%d|%d" % [group, mesh.get_instance_id()]
		if not _dups.has(key):
			var dup := mesh.duplicate()
			if dup is ArrayMesh:
				for s in (dup as ArrayMesh).get_surface_count():
					var m := (dup as ArrayMesh).surface_get_material(s)
					if m != null:
						(dup as ArrayMesh).surface_set_material(s, m.duplicate())
			_dups[key] = dup
		mm.mesh = _dups[key]
	if mi.material_override != null:
		var okey := "%d|o|%d" % [group, mi.material_override.get_instance_id()]
		if not _dups.has(okey):
			_dups[okey] = mi.material_override.duplicate()
		mi.material_override = _dups[okey]
	var env := _env()
	if env != null:
		env.call("register_multimesh_instance", mi, species)
		for mat: Material in RuinSuccession.materials_of(mi):
			if not (mat in _mats[group]):
				(_mats[group] as Array).append(mat)
			env.call("set_growth_override", mat, float(_ages[group]))
	var births := PackedFloat32Array()
	var n := mm.instance_count
	births.resize(n)
	for i in n:
		births[i] = mm.get_instance_custom_data(i).r
	if not RuinSuccession.is_ascending(births):
		unsorted += 1
	_track(mi, group, "plant", births)


func _track(mi: MultiMeshInstance3D, group: int, kind: String, births: PackedFloat32Array) -> void:
	_tracked.append({"mi": mi, "mm": mi.multimesh, "group": group, "kind": kind, "births": births,
		"n": births.size(), "shown": -2, "age": -99.0})
	_apply_count(_tracked.back(), true)


func _tuft_mat(group: int) -> ShaderMaterial:
	if _tuft_mats[group] == null:
		var m := ShaderMaterial.new()
		m.shader = load(TUFT_SHADER) as Shader
		_tuft_mats[group] = m
	return _tuft_mats[group]


func _job_grass(job: Dictionary) -> void:
	var g := int(job["group"])
	var gn := _group_node(RuinSuccession.ROOT_NAME, g)
	if gn == null:
		return
	var recs: Array = job["recs"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = SwardMesh.tuft_mesh("meadow")
	mm.instance_count = recs.size()
	var births := PackedFloat32Array()
	births.resize(recs.size())
	var ground := _ground()
	for i in recs.size():
		var r: Dictionary = recs[i]
		var x := float(r["x"])
		var z := float(r["z"])
		var rnd := float(r["r"])
		var sc := 0.8 + 0.6 * rnd
		mm.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rnd * TAU * 3.0).scaled(Vector3(sc, 1.0, sc)),
			Vector3(x, float(ground.call(x, z)), z)))
		mm.set_instance_custom_data(i, Color(float(r["birth"]), rnd, 0.7 + 0.6 * fract_of(rnd * 13.1), 0.0))
		births[i] = float(r["birth"])
	var mi := MultiMeshInstance3D.new()
	mi.name = "RuinGrass_%d_%d" % [int(job["cx"]), int(job["cz"])]
	mi.multimesh = mm
	mi.material_override = _tuft_mat(g)
	mi.extra_cull_margin = 2.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	VegetationRuntime.tag_vegetation(mi)
	VegetationRuntime.apply_visibility_range(mi, 0.0, 110.0)
	gn.add_child(mi)
	mm_made += 1
	var env := _env()
	if env != null:
		env.call("register_multimesh_instance", mi, "")
		var mat := _tuft_mat(g)
		if not (mat in _mats[g]):
			(_mats[g] as Array).append(mat)
		env.call("set_growth_override", mat, float(_ages[g]))
	_track(mi, g, "grass", births)


static func fract_of(v: float) -> float:
	return v - floorf(v)


func _job_rubble(job: Dictionary) -> void:
	var g := int(job["group"])
	var gn := _group_node(RuinSuccession.RUBBLE_ROOT, g)
	if gn == null:
		return
	if _rubble_mat == null:
		_rubble_mat = StandardMaterial3D.new()
		_rubble_mat.vertex_color_use_as_albedo = true
		_rubble_mat.roughness = 0.95
		_rubble_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var recs: Array = job["recs"]
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _rubble_mesh(int(job["variant"]))
	mm.instance_count = recs.size()
	var births := PackedFloat32Array()
	births.resize(recs.size())
	var ground := _ground()
	var tones := [Color(0.34, 0.25, 0.17), Color(0.55, 0.54, 0.50), Color(0.50, 0.29, 0.22), Color(0.42, 0.30, 0.22)]
	for i in recs.size():
		var r: Dictionary = recs[i]
		var x := float(r["x"])
		var z := float(r["z"])
		var rnd := float(r["r"])
		var sc := 0.45 + 1.3 * rnd * rnd
		var b := Basis(Vector3.UP, rnd * TAU * 5.0) * Basis(Vector3.RIGHT, (fract_of(rnd * 7.7) - 0.5) * 0.7)
		mm.set_instance_transform(i, Transform3D(b.scaled(Vector3(sc, sc * (0.7 + 0.5 * fract_of(rnd * 3.3)), sc)),
			Vector3(x, float(ground.call(x, z)) + 0.05 * sc, z)))
		var tone: Color = tones[int(r["mat"]) % 4]
		mm.set_instance_color(i, tone * (0.8 + 0.4 * fract_of(rnd * 5.1)))
		births[i] = float(r["birth"])
	var mi := MultiMeshInstance3D.new()
	mi.name = "Rubble_%d_%d_%d" % [int(job["cx"]), int(job["cz"]), int(job["variant"])]
	mi.multimesh = mm
	mi.material_override = _rubble_mat
	mi.extra_cull_margin = 2.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	VegetationRuntime.tag_vegetation(mi)
	VegetationRuntime.apply_visibility_range(mi, 0.0, 180.0)
	gn.add_child(mi)
	mm_made += 1
	_track(mi, g, "rubble", births)


var _rubble_meshes := {}


func _rubble_mesh(variant: int) -> ArrayMesh:
	if not _rubble_meshes.has(variant):
		_rubble_meshes[variant] = RuinSuccession.rubble_mesh(variant)
	return _rubble_meshes[variant]


# ----------------------------------------------------------------- update ----

## Follows the years: the shown counts and the groups' growth_year. Cheap (a binary
## search per batch), and builds nothing.
func _update(force: bool) -> void:
	if _ruins == null or not is_instance_valid(_ruins):
		return
	var world := _ruins.layer.world
	var now_y := _ruins.now_y()
	var env := _env()
	for g in 2:
		var age := RuinSuccession.age_for(g, world, now_y)
		if force or absf(age - float(_ages[g])) >= COUNT_STEP * 0.4:
			_ages[g] = age
			for m: Material in _mats[g]:
				if env != null and is_instance_valid(m):
					env.call("set_growth_override", m, age)
			for root_name: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
				var terrain := _terrain()
				if terrain == null:
					continue
				var rt := terrain.get_node_or_null(root_name)
				var gn := rt.get_node_or_null(GROUP_NAMES[g]) if rt != null else null
				if gn != null:
					gn.set_meta(&"age", age)
	for t: Dictionary in _tracked:
		_apply_count(t, force)


func _apply_count(t: Dictionary, force: bool) -> void:
	var g := int(t["group"])
	var age := float(_ages[g])
	if not force and int(t["shown"]) != -2 and absf(age - float(t["age"])) < COUNT_STEP:
		return
	t["age"] = age
	var n := RuinSuccession.born_count(t["births"], age)
	if n != int(t["shown"]):
		t["shown"] = n
		var mm := t["mm"] as MultiMesh
		if mm != null:
			mm.visible_instance_count = n


# ------------------------------------------------------------------- clear ----

func _release_overrides() -> void:
	var env := _env()
	if env != null:
		for g in 2:
			for m: Material in _mats[g]:
				env.call("clear_growth_override", m)
	_mats = [[], []]


func _clear() -> void:
	_release_overrides()
	_tracked.clear()
	_jobs.clear()
	_dups.clear()
	_tuft_mats = [null, null]
	_ages = [-1.0, -1.0]
	_building = false
	_built_sig = ""
	var terrain := _terrain() if _loader != null and is_instance_valid(_loader) else null
	if terrain == null:
		return
	for root_name: String in [RuinSuccession.ROOT_NAME, RuinSuccession.RUBBLE_ROOT]:
		var root := terrain.get_node_or_null(root_name)
		if root == null:
			continue
		# Detach before freeing (a dying node keeps its name; see VegetationRuntime._clear_children).
		for gn in root.get_children():
			root.remove_child(gn)
			gn.queue_free()
