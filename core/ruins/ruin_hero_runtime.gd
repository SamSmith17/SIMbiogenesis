class_name RuinHeroRuntime
extends Node

## Ruins and reclamation, Phase 5 (F-045): draws RuinHero's geometry on the few
## mapped houses nearest the SITE CENTRE (SiteCentre.xz, not the camera): a
## fixed set, picked again only when the marker moves, the world's ruin record
## changes or the street is rebuilt (a house styled, replaced or given its own
## record). A child of RuinRuntime ("Heroes", ruins().heroes()).
##
##   - Each hero is up to three meshes: what stands inside it (Terrain/RuinHeroes),
##     its plants and its creepers (Terrain/RuinHeroPlants: hidden with "Show
##     vegetation" off).
##   - Arrays are worked out on a worker (RuinHero.build, VineGrower.build_arrays);
##     the main thread only makes one mesh a frame, behind a FramePacer claim.
##   - A moving year rebuilds a hero only when its holes move (RuinHero.cond_key);
##     how far its creepers have come is a uniform.
##   - Visibility ranges are set once, when a mesh is made (never swept).
## LOOK ONLY: nothing in the simulation reads it and nothing is saved.

const CHECK_S := 0.5
const CAND_SLICE_US := 2500
const STRUCT_END_M := 420.0
const STRUCT_MARGIN_M := 60.0
const PLANT_END_M := 190.0
const PLANT_MARGIN_M := 45.0
const VINE_END_M := 150.0
const VINE_MARGIN_M := 35.0
const PARTS := ["struct", "plants", "vines"]

const _STRUCT_SHADER := preload("res://core/ruins/ruin_hero.gdshader")
const _PLANT_SHADER := preload("res://vegetation/ruins/ruin_hero_plant.gdshader")
const _VINE_SHADER := preload("res://vegetation/vines/vine.gdshader")

## Off = nothing is built and what stands is removed (checks, benches).
var enabled := true
var log := false
## How often the set was picked, heroes built, and the slowest main-thread job.
var picks := 0
var builds := 0
var meshes_made := 0
var max_job_ms := 0.0
## The first mesh of each part compiles its shader: {part: ms}; `max_steady_ms` is every job after.
var first_ms := {}
var max_steady_ms := 0.0

var _ruins: RuinRuntime
var _loader: Node
var _chk := 0.0
var _pick_sig := ""
var _cands_sig := ""
var _cands: Array = []
var _cand_c := PackedVector2Array()
var _cand_at := -1               # >= 0: the candidates are being listed, a slice a frame
var _cand_skip := {}
var _cand_half := 0.0
var _cand_houses: Array = []
var _picked: Array = []          # RuinHero.pick entries, each with "params" and "base_y"
var _heroes := {}                # tag -> {key, want, desc, nodes {part: MeshInstance3D}, vine_mat, vine_key, vine_arr, stats}
var _queue: Array = []           # tags waiting for a worker
var _task := -1
var _task_tag := ""
var _task_key := ""
var _out := {}
var _jobs: Array = []            # {tag, part, arr, origin, key}
var _bwait := 0
var _noise := PackedByteArray()
var _struct_mat: ShaderMaterial
var _plant_mat: ShaderMaterial
var _shown := true
var _wind_t := 0.0


func setup(ruins: RuinRuntime, loader: Node) -> void:
	_ruins = ruins
	_loader = loader


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func is_busy() -> bool:
	return _cand_at >= 0 or _task >= 0 or not _queue.is_empty() or not _jobs.is_empty()


## The tags of the picked houses, nearest the site centre first.
func picked_tags() -> PackedStringArray:
	var out := PackedStringArray()
	for p: Dictionary in _picked:
		out.append(str(p["tag"]))
	return out


## One hero's facts (checks): {desc, stats, key, nodes} or {}.
func hero(tag: String) -> Dictionary:
	return _heroes.get(tag, {})


## Draw them or not (a bench's on / off). Nothing is built or freed.
func set_shown(on: bool) -> void:
	_shown = on
	for root_name: String in [RuinHero.STRUCT_ROOT, RuinHero.PLANT_ROOT]:
		var all := _all(root_name, false)
		if all != null:
			all.visible = on


func stats() -> Dictionary:
	var out := {"heroes": 0, "tris": 0, "struct_tris": 0, "plant_tris": 0, "vine_tris": 0, "draws": 0,
		"picked": _picked.size(), "picks": picks, "builds": builds, "meshes": meshes_made,
		"max_job_ms": max_job_ms, "queue": _queue.size(), "max_hero_tris": 0}
	for tag: String in _heroes:
		var he: Dictionary = _heroes[tag]
		var nodes: Dictionary = he.get("nodes", {})
		var t := 0
		for part: String in nodes:
			var mi := nodes[part] as MeshInstance3D
			if mi == null or not is_instance_valid(mi) or mi.mesh == null:
				continue
			var n := int(mi.get_meta("tris", 0))
			out[{"struct": "struct_tris", "plants": "plant_tris", "vines": "vine_tris"}[part]] += n
			out["draws"] += 1
			t += n
		if t > 0:
			out["heroes"] += 1
		out["tris"] += t
		out["max_hero_tris"] = maxi(int(out["max_hero_tris"]), t)
	return out


func _process(delta: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		_finish()
	if not _jobs.is_empty():
		if FramePacer.claim("ruin_hero_mesh", _bwait):
			_bwait = 0
			var t0 := Time.get_ticks_usec()
			var job: Dictionary = _jobs.pop_front()
			var made := _run_job(job)
			var ms := float(Time.get_ticks_usec() - t0) / 1000.0
			max_job_ms = maxf(max_job_ms, ms)
			if first_ms.has(str(job["part"])) or not made:
				max_steady_ms = maxf(max_steady_ms, ms)
			else:
				first_ms[str(job["part"])] = snappedf(ms, 0.1)
			if log and ms > 4.0:
				print("ruin-heroes: %s of %s took %.1f ms" % [str(job["part"]), str(job["tag"]), ms])
		else:
			_bwait += 1
	if _task < 0 and not _queue.is_empty():
		_start()
	if _cand_at >= 0:
		_list_candidates()
	_chk += delta
	if _chk >= CHECK_S:
		_chk = 0.0
		_check()


# ------------------------------------------------------------------ check ----

## The street's houses as candidates, at most CAND_SLICE_US a frame (a city has
## tens of thousands; listed in one go that was a 230 ms frame).
func _list_candidates() -> void:
	var t0 := Time.get_ticks_usec()
	var n := _cand_houses.size()
	while _cand_at < n:
		var cd := RuinHero.candidate_of(_cand_houses[_cand_at], _cand_at, _cand_skip, _cand_half)
		if not cd.is_empty():
			_cands.append(cd)
		_cand_at += 1
		if (_cand_at & 63) == 0 and Time.get_ticks_usec() - t0 > CAND_SLICE_US:
			return
	_cand_at = -1
	_cand_houses = []
	_cand_c = RuinHero.centres_of(_cands)
	_chk = CHECK_S

func _tier() -> int:
	var main: Variant = _ruins.get("_main")
	if main != null and is_instance_valid(main) and main.get("graphics_quality") != null:
		return int(main.get("graphics_quality"))
	return 2


func _wanted() -> bool:
	if not enabled or _ruins == null or not is_instance_valid(_ruins) or _loader == null \
			or not is_instance_valid(_loader):
		return false
	if not _loader.has_method("get_osm_buildings") or not _loader.has_method("street_base_y"):
		return false
	return _ruins.is_active()


## Run the check now (a test that will not wait half a second).
func check_now() -> void:
	_chk = 0.0
	_check()


func _check() -> void:
	if not _wanted():
		if not _heroes.is_empty() or not _picked.is_empty():
			_clear()
		return
	var tier := _tier()
	var n := int(RenderProfile.ruin_profile(tier).get("heroes", 0))
	var houses: Array = _loader.call("get_osm_buildings")
	var street_sig := str(_loader.get("_buildings_built_sig"))
	if street_sig.is_empty() or houses.is_empty() or n <= 0:
		if not _heroes.is_empty() or not _picked.is_empty():
			_clear()
		return
	var centre := SiteCentre.xz(_loader)
	# Who is picked depends on the marker, the tier and the street (a building edited, the
	# world's record changing what is baked into it): never on the camera or the clock.
	if street_sig != _cands_sig:
		_cands_sig = street_sig
		_cands = []
		_cand_c = PackedVector2Array()
		_cand_at = 0
		_cand_houses = houses
		_cand_skip = _loader.call("street_excluded_indices") if _loader.has_method("street_excluded_indices") else {}
		_cand_half = float(_loader.get("_detail_half_extent"))
		_pick_sig = ""
	if _cand_at >= 0:
		return
	var sig := RuinHero.pick_sig(centre, n, street_sig, houses.size())
	if sig != _pick_sig:
		_pick_sig = sig
		_repick(houses, centre, n, street_sig)
	var now_y := _ruins.now_y()
	var wet := float(_ruins.get("_wet"))
	_wind_t += CHECK_S
	for p: Dictionary in _picked:
		var tag := str(p["tag"])
		var params: Dictionary = p["params"]
		var eff := RuinModel.effective(_ruins.layer.world, _ruins.layer.own_for(tag, p["c"]), now_y)
		if not bool(eff["any"]):
			_drop(tag)
			continue
		var ch := RuinModel.channels(float(eff["years"]), float(eff["verdancy"]), float(eff["pace"]), wet,
			RuinModel.wall_mat(int(params.get("wall_mode", 0))), float(params.get("wall_seed", 0.0)), eff["dmg"],
			int(p["roof_class"]))
		var cond := {"roof_loss": float(ch["roof_loss"]), "wall_loss": float(ch["wall_loss"]),
			"vine": float(ch["vine"]), "verd": float(eff["verdancy"]), "tier": tier}
		if not RuinHero.wanted(cond):
			_drop(tag)
			continue
		var desc := RuinHero.describe(tag, params, float(p["base_y"]), cond)
		var key := RuinHero.shape_key(desc) + "#" + RuinHero.cond_key(cond)
		if not _heroes.has(tag):
			_heroes[tag] = {"key": "", "want": "", "nodes": {}, "vine_key": "", "vine_arr": {}, "stats": {}}
		var he: Dictionary = _heroes[tag]
		he["desc"] = desc
		if str(he["want"]) != key:
			he["want"] = key
			if not _queue.has(tag):
				_queue.append(tag)
		var vm := he.get("vine_mat") as ShaderMaterial
		if vm != null:
			_vine_uniforms(vm, cond)
	if _wind_t >= 1.0:
		_wind_t = 0.0
		_push_wind()


func _repick(houses: Array, centre: Vector2, n: int, street_sig: String) -> void:
	picks += 1
	var t_pick := Time.get_ticks_usec()
	var picked := RuinHero.nearest(_cands, centre, n, _cand_c)
	var style := str(_loader.call("get_street_style")) if _loader.has_method("get_street_style") else BuildingStylePacks.DEFAULT_ID
	var keep := {}
	for p: Dictionary in picked:
		var d: Dictionary = houses[int(p["i"])]
		var params := BuildingBuilder.resolve_building_params(d, {}, style)
		var poly: PackedVector2Array = params["poly"]
		if poly.size() < 3:
			continue
		p["params"] = params
		p["base_y"] = float(_loader.call("street_base_y", poly))
		var roof: Dictionary = params["roof"]
		var flat := str(roof.get("shape", "flat")) in ["flat", ""]
		p["roof_class"] = RuinModel.RoofClass.FLAT if flat else RuinModel.roof_class(
			float(BuildingStylePacks.ROOF_MAT_ALPHA.get(str(params.get("roof_material", "shingle")), 1.0)))
		keep[str(p["tag"])] = true
	_picked = picked.filter(func(p: Dictionary) -> bool: return p.has("params"))
	for tag: String in _heroes.keys():
		if not keep.has(tag):
			_drop(tag)
	if log:
		print("ruin-heroes: picked %d of %d houses round (%.0f, %.0f) in %.1f ms" % [_picked.size(), _cands.size(), centre.x, centre.y,
			float(Time.get_ticks_usec() - t_pick) / 1000.0])


func _drop(tag: String) -> void:
	if not _heroes.has(tag):
		return
	var he: Dictionary = _heroes[tag]
	for part: String in (he.get("nodes", {}) as Dictionary):
		var mi := (he["nodes"] as Dictionary)[part] as Node
		if mi != null and is_instance_valid(mi):
			mi.queue_free()
	_heroes.erase(tag)
	_queue.erase(tag)


func _clear() -> void:
	for tag: String in _heroes.keys():
		_drop(tag)
	_picked.clear()
	_pick_sig = ""
	_cands_sig = ""
	_cands = []
	_cand_at = -1
	_cand_houses = []
	_queue.clear()
	_jobs.clear()


# ------------------------------------------------------------------ build ----

func _start() -> void:
	var tag := str(_queue.pop_front())
	if not _heroes.has(tag):
		return
	var he: Dictionary = _heroes[tag]
	if _noise.is_empty():
		_noise = RuinModel.noise_image().get_data()
	_out = {}
	_task_tag = tag
	_task_key = str(he["want"])
	builds += 1
	var inp := {"desc": (he["desc"] as Dictionary).duplicate(), "noise": _noise,
		"vine_key": str(he["vine_key"]), "vine_arr": he["vine_arr"]}
	_task = WorkerThreadPool.add_task(_work.bind(inp, _out), false, "ruin hero")


static func _work(inp: Dictionary, out: Dictionary) -> void:
	var res := RuinHero.build(inp["desc"], inp["noise"])
	var specs: Array = res["vines"]
	var vkey := str(specs)
	var varr: Dictionary = inp["vine_arr"]
	if vkey != str(inp["vine_key"]):
		varr = RuinHero.vine_arrays(specs) if not specs.is_empty() else {}
	out["res"] = res
	out["vine_key"] = vkey
	out["vine_arr"] = varr
	out["done"] = true


func _finish() -> void:
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var tag := _task_tag
	if not _heroes.has(tag) or not _out.has("res"):
		return
	var he: Dictionary = _heroes[tag]
	var res: Dictionary = _out["res"]
	he["key"] = _task_key
	he["stats"] = res["stats"]
	he["open"] = res["open"]
	var vines_new := str(_out["vine_key"]) != str(he["vine_key"])
	he["vine_key"] = _out["vine_key"]
	he["vine_arr"] = _out["vine_arr"]
	var origin: Vector3 = res["origin"]
	_jobs = _jobs.filter(func(j: Dictionary) -> bool: return str(j["tag"]) != tag or (str(j["part"]) == "vines" and not vines_new))
	_jobs.append({"tag": tag, "part": "struct", "arr": res["struct"], "origin": origin})
	_jobs.append({"tag": tag, "part": "plants", "arr": res["plants"], "origin": origin})
	if vines_new:
		_jobs.append({"tag": tag, "part": "vines", "arr": he["vine_arr"], "origin": origin})
	if log:
		print("ruin-heroes: %s built %s" % [tag, str(res["stats"])])


func _terrain() -> Node3D:
	var main: Variant = _loader.get("_main")
	if main == null or not is_instance_valid(main):
		return null
	return (main as Node).get_node_or_null("Terrain") as Node3D


## The node every mesh of a root hangs under (set_shown hides it; the loader's
## "Show vegetation" hides the plant ROOT above it).
func _all(root_name: String, make: bool) -> Node3D:
	var terrain := _terrain()
	if terrain == null:
		return null
	var root := terrain.get_node_or_null(root_name) as Node3D
	if root == null:
		if not make:
			return null
		root = Node3D.new()
		root.name = root_name
		terrain.add_child(root)
		if root_name == RuinHero.PLANT_ROOT and _loader.has_method("_apply_vegetation_visibility"):
			_loader.call("_apply_vegetation_visibility")
	var all := root.get_node_or_null("All") as Node3D
	if all == null:
		if not make:
			return null
		all = Node3D.new()
		all.name = "All"
		all.visible = _shown
		root.add_child(all)
	return all


## True when a mesh was made.
func _run_job(job: Dictionary) -> bool:
	var tag := str(job["tag"])
	if not _heroes.has(tag):
		return false
	var he: Dictionary = _heroes[tag]
	var part := str(job["part"])
	var nodes: Dictionary = he["nodes"]
	var old := nodes.get(part) as MeshInstance3D
	var arr: Dictionary = job["arr"]
	var v: PackedVector3Array = arr.get("v", PackedVector3Array())
	if v.is_empty():
		if old != null and is_instance_valid(old):
			old.queue_free()
		nodes.erase(part)
		return false
	var mesh: ArrayMesh = null
	if part == "vines":
		mesh = VineGrower.arrays_mesh(arr)
	else:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = arr["n"]
		a[Mesh.ARRAY_COLOR] = arr["c"]
		if arr.has("uv"):
			a[Mesh.ARRAY_TEX_UV] = arr["uv"]
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	meshes_made += 1
	var mi := old
	if mi == null or not is_instance_valid(mi):
		var all := _all(RuinHero.STRUCT_ROOT if part == "struct" else RuinHero.PLANT_ROOT, true)
		if all == null:
			return false
		mi = MeshInstance3D.new()
		mi.name = "%s_%s" % [part.substr(0, 1).to_upper(), tag]
		mi.set_meta("skip_prop_collision", true)
		# Set once, here: a range that is swept live crashes the AMD driver.
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		match part:
			"struct":
				mi.visibility_range_end = STRUCT_END_M
				mi.visibility_range_end_margin = STRUCT_MARGIN_M
				mi.material_override = _struct_material()
			"plants":
				mi.visibility_range_end = PLANT_END_M
				mi.visibility_range_end_margin = PLANT_MARGIN_M
				mi.material_override = _plant_material()
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.extra_cull_margin = 0.6
				VegetationRuntime.tag_vegetation(mi)
			_:
				mi.visibility_range_end = VINE_END_M
				mi.visibility_range_end_margin = VINE_MARGIN_M
				var vm := ShaderMaterial.new()
				vm.shader = _VINE_SHADER
				# Nobody's crop: never registered with a season, never picked.
				vm.set_shader_parameter("pick_at", 0.0)
				vm.set_shader_parameter("fallow", 0.0)
				he["vine_mat"] = vm
				mi.material_override = vm
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.extra_cull_margin = 0.6
				VegetationRuntime.tag_vegetation(mi)
		all.add_child(mi)
		nodes[part] = mi
	mi.mesh = mesh
	mi.position = job["origin"]
	mi.set_meta("tris", v.size() / 3)
	if part == "vines":
		var d: Dictionary = he.get("desc", {})
		_vine_uniforms(he["vine_mat"], d)
		_push_wind()
	return true


func _vine_uniforms(vm: ShaderMaterial, cond: Dictionary) -> void:
	var vp := RuinHero.vine_params(float(cond.get("vine", 0.0)), float(cond.get("verd", 0.5)), float(cond.get("roof_loss", 0.0)))
	var key := str(vp)
	if vm.has_meta("vp") and str(vm.get_meta("vp")) == key:
		return
	vm.set_meta("vp", key)
	for k: String in ["fixed_f", "mature", "sen_from", "drop_at", "autumn"]:
		vm.set_shader_parameter(k, vp[k])


func _struct_material() -> ShaderMaterial:
	if _struct_mat == null:
		_struct_mat = ShaderMaterial.new()
		_struct_mat.shader = _STRUCT_SHADER
	return _struct_mat


func _plant_material() -> ShaderMaterial:
	if _plant_mat == null:
		_plant_mat = ShaderMaterial.new()
		_plant_mat.shader = _PLANT_SHADER
	return _plant_mat


## The world's wind for the plants and creepers (the vegetation's own driver).
func _push_wind() -> void:
	if not is_inside_tree():
		return
	var driver := get_node_or_null("/root/VegetationWindDriver")
	if driver == null or not driver.has_method("state"):
		return
	var st: Dictionary = driver.call("state")
	var speed := float(st.get("speed_ms", 2.0))
	var dir: Variant = st.get("direction", Vector2(0, 1))
	var mats: Array = []
	if _plant_mat != null:
		mats.append(_plant_mat)
	for tag: String in _heroes:
		var vm := (_heroes[tag] as Dictionary).get("vine_mat") as ShaderMaterial
		if vm != null:
			mats.append(vm)
	for m: ShaderMaterial in mats:
		m.set_shader_parameter("wind_speed_ms", speed)
		m.set_shader_parameter("gust_intensity", float(st.get("gust_intensity", 0.0)))
		if dir is Vector2:
			m.set_shader_parameter("wind_direction", dir)
