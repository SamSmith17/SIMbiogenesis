class_name VineTrellis
extends Node3D

## A trellis (or a patch of ground) planted with one vining crop, placed as a
## PlacedProp ModelRoot through ModelCatalog (`MODEL_ID`). Its record carries
## `trellis_spec` (TrellisForms keys + plant_abs_h). The structure is a plain
## mesh (it collides); the vines are one VineGrower mesh grown through the
## season by vine.gdshader. Look only: what it yields is its graph plant
## node's model.
##
## The clock (twice a second): an annual counts its cycles from the hour it
## was planted; a perennial follows the calendar (bud break to leaf fall, the
## southern hemisphere half a year on), so a grapevine is bare in winter and
## its cordon stands.

const MODEL_ID := "vine_trellis"
const VINE_DRAW_M := 160.0
## Inside this the full mesh, beyond it the far one (a third of the leaves,
## no tendrils or flowers): hop yards and pea rows are 100-170k triangles near.
const NEAR_M := 32.0
const FAR_DETAIL := 0.34
const CACHE_MAX := 12

const _SHADER := preload("res://vegetation/vines/vine.gdshader")

static var _cache: Dictionary = {}
static var _cache_order: Array = []
static var _struct_mat: StandardMaterial3D = null

var spec: Dictionary = {}
var plant_abs_h := 0.0
var _mat: ShaderMaterial = null
var _stats: Dictionary = {}
var _main: Node = null
var _tick := 0.0
var _season := 0.5
var _fixed := -1.0


static func build_node(p_spec: Dictionary = {}, node_name: String = "VineTrellis") -> VineTrellis:
	var t := VineTrellis.new()
	t.name = node_name
	t.spec = TrellisForms.resolve(p_spec)
	t.plant_abs_h = float(t.spec.get("plant_abs_h", 0.0))
	t._build_visuals()
	return t


## The built geometry for a spec (cached by its key).
static func geometry(p_spec: Dictionary) -> Dictionary:
	var key := TrellisForms.key_of(p_spec)
	if _cache.has(key):
		_cache_order.erase(key)
		_cache_order.append(key)
		return _cache[key]
	var g := VineGrower.build(p_spec)
	g["far"] = VineGrower.build(p_spec, FAR_DETAIL)["mesh"]
	_cache[key] = g
	_cache_order.append(key)
	while _cache_order.size() > CACHE_MAX:
		_cache.erase(_cache_order.pop_front())
	return g


func _build_visuals() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	var g := geometry(spec)
	_stats = (g["stats"] as Dictionary).duplicate()
	var sm: ArrayMesh = g["structure"]
	if sm.get_surface_count() > 0:
		var smi := MeshInstance3D.new()
		smi.name = "Mesh"
		smi.mesh = sm
		smi.material_override = _structure_material()
		add_child(smi)
	var vm: ArrayMesh = g["mesh"]
	var crop := VineCrops.info(str(spec["crop"]))
	_mat = ShaderMaterial.new()
	_mat.shader = _SHADER
	_mat.set_shader_parameter("mature", float(crop["mature"]))
	_mat.set_shader_parameter("sen_from", float(crop["sen_from"]))
	_mat.set_shader_parameter("drop_at", float(crop["drop_at"]))
	_mat.set_shader_parameter("pick_at", float(crop["pick_at"]))
	_mat.set_shader_parameter("fallow", 0.0 if VineCrops.is_perennial(str(spec["crop"])) else 0.02)
	var fr: Dictionary = crop["fruit"]
	_mat.set_shader_parameter("unripe", fr["unripe"])
	_mat.set_shader_parameter("autumn", crop["autumn"])
	var vmi := MeshInstance3D.new()
	vmi.name = "Vines"
	vmi.mesh = vm
	vmi.material_override = _mat
	vmi.set_meta("skip_prop_collision", true)
	vmi.visibility_range_end = NEAR_M
	vmi.visibility_range_end_margin = 4.0
	vmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(vmi)
	var fm: ArrayMesh = g.get("far", null)
	if fm != null:
		var fmi := MeshInstance3D.new()
		fmi.name = "VinesFar"
		fmi.mesh = fm
		fmi.material_override = _mat
		fmi.set_meta("skip_prop_collision", true)
		fmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		fmi.visibility_range_begin = NEAR_M
		fmi.visibility_range_begin_margin = 4.0
		fmi.visibility_range_end = VINE_DRAW_M
		fmi.visibility_range_end_margin = 12.0
		fmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		add_child(fmi)
	else:
		vmi.visibility_range_end = VINE_DRAW_M
		vmi.visibility_range_end_margin = 12.0
	set_meta("vine_trellis", true)
	_apply_season()


static func _structure_material() -> StandardMaterial3D:
	if _struct_mat == null:
		_struct_mat = StandardMaterial3D.new()
		_struct_mat.vertex_color_use_as_albedo = true
		_struct_mat.vertex_color_is_srgb = true
		_struct_mat.roughness = 0.62
		_struct_mat.metallic = 0.25
	return _struct_mat


func configure_from_record(rec: Dictionary) -> void:
	if rec.get("trellis_spec") is Dictionary and (rec["trellis_spec"] as Dictionary).has("plant_abs_h"):
		plant_abs_h = float((rec["trellis_spec"] as Dictionary)["plant_abs_h"])
	elif rec.has("plant_abs_h"):
		plant_abs_h = float(rec["plant_abs_h"])
	_update_clock()


func _ready() -> void:
	_main = _find_main()
	_update_clock()
	var driver := get_node_or_null("/root/VegetationWindDriver")
	if driver != null and driver.has_method("register_material"):
		driver.call("register_material", _mat)


func _process(delta: float) -> void:
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.5
	_update_clock()


func _find_main() -> Node:
	var n: Node = self
	while n != null:
		if n.has_method("get_absolute_hours"):
			return n
		n = n.get_parent()
	var tree := get_tree()
	return tree.current_scene if tree != null else null


func _update_clock() -> void:
	if _main == null or not _main.has_method("get_absolute_hours"):
		_apply_season()
		return
	var now := float(_main.call("get_absolute_hours"))
	var month := int(_main.get("month")) if _main.get("month") != null else 6
	var day := int(_main.get("day")) if _main.get("day") != null else 15
	var lat := float(_main.get("latitude")) if _main.get("latitude") != null else 45.0
	_season = VineCrops.season_f(str(spec["crop"]), (now - plant_abs_h) / 24.0,
		day_of_year(month, day), lat)
	_apply_season()


static func day_of_year(month: int, day: int) -> float:
	var before := [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334]
	return float(before[clampi(month, 1, 12) - 1] + clampi(day, 1, 31))


func _apply_season() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("season_f", _season)
	_mat.set_shader_parameter("fixed_f", _fixed)


## Hold the vines at a share of their season (checks and looks; -1 = the clock).
func set_fixed_f(f: float) -> void:
	_fixed = f
	_apply_season()


## Set the wind by hand (studios; the world's driver sets it on its own).
func set_wind(speed_ms: float, downwind: Vector2) -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("wind_speed_ms", speed_ms)
	_mat.set_shader_parameter("wind_direction", downwind)


func season_f() -> float:
	return _fixed if _fixed >= 0.0 else _season


func stats() -> Dictionary:
	return _stats.duplicate()


func crop_id() -> String:
	return str(spec["crop"])


func form_id() -> String:
	return str(spec["form"])


const LIBRARY_PATH := "user://vinelab_library.json"


## The graph preset for a trellis: the library's vining-crop plant preset for
## its crop (the same form when there is one), carrying this spec, its bed
## area and the season's harvest.
static func graph_preset(p_spec: Dictionary) -> Dictionary:
	var r := TrellisForms.resolve(p_spec)
	var crop := str(r["crop"])
	var form := str(r["form"])
	var best: Dictionary = {}
	var exact := false
	var any_vine: Dictionary = {}
	for p in ComponentPresets.PLANTS:
		var pd: Dictionary = p
		var sp: Dictionary = pd.get("specs", {}) as Dictionary
		if not sp.has("vine_crop"):
			continue
		if any_vine.is_empty():
			any_vine = pd
		if str(sp["vine_crop"]) != crop:
			continue
		var pf := str((sp.get("trellis_spec", {}) as Dictionary).get("form", ""))
		if best.is_empty() or (pf == form and not exact):
			best = pd
			exact = pf == form
	if best.is_empty():
		best = any_vine
	var out: Dictionary = best.duplicate(true)
	var sp2: Dictionary = out["specs"]
	var ts := {"crop": crop, "form": form, "length_m": r["length_m"], "width_m": r["width_m"],
		"height_m": r["height_m"]}
	if float(p_spec.get("spacing_m", 0.0)) > 0.0:
		ts["spacing_m"] = r["spacing_m"]
	sp2["trellis_spec"] = ts
	sp2["vine_crop"] = crop
	var fp := TrellisForms.footprint(r)
	sp2["area_m2"] = snappedf(maxf(fp.x * fp.y, 0.5), 0.1)
	sp2["model_id"] = MODEL_ID
	if not exact or not str(p_spec.get("name", "")).is_empty():
		var nm := str(p_spec.get("name", ""))
		if nm.is_empty():
			nm = "%s, %s" % [VineCrops.label(crop), str(TrellisForms.LABELS.get(form, form)).to_lower()]
		out["label"] = nm
		sp2["name"] = nm
	return out


## The player's saved trellises: [{id, name, spec}].
static func load_library(path: String = LIBRARY_PATH) -> Array:
	if not FileAccess.file_exists(path):
		return []
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if d is Dictionary and (d as Dictionary).get("designs") is Array:
		return ((d as Dictionary)["designs"] as Array).filter(func(e): return e is Dictionary)
	return []


static func save_to_library(id: String, name: String, p_spec: Dictionary, path: String = LIBRARY_PATH) -> void:
	var lib := load_library(path)
	var keep: Array = []
	for e in lib:
		if str((e as Dictionary).get("id", "")) != id:
			keep.append(e)
	var s := TrellisForms.resolve(p_spec)
	s.erase("plant_abs_h")
	keep.append({"id": id, "name": name, "spec": s})
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "designs": keep}, "\t"))


static func forget(id: String, path: String = LIBRARY_PATH) -> void:
	var lib := load_library(path)
	var keep: Array = []
	for e in lib:
		if str((e as Dictionary).get("id", "")) != id:
			keep.append(e)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "designs": keep}, "\t"))


## What the kit packs to: steel panels / posts / wire, string, seed.
static func packed_spec(s: Dictionary) -> Dictionary:
	var r := TrellisForms.resolve(s)
	var mass := 6.0
	var steel := 0.0
	for m in TrellisForms.members(r):
		var md: Dictionary = m
		var ln := (md["a"] as Vector3).distance_to(md["b"] as Vector3)
		var rr := float(md["r"])
		var col: Color = md["col"]
		var dens := 7850.0
		if str(md["kind"]) in ["pole", "beam"] or col == TrellisForms.C_WOOD or col == TrellisForms.C_POLE:
			dens = 550.0
		elif str(md["kind"]) == "string":
			dens = 600.0
		steel += PI * rr * rr * ln * dens
	mass += steel
	var L := float(r["length_m"])
	var form := str(r["form"])
	if form in ["hop_yard", "vineyard", "pergola"]:
		return {"w_m": minf(L + 0.6, 6.2), "d_m": 0.6, "h_m": 0.5, "mass_kg": snappedf(mass, 1.0),
			"form": "bundle", "source": "computed"}
	if form == "ground" or form == "climb":
		return {"w_m": 0.4, "d_m": 0.3, "h_m": 0.2, "mass_kg": 2.0, "form": "crate", "source": "computed"}
	return {"w_m": 4.9 if form == "tunnel" else maxf(L, 1.2), "d_m": 1.3, "h_m": 0.3,
		"mass_kg": snappedf(mass, 1.0), "form": "panel_stack", "source": "computed"}
