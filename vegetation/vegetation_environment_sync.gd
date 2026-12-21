extends Node

## Pushes day/night + seasonal (phenology + snow) uniforms to registered
## vegetation ShaderMaterials (~5 Hz). Materials register at MultiMesh rebuild
## time. Wind is handled separately by VegetationWindDriver.

const UPDATE_INTERVAL := 0.2
const FOLIAGE_SHADER := "res://vegetation/foliage.gdshader"
const LEAF_CANOPY_SHADER := "res://vegetation/leaf_canopy.gdshader"
const GRASS_SHADER := "res://vegetation/grass.gdshader"
## The blade, flower and carpet shaders of lawns and meadows (SwardRuntime).
const SWARD_SHADERS := ["res://vegetation/sward/sward_blade.gdshader",
	"res://vegetation/sward/sward_flower.gdshader", "res://vegetation/sward/sward_carpet.gdshader",
	"res://vegetation/ruins/ruin_tuft.gdshader"]
const BARK_SHADER := "res://vegetation/bark.gdshader"
## Phase 3b impostors share the full foliage seasonal uniform set (the shader
## masks its own bark pixels internally).
const IMPOSTOR_SHADER := "res://vegetation/veg_impostor.gdshader"

# Foliage materials (full seasonal response). Parallel arrays keep a per-material
# deciduousness so evergreens vs broadleaves react differently.
var _materials: Array[ShaderMaterial] = []
var _material_species: Dictionary = {}
var _material_deciduousness: Dictionary = {}
# Grass + bark get a lighter seasonal/snow response.
var _grass_materials: Array[ShaderMaterial] = []
var _bark_materials: Array[ShaderMaterial] = []

var _accum := 0.0
var _night_factor := 0.0
## NAN = none. A 3D lens sets the night factor the vegetation should render
## with while it is the only thing rendering (see _poll_main).
var night_override := NAN


func set_night_override(v: float) -> void:
	if is_nan(v) and is_nan(night_override):
		return
	night_override = v
	_force_push = true
var _ambient_energy := VegetationRuntime.DAY_AMBIENT_REF
var _sun_direction := Vector3.UP
# Seasonal state (lerped toward targets so scrubbing/analemma doesn't pop).
var _autumn := 0.0
var _leaf_coverage := 1.0
var _bud := 0.0
var _winter := 0.0
var _summer := 1.0
var _snow := 0.0
var _snow_depth := 0.0
var _grass_growth := 1.0
var _t_autumn := 0.0
var _t_leaf := 1.0
var _t_bud := 0.0
var _t_winter := 0.0
var _t_summer := 1.0
var _t_snow := 0.0
var _t_snow_depth := 0.0
var _t_grass_growth := 1.0


func clear_registered_materials() -> void:
	_materials.clear()
	_material_species.clear()
	_material_deciduousness.clear()
	_grass_materials.clear()
	_bark_materials.clear()
	_growth_override.clear()
	VegetationWindDriver.clear_registered_materials()


static func _deciduousness_for(species: String) -> float:
	# One shared resolution (registry phenology first, string fallback second)
	# lives on VegSpeciesRegistry so the Tune-look preview and this sync can
	# never disagree again — the preview's private copy skipped the registry
	# and rendered spruce/fir/cedar as 80% deciduous.
	return VegSpeciesRegistry.deciduousness_for(species)


func register_material(mat: Material, species: String = "") -> void:
	if mat == null or not (mat is ShaderMaterial):
		return
	var sm := mat as ShaderMaterial
	if sm.shader == null:
		return
	VegetationWindDriver.register_material(mat)
	var path := sm.shader.resource_path
	if path == GRASS_SHADER or path in SWARD_SHADERS:
		if not (sm in _grass_materials):
			_grass_materials.append(sm)
			_force_push = true
			_push_grass(sm)
		return
	if path == BARK_SHADER:
		if not (sm in _bark_materials):
			_bark_materials.append(sm)
			_force_push = true
			_push_bark(sm)
		return
	# leaf_canopy + the Phase 3b impostor share the full foliage seasonal
	# uniform set (deciduousness, autumn, leaf_coverage, spring_bud, winter,
	# snow_amount, sun, night).
	if path != FOLIAGE_SHADER and path != LEAF_CANOPY_SHADER and path != IMPOSTOR_SHADER:
		return
	if sm in _materials:
		if not species.is_empty():
			_material_species[sm] = species
			_material_deciduousness[sm] = _deciduousness_for(species)
		return
	_materials.append(sm)
	# A material registered mid-session has never been written to, so the next
	# frame must push even if the season has settled and nothing changed —
	# otherwise a tree scattered at runtime renders with default uniforms until
	# the weather next moves.
	_force_push = true
	if not species.is_empty():
		_material_species[sm] = species
		_material_deciduousness[sm] = _deciduousness_for(species)
	else:
		_material_deciduousness[sm] = 0.8
	# And at once: this runs before the terrain's own frame work, so a wood
	# redrawn in October stood in summer green for a frame.
	_push_foliage(sm)


func register_mesh(mesh: Mesh, species: String = "") -> void:
	if mesh == null:
		return
	for i in mesh.get_surface_count():
		register_material(mesh.surface_get_material(i), species)


func register_multimesh_instance(mi: MultiMeshInstance3D, species: String = "") -> void:
	if mi == null:
		return
	var resolved := species
	if resolved.is_empty() and mi.name.begins_with("Bulk_"):
		# The runtime's parser, not a raw substr(5): "Bulk_spruce_0_3_4" must
		# resolve to "spruce", not "spruce_0_3_4" — the latter misses the
		# registry, falls to the 0.8 default, and renders an evergreen batch
		# as 80% deciduous.
		resolved = VegetationRuntime.species_from_bulk_name(mi.name)
	register_material(mi.material_override, resolved)
	if mi.multimesh != null:
		register_mesh(mi.multimesh.mesh, resolved)


func register_mesh_instance(mi: MeshInstance3D, species: String = "") -> void:
	if mi == null:
		return
	register_material(mi.material_override, species)
	if mi.mesh != null:
		register_mesh(mi.mesh, species)


func apply_species_tints(species: String, albedo: Color, highlight: Color) -> void:
	# The picked colour → the shader's multiplier (see
	# VegetationCardFactory.tint_multiplier: passing it raw squared the colour).
	var av := VegetationCardFactory.tint_multiplier(albedo,
			VegetationCardFactory.reference_top(species))
	var hv := Vector3(highlight.r, highlight.g, highlight.b)
	var i := 0
	while i < _materials.size():
		var sm := _materials[i]
		if not is_instance_valid(sm):
			_materials.remove_at(i)
			_material_species.erase(sm)
			_material_deciduousness.erase(sm)
			continue
		if str(_material_species.get(sm, "")) == species:
			# A photocard carries its exposure match as a per-material factor.
			var extra: Vector3 = sm.get_meta(VegetationCardFactory.TINT_EXTRA_META, Vector3.ONE)
			sm.set_shader_parameter("albedo_tint", av * extra)
			sm.set_shader_parameter("highlight_tint", hv)
		i += 1


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	# Smoothly approach seasonal targets every frame for pop-free transitions.
	var snap_season := false
	var tree := get_tree()
	if tree != null:
		var main: Node = tree.get_first_node_in_group("main_scene")
		if main != null and main.has_method("has_climelapse_season_override"):
			snap_season = bool(main.call("has_climelapse_season_override"))
	var k := clampf(delta * 2.5, 0.0, 1.0)
	if snap_season:
		_autumn = _t_autumn
		_leaf_coverage = _t_leaf
		_bud = _t_bud
		_winter = _t_winter
		_summer = _t_summer
		_snow = _t_snow
		_snow_depth = _t_snow_depth
		_grass_growth = _t_grass_growth
	else:
		_autumn = lerpf(_autumn, _t_autumn, k)
		_leaf_coverage = lerpf(_leaf_coverage, _t_leaf, k)
		_bud = lerpf(_bud, _t_bud, k)
		_winter = lerpf(_winter, _t_winter, k)
		_summer = lerpf(_summer, _t_summer, k)
		_snow = lerpf(_snow, _t_snow, k)
		_snow_depth = lerpf(_snow_depth, _t_snow_depth, k)
		_grass_growth = lerpf(_grass_growth, _t_grass_growth, k)
	_accum += delta
	var due := _accum >= UPDATE_INTERVAL
	if due:
		_accum = 0.0
		_poll_main()
		# The freed-material sweep is deliberately kept on THIS branch rather
		# than inside _push_uniforms(): the push is now skipped on most frames,
		# and a sweep that only ran when the push ran would stop reaping freed
		# materials as soon as the season settled — a slow leak.
		_sweep_freed()
	# _push_uniforms() used to run EVERY frame on both branches, issuing ~10
	# set_shader_parameter() calls per foliage material, ~8 per grass material
	# and 2 per bark material — thousands of RenderingServer calls per frame for
	# values that had stopped moving. The lerp above is asymptotic and never
	# lands exactly on its target, so "did it change?" has to be an epsilon
	# test, not equality. It is self-tuning: at ordinary speed the season
	# converges within a second and the push stops; at a high time scale the
	# targets keep moving and it pushes every frame, which is correct.
	# Evaluate the dirty test FIRST: `due or _uniforms_dirty()` short-circuits
	# when due is true, so _uniforms_dirty() never ran and never consumed
	# _force_push — the latch stayed set and bought a redundant extra push on
	# the next quiet frame.
	var dirty := _uniforms_dirty()
	if due or dirty:
		_push_uniforms()


## Takes the season the world asks for at once and writes it to every material,
## so the very next frame is drawn with it. For a run that steps through the
## year between two frames (SolarAccessStudy).
func apply_now() -> void:
	_poll_main()
	_autumn = _t_autumn
	_leaf_coverage = _t_leaf
	_bud = _t_bud
	_winter = _t_winter
	_summer = _t_summer
	_grass_growth = _t_grass_growth
	_push_uniforms()


func _poll_main() -> void:
	var tree := get_tree()
	if tree == null:
		return
	var main: Node = tree.get_first_node_in_group("main_scene")
	if main == null:
		return
	if main.has_method("get_vegetation_night_factor"):
		_night_factor = float(main.call("get_vegetation_night_factor"))
	# A graph lens (Globe / bubble / section) renders with a readable-at-night
	# ambient FLOOR the veg shaders never see: they take their night from
	# this signal and multiply every fill by (1 - night), so a canopy printed
	# black in the Globe at night over a lit floor. While a lens is live it
	# hands over a lifted night factor (graph_soi_preview_service
	# ._sync_lens_env); first person never sets it. No shader change.
	if not is_nan(night_override):
		_night_factor = night_override
	if main.has_method("get_vegetation_ambient_energy"):
		_ambient_energy = float(main.call("get_vegetation_ambient_energy"))
	if main.has_method("get_vegetation_sun_direction"):
		var dir: Variant = main.call("get_vegetation_sun_direction")
		if dir is Vector3 and (dir as Vector3).length_squared() > 1e-6:
			_sun_direction = (dir as Vector3).normalized()
	if main.has_method("get_season_signals"):
		var s: Dictionary = main.call("get_season_signals")
		_t_autumn = float(s.get("autumn", 0.0))
		var doy_v: Variant = main.get("day_of_year")
		var lat_v: Variant = main.get("latitude")
		if doy_v != null and lat_v != null:
			set_early_autumn(SeasonModel.to_nh_doy(int(doy_v), float(lat_v)), float(s.get("seasonality", 1.0)))
		_t_leaf = float(s.get("leaf_coverage", 1.0))
		_t_bud = float(s.get("bud", 0.0))
		_t_winter = float(s.get("winter", 0.0))
		_t_summer = float(s.get("summer", 1.0))
		_t_grass_growth = float(s.get("grass_growth", 1.0))
	if main.has_method("get_snow_amount"):
		_t_snow = clampf(float(main.call("get_snow_amount")), 0.0, 1.0)
	if main.has_method("get_snow_depth_m"):
		_t_snow_depth = clampf(float(main.call("get_snow_depth_m")), 0.0, SeasonModel.SNOW_DEPTH_MAX_M)


## Values last written to the shaders, so a frame that changed nothing can skip
## the whole push. Seeded to NAN so the first frame always pushes.
var _pushed: Dictionary = {}
## Below this, a change is invisible on screen — every one of these uniforms is
## a 0..1 season blend or a normalised direction.
const UNIFORM_EPS := 1.0e-4
## Set when a material is registered mid-session: it has never been written to,
## so it needs one push regardless of whether the season moved.
var _force_push := true


func _uniforms_dirty() -> bool:
	if _force_push:
		_force_push = false
		return true
	if _pushed.is_empty():
		return true
	if absf(float(_pushed.get("night", 1e9)) - _night_factor) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("ambient", 1e9)) - _ambient_energy) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("autumn", 1e9)) - _autumn) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("leaf", 1e9)) - _leaf_coverage) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("bud", 1e9)) - _bud) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("winter", 1e9)) - _winter) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("summer", 1e9)) - _summer) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("snow", 1e9)) - _snow) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("depth", 1e9)) - _snow_depth) > UNIFORM_EPS: return true
	if absf(float(_pushed.get("growth", 1e9)) - _grass_growth) > UNIFORM_EPS: return true
	# The sun sweeps continuously, so this is usually what keeps the push alive
	# during the day — and correctly so, since the foliage lighting follows it.
	var last_sun: Vector3 = _pushed.get("sun", Vector3(1e9, 0.0, 0.0))
	return last_sun.distance_squared_to(_sun_direction) > UNIFORM_EPS * UNIFORM_EPS


## Reap materials whose owning mesh has been freed. Split out of _push_uniforms
## so it keeps running on the 0.2 s cadence even when the push is skipped.
func _sweep_freed() -> void:
	var i := 0
	while i < _materials.size():
		var sm := _materials[i]
		if not is_instance_valid(sm):
			_materials.remove_at(i)
			_material_species.erase(sm)
			_material_deciduousness.erase(sm)
			continue
		i += 1
	i = 0
	while i < _grass_materials.size():
		if not is_instance_valid(_grass_materials[i]):
			_grass_materials.remove_at(i)
			continue
		i += 1
	i = 0
	while i < _bark_materials.size():
		if not is_instance_valid(_bark_materials[i]):
			_bark_materials.remove_at(i)
			continue
		i += 1


## Growth: what year it is (minus VegGrowthModel.BASE_YEAR) and whether growth
## is frozen. The shaders evaluate each plant's size from this one number and
## its instance data (veg_growth.gdshaderinc) — nothing else moves with time.
var _growth_year := 0.0
var _growth_freeze := 0.0


## A material that runs on its OWN year (the ruined street's plants, F-045 4b:
## the ruin's years, not the calendar's). `year_rel` is in the same units as
## set_growth's. Cleared with the registrations; whoever set it sets it again
## when it registers its batches (RuinSuccession.reregister_existing).
var _growth_override := {}


func set_growth_override(mat: Material, year_rel: float) -> void:
	if mat == null:
		return
	_growth_override[mat] = year_rel
	if mat is ShaderMaterial:
		(mat as ShaderMaterial).set_shader_parameter("growth_year", year_rel)


func clear_growth_override(mat: Material) -> void:
	_growth_override.erase(mat)


func growth_override_count() -> int:
	return _growth_override.size()


func set_growth(year_rel: float, frozen: bool) -> void:
	_growth_year = year_rel
	_growth_freeze = 1.0 if frozen else 0.0
	_force_push = true


## Fruit (F-054 slice 5a): the day of year and, per food species, the crop held
## on the trees and the year's fruit (`species -> {held, kg}`). One value per
## species MATERIAL, pushed with the rest in `_push_uniforms` to the leaf-canopy
## and impostor materials only (they alone carry the fruit_* uniforms). A
## species missing from `holds` is unpicked: held = kg = 1, so `drop` stays 0
## and the calendar still swells a food tree. Non-food species stay at 0.
## Slice 5b adds the species' look beside them (OrchardYear.fruit_look):
## fruit_color, fruit_form, fruit_hang and fruit_size, on the same materials.
var _fruit_doy := 1
## The northern day of the year and how seasonal the place is, for the species
## that turn early. 0 = not known yet: nobody turns early.
var _early_doy := 0.0
var _seasonality := 0.0
var _fruit_holds: Dictionary = {}


## `northern_doy` = the day as a northern autumn counts it.
func set_early_autumn(northern_doy: float, seasonality: float) -> void:
	if absf(northern_doy - _early_doy) < 0.5 and absf(seasonality - _seasonality) < 0.01:
		return
	_early_doy = northern_doy
	_seasonality = seasonality
	_force_push = true


func set_fruit(doy: int, holds: Dictionary) -> void:
	_fruit_doy = doy
	_fruit_holds = holds
	_force_push = true


func _push_fruit(sm: ShaderMaterial) -> void:
	var path := sm.shader.resource_path if sm.shader != null else ""
	if path != FOLIAGE_SHADER and path != LEAF_CANOPY_SHADER and path != IMPOSTOR_SHADER:
		return
	var species := str(_material_species.get(sm, ""))
	var h: Dictionary = _fruit_holds.get(species, {}) as Dictionary
	var fu := OrchardYear.fruit_uniforms(species, _fruit_doy,
			float(h.get("held", 1.0)), float(h.get("kg", 1.0)))
	sm.set_shader_parameter("fruit_show", float(fu["show"]))
	sm.set_shader_parameter("fruit_swell", float(fu["swell"]))
	sm.set_shader_parameter("fruit_drop", float(fu["drop"]))
	# Slice 5b: what that species' fruit looks like (form 0 = draws nothing).
	var look := OrchardYear.fruit_look(species)
	sm.set_shader_parameter("fruit_color",
			Vector3(float(look["r"]), float(look["g"]), float(look["b"])))
	sm.set_shader_parameter("fruit_form", float(look["form"]))
	sm.set_shader_parameter("fruit_hang", float(look["hang"]))
	sm.set_shader_parameter("fruit_size", float(look["size"]))


func _push_uniforms() -> void:
	_pushed = {
		"night": _night_factor, "ambient": _ambient_energy, "autumn": _autumn,
		"leaf": _leaf_coverage,
		"bud": _bud, "winter": _winter, "summer": _summer, "snow": _snow,
		"depth": _snow_depth, "growth": _grass_growth, "sun": _sun_direction,
	}
	var i := 0
	while i < _materials.size():
		var sm := _materials[i]
		if not is_instance_valid(sm):
			_materials.remove_at(i)
			_material_species.erase(sm)
			_material_deciduousness.erase(sm)
			continue
		_push_foliage(sm)
		i += 1

	i = 0
	while i < _grass_materials.size():
		var gm := _grass_materials[i]
		if not is_instance_valid(gm):
			_grass_materials.remove_at(i)
			continue
		_push_grass(gm)
		i += 1

	i = 0
	while i < _bark_materials.size():
		var bm := _bark_materials[i]
		if not is_instance_valid(bm):
			_bark_materials.remove_at(i)
			continue
		_push_bark(bm)
		i += 1


func _push_foliage(sm: ShaderMaterial) -> void:
	# Impostor night floor = what a lit tree lands on at this instant (pure
	# rule + rationale on VegetationRuntime.impostor_night_floor, where the
	# selftest can pin it — THIS script bare-references autoloads and cannot
	# be loaded under --script). Pushed to the whole foliage set — the lit
	# shaders simply have no such uniform and ignore it.
	var night_amb := VegetationRuntime.impostor_night_floor(_ambient_energy)
	var sun := Vector3(_sun_direction.x, _sun_direction.y, _sun_direction.z)
	sm.set_shader_parameter("night_factor", _night_factor)
	sm.set_shader_parameter("night_ambient_mul", night_amb)
	sm.set_shader_parameter("sun_direction", sun)
	sm.set_shader_parameter("deciduousness", float(_material_deciduousness.get(sm, 0.8)))
	# Some species turn weeks before the wood does (VegSpeciesCatalog).
	sm.set_shader_parameter("autumn", VegSpeciesCatalog.early_autumn(
		str(_material_species.get(sm, "")), _early_doy, _autumn, _seasonality))
	sm.set_shader_parameter("leaf_coverage", _leaf_coverage)
	sm.set_shader_parameter("spring_bud", _bud)
	sm.set_shader_parameter("winter", _winter)
	sm.set_shader_parameter("snow_amount", _snow)
	sm.set_shader_parameter("snow_depth_m", _snow_depth)
	sm.set_shader_parameter("summer", _summer)
	sm.set_shader_parameter("growth_year", float(_growth_override.get(sm, _growth_year)))
	sm.set_shader_parameter("growth_freeze", _growth_freeze)
	_push_fruit(sm)


func _push_grass(gm: ShaderMaterial) -> void:
	var sun := Vector3(_sun_direction.x, _sun_direction.y, _sun_direction.z)
	gm.set_shader_parameter("night_factor", _night_factor)
	gm.set_shader_parameter("sun_direction", sun)
	gm.set_shader_parameter("summer", _summer)
	gm.set_shader_parameter("autumn", _autumn)
	gm.set_shader_parameter("winter", _winter)
	gm.set_shader_parameter("snow_amount", _snow)
	gm.set_shader_parameter("snow_depth_m", _snow_depth)
	gm.set_shader_parameter("growth", _grass_growth)
	gm.set_shader_parameter("growth_year", float(_growth_override.get(gm, _growth_year)))
	gm.set_shader_parameter("growth_freeze", _growth_freeze)


func _push_bark(bm: ShaderMaterial) -> void:
	bm.set_shader_parameter("snow_amount", _snow)
	bm.set_shader_parameter("snow_depth_m", _snow_depth)
	# Bark darkens with the canopy at dusk (it received no night uniform
	# before — lit trunks poked out of near-black foliage).
	bm.set_shader_parameter("night_factor", _night_factor)
	bm.set_shader_parameter("growth_year", float(_growth_override.get(bm, _growth_year)))
	bm.set_shader_parameter("growth_freeze", _growth_freeze)
