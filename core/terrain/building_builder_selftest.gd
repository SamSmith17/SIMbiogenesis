extends SceneTree

## Headless self-test for BuildingBuilder geometry (pure / offline — no network).
## Run with:
##   godot --headless --path . --script core/terrain/building_builder_selftest.gd
## Exits 0 when all assertions pass, 1 otherwise.

const GRID_RES := 8
const EXTENT_M := 100.0
const SLOPE := 0.2  # ~11° tilt along +X

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	_test_level_roof_on_slope()
	_test_pyramid_apex_on_slope()
	_test_roof_defaults()
	_test_winding_and_normals()
	_test_gabled_ridge()
	_test_ridge_orientation()
	_test_hipped_faces()
	_test_concave_and_degenerate()
	_test_skillion()
	_test_uvs_and_colors()
	_test_materials()
	_test_style_layer()
	_test_style_overrides()
	_test_single_building_parity()
	_test_street_heights()
	_test_street_overhang()
	_test_street_windows_and_glow()
	_test_street_blocks()
	_test_street_ruins()
	_test_street_packs()
	_test_street_variety()
	_test_modal_script()
	_test_facade_elements()
	_test_plan_facade_styles()
	_test_wall_pick()
	_test_messy_footprints_render()
	_test_element_layout()
	_test_building_sort()
	_test_default_colors()
	_test_model_catalog()
	_test_designer()
	_test_roof_ortho_uv2()
	_test_roof_ortho_uv_scale()
	_test_wall_modes()
	_test_roof_pins()
	_test_roof_pieces_style()
	_test_match_pass_look()
	if _failures == 0:
		print("BUILDING SELFTEST PASS  (%d checks)" % _checks)
		quit(0)
	else:
		print("BUILDING SELFTEST FAIL  (%d of %d checks failed)" % [_failures, _checks])
		quit(1)


## Roof UV2 carries geo-registered plan coordinates over the central ortho
## square: (0,0) = NW corner (x=−500, z=−500), (1,1) = SE — matching the
## terrain drape's UV convention (image row 0 = north = −Z). Both merged and
## single-building paths share _append_footprint, so parity is exact.
func _test_roof_ortho_uv2() -> void:
	var grid := _tilted_grid()
	var span := BuildingBuilder.ORTHO_HALF_EXTENT_M * 2.0

	# 1. Origin-centred footprint, gabled roof: UV2 present, mean ≈ (0.5, 0.5).
	var poly := _square_poly(5.0)
	var roof := {"shape": "gabled", "angle_deg": 30.0, "source": "osm"}
	var data := _mesh_data(poly, 8.0, roof, grid)
	var surfaces: Array = data["surfaces"]
	_check("uv2: two surfaces", surfaces.size() >= 2)
	if surfaces.size() < 2:
		return
	var roof_s: Dictionary = surfaces[1]
	var uv2s_v = roof_s["uv2s"]
	_check("uv2: roof surface has UV2", uv2s_v != null)
	if uv2s_v == null:
		return
	var uv2s: PackedVector2Array = uv2s_v
	var verts: PackedVector3Array = roof_s["verts"]
	_check("uv2: one per roof vertex", uv2s.size() == verts.size(),
		"%d vs %d" % [uv2s.size(), verts.size()])
	var mean := Vector2.ZERO
	for uv in uv2s:
		mean += uv
	mean /= float(maxi(uv2s.size(), 1))
	_check("uv2: origin footprint centres at (0.5, 0.5)",
		mean.distance_to(Vector2(0.5, 0.5)) < 0.02, str(mean))

	# 2. Exact mapping + orientation: UV2 = plan/span + 0.5 per vertex, and V
	# grows with +Z (north edge of the patch = image row 0 = v 0).
	var mapping_ok := true
	for i in uv2s.size():
		var expect := Vector2(verts[i].x / span + 0.5, verts[i].z / span + 0.5)
		if uv2s[i].distance_to(expect) > 1e-4:
			mapping_ok = false
			break
	_check("uv2: exact plan/span mapping (north = v0)", mapping_ok)

	# 3. Offset footprint: +400 m east → mean x ≈ 0.9; 900 m → outside 0..1.
	var poly_e := PackedVector2Array()
	for p in _square_poly(5.0):
		poly_e.append(p + Vector2(400.0, 0.0))
	var data_e := _mesh_data(poly_e, 8.0, roof, grid)
	var uv2_e: PackedVector2Array = (data_e["surfaces"] as Array)[1]["uv2s"]
	var mean_e := Vector2.ZERO
	for uv in uv2_e:
		mean_e += uv
	mean_e /= float(maxi(uv2_e.size(), 1))
	_check("uv2: +400 m footprint maps to x ≈ 0.9",
		absf(mean_e.x - 0.9) < 0.02 and absf(mean_e.y - 0.5) < 0.02, str(mean_e))
	var poly_out := PackedVector2Array()
	for p in _square_poly(5.0):
		poly_out.append(p + Vector2(900.0, 0.0))
	var data_out := _mesh_data(poly_out, 8.0, roof, grid)
	var uv2_out: PackedVector2Array = (data_out["surfaces"] as Array)[1]["uv2s"]
	var outside := true
	for uv in uv2_out:
		if uv.x <= 1.0:
			outside = false
			break
	_check("uv2: 900 m footprint lands outside 0..1", outside)

	# 4. COLOR.a pitched/flat flag is untouched by the UV2 channel.
	var cols: PackedColorArray = roof_s["colors"]
	_check("uv2: pitched roof keeps COLOR.a = 1",
		cols.size() > 0 and cols[0].a > 0.5)
	var data_flat := _mesh_data(poly, 8.0, {"shape": "flat", "source": "osm"}, grid)
	var cols_flat: PackedColorArray = (data_flat["surfaces"] as Array)[1]["colors"]
	var uv2_flat = (data_flat["surfaces"] as Array)[1]["uv2s"]
	_check("uv2: flat roof keeps COLOR.a = 0",
		cols_flat.size() > 0 and cols_flat[0].a < 0.5)
	_check("uv2: flat roof also carries UV2", uv2_flat != null)

	# 5. Single-building parity: same footprint through build_single_building
	# yields identical roof UV2s.
	var d := {"idx": 0, "points": poly, "height_m": 8.0, "tags": {},
		"roof": roof}
	var mi := BuildingBuilder.build_single_building(d, {}, grid, GRID_RES, EXTENT_M, 0.0)
	_check("uv2: single building built", mi != null)
	if mi != null:
		var arrays: Array = mi.mesh.surface_get_arrays(1)
		var single_uv2 = arrays[Mesh.ARRAY_TEX_UV2]
		_check("uv2: single-building roof has UV2", single_uv2 != null)
		if single_uv2 != null:
			var s_uv2: PackedVector2Array = single_uv2
			var parity := s_uv2.size() == uv2s.size()
			if parity:
				for i in s_uv2.size():
					if s_uv2[i].distance_to(uv2s[i]) > 1e-5:
						parity = false
						break
			_check("uv2: merged vs single parity", parity)
		mi.free()


## roof_ortho_uv_scale must track QUALITY_HYPER_HALF_EXTENT (TerrainLoader) —
## [500, 500, 1000, 1500] for Low/Medium/High/Ultra — since ORTHO_HALF_EXTENT_M
## is a fixed 500 baked into roof UV2 at build time. Regression for the bug where
## the hyper branch left ortho_uv_scale at its 1.0 default (correct only by
## coincidence at Low/Medium), producing a position+scale registration error at
## High/Ultra that grows with distance from the site center.
func _test_roof_ortho_uv_scale() -> void:
	var tiers_half_extent := [500.0, 500.0, 1000.0, 1500.0]
	var expect := [1.0, 1.0, 0.5, 1.0 / 3.0]
	for i in tiers_half_extent.size():
		var got := BuildingBuilder.roof_ortho_uv_scale(tiers_half_extent[i])
		_check("roof ortho scale tier %d" % i, absf(got - expect[i]) < 1e-6,
			"got %f expect %f" % [got, expect[i]])
	_check("roof ortho scale guards zero/negative",
		BuildingBuilder.roof_ortho_uv_scale(0.0) == 1.0)


## Wall material modes: tag mapping, size heuristic, determinism, style
## override, and the UV2 (mode + 0.5, seed) channel on the wall surface.
func _test_wall_modes() -> void:
	var small := _square_poly(4.0)   # 64 m² — trailer-town scale
	var big := _square_poly(6.0)     # 144 m² — full-size house

	# Tag mappings win over heuristics.
	_check("wallmode: static_caravan → TRAILER",
		BuildingBuilder.resolve_wall_mode({"building": "static_caravan"}, big)
			== BuildingBuilder.WallMode.TRAILER)
	_check("wallmode: building:material=metal → CORRUGATED",
		BuildingBuilder.resolve_wall_mode({"building:material": "metal"}, big)
			== BuildingBuilder.WallMode.CORRUGATED)
	_check("wallmode: building:material=wood → PLYWOOD",
		BuildingBuilder.resolve_wall_mode({"building:material": "wood"}, small)
			== BuildingBuilder.WallMode.PLYWOOD)
	_check("wallmode: building:material=concrete → STUCCO",
		BuildingBuilder.resolve_wall_mode({"building:material": "concrete"}, small)
			== BuildingBuilder.WallMode.STUCCO)

	# Size heuristic: small untagged footprints land in the trailer-town set.
	var m_small := BuildingBuilder.resolve_wall_mode({"building": "house"}, small)
	_check("wallmode: small house → trailer-town stock",
		m_small == BuildingBuilder.WallMode.TRAILER
			or m_small == BuildingBuilder.WallMode.PLYWOOD
			or m_small == BuildingBuilder.WallMode.CORRUGATED)
	# Deterministic: same footprint, same answer.
	_check("wallmode: deterministic",
		BuildingBuilder.resolve_wall_mode({"building": "house"}, small) == m_small)

	# Style override beats resolution; WALL_MODE_AUTO (−1) defers to it.
	var params := BuildingBuilder.resolve_building_params(
		{"idx": 0, "points": small, "height_m": 8.0,
			"tags": {"building": "static_caravan"}},
		{"wall_mode": BuildingBuilder.WallMode.STUCCO})
	_check("wallmode: style override wins",
		int(params["wall_mode"]) == BuildingBuilder.WallMode.STUCCO)
	var params_auto := BuildingBuilder.resolve_building_params(
		{"idx": 0, "points": small, "height_m": 8.0,
			"tags": {"building": "static_caravan"}},
		{"wall_mode": BuildingBuilder.WALL_MODE_AUTO})
	_check("wallmode: auto defers to tags",
		int(params_auto["wall_mode"]) == BuildingBuilder.WallMode.TRAILER)

	# Wall surface UV2 encodes (mode + 0.5, seed 0..1) on every vertex.
	var data := _mesh_data(small, 8.0, {"shape": "flat", "source": "osm"},
		_tilted_grid(), {"building": "static_caravan"})
	var wall_s: Dictionary = (data["surfaces"] as Array)[0]
	var uv2s_v = wall_s["uv2s"]
	_check("wallmode: wall surface has UV2", uv2s_v != null)
	if uv2s_v != null:
		var uv2s: PackedVector2Array = uv2s_v
		var ok := uv2s.size() > 0
		for uv in uv2s:
			if int(floor(uv.x)) % 16 != BuildingBuilder.WallMode.TRAILER \
					or uv.y < 0.0 or uv.y > 1.0:
				ok = false
				break
		_check("wallmode: UV2 = (TRAILER + 0.5, seed01) on all wall verts", ok)

	# Facade-texture style keys must not break the geometry build — texture
	# loading (and missing-file fallback) is the terrain loader's concern.
	var mi2 := BuildingBuilder.build_single_building(
		{"idx": 0, "points": small, "height_m": 8.0, "tags": {}},
		{"wall_texture": "does_not_exist.png", "wall_tex_w_m": 4.0,
			"wall_tex_h_m": 3.0},
		_tilted_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("wallmode: style with wall_texture builds", mi2 != null)
	if mi2 != null:
		mi2.free()


func _check(label: String, ok: bool, detail: String = "") -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("  FAIL: %s  %s" % [label, detail])


## DEM tilted along +X: elevation = SLOPE * x_world.
func _tilted_grid() -> PackedFloat32Array:
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	for row in GRID_RES:
		for col in GRID_RES:
			var x := -EXTENT_M * 0.5 + EXTENT_M * float(col) / float(GRID_RES - 1)
			elev[row * GRID_RES + col] = SLOPE * x
	return elev


func _square_poly(half: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(-half, -half), Vector2(half, -half),
		Vector2(half, half), Vector2(-half, half)])


func _lowest_corner_sample(poly: PackedVector2Array, elev: PackedFloat32Array) -> float:
	var base := INF
	for p in poly:
		base = minf(base, TerrainBuilder.sample_footing_height(
			p.x, p.y, elev, GRID_RES, EXTENT_M, 0.0))
	return base


func _highest_corner_sample(poly: PackedVector2Array, elev: PackedFloat32Array) -> float:
	var top := -INF
	for p in poly:
		top = maxf(top, TerrainBuilder.sample_footing_height(
			p.x, p.y, elev, GRID_RES, EXTENT_M, 0.0))
	return top


## All surfaces' data for a building built on the given grid.
func _mesh_data(poly: PackedVector2Array, height_m: float, roof: Dictionary,
		grid: PackedFloat32Array, tags: Dictionary = {}) -> Dictionary:
	var buildings := [{"idx": 0, "points": poly, "height_m": height_m, "tags": tags,
		"roof": roof}]
	var node := BuildingBuilder.build_buildings_node(
		buildings, grid, GRID_RES, EXTENT_M, 0.0, null)
	if node == null:
		return {}
	var mi := BuildingBuilder.block_meshes(node)[0]
	var out := {"surface_count": mi.mesh.get_surface_count(),
		"verts": PackedVector3Array(), "normals": PackedVector3Array(),
		"surfaces": []}
	for s in mi.mesh.get_surface_count():
		var arrays: Array = mi.mesh.surface_get_arrays(s)
		(out["surfaces"] as Array).append({
			"verts": arrays[Mesh.ARRAY_VERTEX],
			"normals": arrays[Mesh.ARRAY_NORMAL],
			"uvs": arrays[Mesh.ARRAY_TEX_UV],
			"uv2s": arrays[Mesh.ARRAY_TEX_UV2],
			"colors": arrays[Mesh.ARRAY_COLOR],
		})
		out["verts"] = (out["verts"] as PackedVector3Array) + \
			(arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		out["normals"] = (out["normals"] as PackedVector3Array) + \
			(arrays[Mesh.ARRAY_NORMAL] as PackedVector3Array)
	node.free()
	return out


func _build_vertices(poly: PackedVector2Array, height_m: float, roof: Dictionary) -> PackedVector3Array:
	var data := _mesh_data(poly, height_m, roof, _tilted_grid())
	if data.is_empty():
		return PackedVector3Array()
	return data["verts"]


func _test_level_roof_on_slope() -> void:
	var poly := _square_poly(5.0)
	var height_m := 8.0
	var verts := _build_vertices(poly, height_m,
		{"shape": "flat", "angle_deg": 30.0, "orientation": "along",
			"direction_deg": NAN, "roof_height_m": 0.0})
	_check("flat: mesh built", not verts.is_empty())
	if verts.is_empty():
		return

	var foot_low := _lowest_corner_sample(poly, _tilted_grid())
	var foot_high := _highest_corner_sample(poly, _tilted_grid())
	_check("flat: DEM actually sloped under footprint", foot_high - foot_low > 1.0,
		"corner spread %f" % (foot_high - foot_low))

	var min_y := INF
	var max_y := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)

	# Roof top sits height_m above the HIGHEST corner: the body seats on the
	# uphill terrain so it never buries, and the foundation fills the downhill gap.
	_check("flat: roof top = highest corner + height",
		absf(max_y - (foot_high + height_m)) < 1e-3,
		"max_y %f expected %f" % [max_y, foot_high + height_m])

	# Level-roof invariant: every vertex near the top is at the SAME height
	# (pre-fix the roof followed the terrain and spanned ~SLOPE * 10 m).
	var top_spread := 0.0
	for v in verts:
		if v.y > max_y - 0.5:
			top_spread = maxf(top_spread, max_y - v.y)
	_check("flat: roof is level on slope", top_spread < 1e-3, "spread %f" % top_spread)

	# Foundation invariant: the skirt reaches down to the LOWEST corner (+embed)
	# so the downhill side rests on a plinth instead of floating.
	_check("flat: foundation fills to lowest corner",
		absf(min_y - (foot_low - BuildingBuilder.FOUNDATION_SKIRT_M)) < 1e-3,
		"min_y %f expected %f" % [min_y, foot_low - BuildingBuilder.FOUNDATION_SKIRT_M])


func _test_pyramid_apex_on_slope() -> void:
	var poly := _square_poly(5.0)
	var height_m := 8.0
	var verts := _build_vertices(poly, height_m,
		{"shape": "pyramidal", "angle_deg": 30.0, "orientation": "along",
			"direction_deg": NAN, "roof_height_m": 0.0})
	_check("pyramid: mesh built", not verts.is_empty())
	if verts.is_empty():
		return

	var base_y := _highest_corner_sample(poly, _tilted_grid())
	var max_y := -INF
	for v in verts:
		max_y = maxf(max_y, v.y)
	_check("pyramid: apex = highest corner + height",
		absf(max_y - (base_y + height_m)) < 1e-3,
		"max_y %f expected %f" % [max_y, base_y + height_m])

	# All eave corners level: vertices in the eave band share one height.
	var eave_candidates: Array[float] = []
	for v in verts:
		if v.y > base_y + 0.5 and v.y < max_y - 0.5:
			eave_candidates.append(v.y)
	_check("pyramid: has eave ring", not eave_candidates.is_empty())
	if not eave_candidates.is_empty():
		var lo: float = eave_candidates[0]
		var hi: float = eave_candidates[0]
		for y in eave_candidates:
			lo = minf(lo, y)
			hi = maxf(hi, y)
		_check("pyramid: eaves level on slope", hi - lo < 1e-3, "spread %f" % (hi - lo))


func _test_roof_defaults() -> void:
	var house_poly := _square_poly(4.0)  # 64 m²
	var big_poly := _square_poly(15.0)  # 900 m²
	var long_poly := PackedVector2Array([
		Vector2(-10, -4), Vector2(10, -4), Vector2(10, 4), Vector2(-10, 4)])  # 160 m², aspect 2.5

	var spec := BuildingBuilder.infer_roof_spec({"building": "house"}, house_poly)
	_check("defaults: house → gabled", str(spec["shape"]) == "gabled", "got %s" % spec["shape"])
	_check("defaults: house angle 28°", absf(float(spec["angle_deg"]) - 28.0) < 0.01,
		"got %f" % float(spec["angle_deg"]))
	_check("defaults: provenance default", str(spec.get("source", "")) == "default")

	spec = BuildingBuilder.infer_roof_spec({"building": "warehouse"}, house_poly)
	_check("defaults: warehouse → flat", str(spec["shape"]) == "flat", "got %s" % spec["shape"])

	spec = BuildingBuilder.infer_roof_spec(
		{"building": "house", "roof:shape": "flat"}, house_poly)
	_check("defaults: explicit roof:shape wins", str(spec["shape"]) == "flat",
		"got %s" % spec["shape"])
	_check("defaults: provenance osm", str(spec.get("source", "")) == "osm")

	spec = BuildingBuilder.infer_roof_spec({"building": "yes"}, long_poly)
	_check("defaults: yes small+elongated → gabled", str(spec["shape"]) == "gabled",
		"got %s" % spec["shape"])

	spec = BuildingBuilder.infer_roof_spec({"building": "yes"}, big_poly)
	_check("defaults: yes large → flat", str(spec["shape"]) == "flat", "got %s" % spec["shape"])

	spec = BuildingBuilder.infer_roof_spec(
		{"building": "house", "roof:angle": "40"}, house_poly)
	_check("defaults: gabled keeps tagged angle", absf(float(spec["angle_deg"]) - 40.0) < 0.01,
		"got %f" % float(spec["angle_deg"]))


func _test_winding_and_normals() -> void:
	var ccw := _square_poly(5.0)
	var cw := ccw.duplicate()
	cw.reverse()
	var fixed := BuildingBuilder._ensure_ccw(cw)
	_check("winding: CW square reversed", fixed == ccw or _signed_area(fixed) > 0.0,
		"area %f" % _signed_area(fixed))
	_check("winding: CCW square untouched", BuildingBuilder._ensure_ccw(ccw) == ccw)

	# Build from the CW input on sloped ground: orientation must still come out
	# deterministic — roof up, floor down, walls outward.
	var data := _mesh_data(cw, 8.0, _roof_spec("flat"), _tilted_grid())
	_check("normals: mesh built from CW input", not data.is_empty())
	if data.is_empty():
		return
	var verts: PackedVector3Array = data["verts"]
	var normals: PackedVector3Array = data["normals"]

	var max_y := -INF
	var min_y := INF
	for v in verts:
		max_y = maxf(max_y, v.y)
		min_y = minf(min_y, v.y)

	var up_ok := true
	var down_ok := true
	var wall_ok := true
	var ups := 0
	var downs := 0
	var walls := 0
	for t in range(0, verts.size(), 3):
		var nrm := normals[t]
		var cy := (verts[t].y + verts[t + 1].y + verts[t + 2].y) / 3.0
		if nrm.y > 0.9:
			ups += 1
			if cy < max_y - 0.01:
				up_ok = false  # an up-facing tri that isn't the roof
		elif nrm.y < -0.9:
			downs += 1
			if cy > min_y + 0.01:
				down_ok = false  # a down-facing tri that isn't the floor
		else:
			walls += 1
			var mid := (verts[t] + verts[t + 1] + verts[t + 2]) / 3.0
			if Vector2(nrm.x, nrm.z).dot(Vector2(mid.x, mid.z)) <= 0.0:
				wall_ok = false  # wall normal points into the building
	_check("normals: roof faces up", ups > 0 and up_ok, "ups=%d" % ups)
	_check("normals: floor faces down", downs > 0 and down_ok, "downs=%d" % downs)
	_check("normals: walls face outward", walls > 0 and wall_ok, "walls=%d" % walls)


func _signed_area(poly: PackedVector2Array) -> float:
	var area := 0.0
	for i in poly.size():
		var j := (i + 1) % poly.size()
		area += poly[i].x * poly[j].y - poly[j].x * poly[i].y
	return area * 0.5


func _flat_grid() -> PackedFloat32Array:
	var elev := PackedFloat32Array()
	elev.resize(GRID_RES * GRID_RES)
	elev.fill(0.0)
	return elev


## Build on flat ground (base_y == 0) and return combined {verts, normals}.
func _build_arrays(poly: PackedVector2Array, height_m: float, roof: Dictionary) -> Dictionary:
	return _mesh_data(poly, height_m, roof, _flat_grid())


func _roof_spec(shape: String, angle: float = 30.0, direction: float = NAN,
		orientation: String = "along") -> Dictionary:
	return {"shape": shape, "angle_deg": angle, "orientation": orientation,
		"direction_deg": direction, "roof_height_m": 0.0}


func _rect_poly(hx: float, hz: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)])


func _test_gabled_ridge() -> void:
	# 10×6 rectangle, 30° gable: half_w = 3, rise = 3·tan(30°) ≈ 1.732 (below the
	# 0.3·height clamp), eave = 8 − 1.732, ridge = 8.
	var out := _build_arrays(_rect_poly(5.0, 3.0), 8.0, _roof_spec("gabled"))
	_check("gable: mesh built", not out.is_empty())
	if out.is_empty():
		return
	var verts: PackedVector3Array = out["verts"]
	var normals: PackedVector3Array = out["normals"]
	var rise := 3.0 * tan(deg_to_rad(30.0))
	var eave := 8.0 - rise

	# Every roof vertex is at eave or ridge height, ridge verts on the long axis.
	var heights_ok := true
	var ridge_on_axis := true
	var seen_ridge := false
	var seen_eave := false
	for t in range(0, verts.size(), 3):
		if normals[t].y < 0.1:
			continue
		for k in 3:
			var v := verts[t + k]
			if absf(v.y - 8.0) < 1e-3:
				seen_ridge = true
				if absf(v.z) > 0.01:
					ridge_on_axis = false
			elif absf(v.y - eave) < 1e-3:
				seen_eave = true
			else:
				heights_ok = false
	_check("gable: roof verts at eave or ridge only", heights_ok and seen_ridge and seen_eave)
	_check("gable: ridge parallel to long edge", ridge_on_axis)

	# No flat roof triangles; both slope directions present.
	var pos_z := false
	var neg_z := false
	var no_flat := true
	for t in range(0, verts.size(), 3):
		var nrm := normals[t]
		if nrm.y > 0.1 and (verts[t].y + verts[t + 1].y + verts[t + 2].y) / 3.0 > eave - 0.01:
			if nrm.y > 0.999:
				no_flat = false
			if nrm.z > 0.3:
				pos_z = true
			elif nrm.z < -0.3:
				neg_z = true
	_check("gable: no flat roof tris", no_flat)
	_check("gable: both slopes present", pos_z and neg_z)

	# Gable-end wall fill reaches the ridge (watertight wall/roof boundary).
	var gable_fill := false
	for t in range(0, verts.size(), 3):
		if absf(normals[t].y) < 0.1:
			for k in 3:
				if absf(verts[t + k].y - 8.0) < 1e-3:
					gable_fill = true
	_check("gable: end walls reach ridge", gable_fill)


func _test_ridge_orientation() -> void:
	# orientation=across rotates the ridge 90°: ridge verts on x == 0 instead.
	var out := _build_arrays(_rect_poly(5.0, 3.0), 8.0,
		_roof_spec("gabled", 30.0, NAN, "across"))
	var ok := _ridge_verts_on(out, "x")
	_check("gable: orientation=across rotates ridge", ok)

	# roof:direction=0 pins the ridge along +Z regardless of the long edge.
	out = _build_arrays(_rect_poly(5.0, 3.0), 8.0, _roof_spec("gabled", 30.0, 0.0))
	_check("gable: roof:direction pins ridge", _ridge_verts_on(out, "x"))


## True when every max-height roof vertex sits on the given axis plane.
func _ridge_verts_on(out: Dictionary, zero_coord: String) -> bool:
	if out.is_empty():
		return false
	var verts: PackedVector3Array = out["verts"]
	var normals: PackedVector3Array = out["normals"]
	var max_y := -INF
	for v in verts:
		max_y = maxf(max_y, v.y)
	var ok := false
	for t in range(0, verts.size(), 3):
		if normals[t].y < 0.1:
			continue
		for k in 3:
			var v := verts[t + k]
			if absf(v.y - max_y) < 1e-3:
				ok = true
				var coord := v.x if zero_coord == "x" else v.z
				if absf(coord) > 0.01:
					return false
	return ok


func _test_hipped_faces() -> void:
	var out := _build_arrays(_rect_poly(5.0, 3.0), 8.0, _roof_spec("hipped"))
	_check("hip: mesh built", not out.is_empty())
	if out.is_empty():
		return
	var verts: PackedVector3Array = out["verts"]
	var normals: PackedVector3Array = out["normals"]
	var max_y := -INF
	for v in verts:
		max_y = maxf(max_y, v.y)
	_check("hip: ridge at total height", absf(max_y - 8.0) < 1e-3, "max %f" % max_y)

	var dir_px := false
	var dir_nx := false
	var dir_pz := false
	var dir_nz := false
	for t in range(0, verts.size(), 3):
		var nrm := normals[t]
		if nrm.y < 0.1 or nrm.y > 0.999:
			continue
		if nrm.x > 0.3:
			dir_px = true
		elif nrm.x < -0.3:
			dir_nx = true
		if nrm.z > 0.3:
			dir_pz = true
		elif nrm.z < -0.3:
			dir_nz = true
	_check("hip: four slope directions", dir_px and dir_nx and dir_pz and dir_nz,
		"px=%s nx=%s pz=%s nz=%s" % [dir_px, dir_nx, dir_pz, dir_nz])

	# Ridge verts confined to the shortened segment |x| <= half_len - half_w = 2.
	var seg_ok := true
	for t in range(0, verts.size(), 3):
		for k in 3:
			var v := verts[t + k]
			if absf(v.y - max_y) < 1e-3 and absf(v.x) > 2.01:
				seg_ok = false
	_check("hip: ridge shortened to segment", seg_ok)


func _test_concave_and_degenerate() -> void:
	# L-shaped concave footprint builds clean, roof within [eave, height].
	var l_poly := PackedVector2Array([
		Vector2(0, 0), Vector2(10, 0), Vector2(10, 4),
		Vector2(4, 4), Vector2(4, 10), Vector2(0, 10)])
	var out := _build_arrays(l_poly, 8.0, _roof_spec("gabled"))
	_check("L-shape: mesh built", not out.is_empty())
	if not out.is_empty():
		var verts: PackedVector3Array = out["verts"]
		var ok := true
		for v in verts:
			if v.y > 8.0 + 1e-3:
				ok = false
		_check("L-shape: nothing above total height", ok)

	# Star-shaped footprint (OBB fill « 0.3) falls back to a flat roof.
	var star := PackedVector2Array()
	for i in 10:
		var ang := TAU * float(i) / 10.0
		var rad := 10.0 if i % 2 == 0 else 1.5
		star.append(Vector2(cos(ang) * rad, sin(ang) * rad))
	out = _build_arrays(star, 8.0, _roof_spec("gabled"))
	_check("star: mesh built", not out.is_empty())
	if not out.is_empty():
		var verts: PackedVector3Array = out["verts"]
		var normals: PackedVector3Array = out["normals"]
		var flat_ok := true
		for t in range(0, verts.size(), 3):
			if normals[t].y > 0.1 and normals[t].y < 0.999:
				flat_ok = false
		_check("star: guardrail forces flat roof", flat_ok)


func _test_skillion() -> void:
	var out := _build_arrays(_rect_poly(5.0, 3.0), 8.0, _roof_spec("skillion"))
	_check("skillion: mesh built", not out.is_empty())
	if out.is_empty():
		return
	var verts: PackedVector3Array = out["verts"]
	var normals: PackedVector3Array = out["normals"]
	var max_y := -INF
	for v in verts:
		max_y = maxf(max_y, v.y)
	_check("skillion: capped at total height", max_y <= 8.0 + 1e-3, "max %f" % max_y)
	var sloped := false
	for t in range(0, verts.size(), 3):
		if normals[t].y > 0.1 and normals[t].y < 0.999:
			sloped = true
	_check("skillion: has sloped face", sloped)


func _test_uvs_and_colors() -> void:
	# Two surfaces: walls (0) and roof (1).
	var data := _mesh_data(_square_poly(5.0), 8.0, _roof_spec("flat"), _flat_grid())
	_check("surfaces: exactly 2", int(data.get("surface_count", 0)) == 2,
		"got %d" % int(data.get("surface_count", 0)))
	if data.is_empty():
		return

	# Wall UVs are metric: U spans 0..edge length (10 m per facade), V spans
	# -skirt..height above base.
	var wall: Dictionary = (data["surfaces"] as Array)[0]
	var wuvs: PackedVector2Array = wall["uvs"]
	var wverts: PackedVector3Array = wall["verts"]
	var wnorms: PackedVector3Array = wall["normals"]
	var max_u := -INF
	var min_v := INF
	var max_v := -INF
	var u_in_range := true
	for t in range(0, wverts.size(), 3):
		if absf(wnorms[t].y) > 0.1:
			continue  # skip floor tris sharing the walls surface
		for k in 3:
			var uv := wuvs[t + k]
			max_u = maxf(max_u, uv.x)
			min_v = minf(min_v, uv.y)
			max_v = maxf(max_v, uv.y)
			if uv.x < -0.001 or uv.x > 10.001:
				u_in_range = false
	_check("wall UV: U spans facade length", absf(max_u - 10.0) < 1e-3 and u_in_range,
		"max_u %f" % max_u)
	_check("wall UV: V spans skirt..height",
		absf(min_v + BuildingBuilder.FOUNDATION_SKIRT_M) < 1e-3 and absf(max_v - 8.0) < 1e-3,
		"%f..%f" % [min_v, max_v])

	# Roof UVs are isometric with 3D distances on sloped faces (true metres).
	data = _mesh_data(_rect_poly(5.0, 3.0), 8.0, _roof_spec("gabled"), _flat_grid())
	var roofd: Dictionary = (data["surfaces"] as Array)[1]
	var ruvs: PackedVector2Array = roofd["uvs"]
	var rverts: PackedVector3Array = roofd["verts"]
	var metric_ok := true
	for t in range(0, rverts.size(), 3):
		for k in 3:
			var k2 := (k + 1) % 3
			var d3 := rverts[t + k].distance_to(rverts[t + k2])
			var d2 := ruvs[t + k].distance_to(ruvs[t + k2])
			if absf(d3 - d2) > 0.01:
				metric_ok = false
	_check("roof UV: metric on slopes", metric_ok)

	# COLOR.a encodes pitched (1) vs flat (0) per building for the roof shader.
	var rcols: PackedColorArray = roofd["colors"]
	var pitched_a_ok := rcols.size() > 0
	for ccol in rcols:
		if absf(ccol.a - 1.0) > 0.01:
			pitched_a_ok = false
	_check("roof color: pitched alpha flag", pitched_a_ok)
	data = _mesh_data(_square_poly(5.0), 8.0, _roof_spec("flat"), _flat_grid())
	var fcols: PackedColorArray = ((data["surfaces"] as Array)[1] as Dictionary)["colors"]
	var flat_a_ok := fcols.size() > 0
	for ccol in fcols:
		if absf(ccol.a) > 0.01:
			flat_a_ok = false
	_check("roof color: flat alpha flag", flat_a_ok)

	# OSM colour tags honored; palette deterministic per stable tag.
	var cols := BuildingBuilder.resolve_building_colors({"roof:colour": "red"}, "bldg_1_1")
	_check("colors: roof:colour honored",
		(cols["roof"] as Color).r > 0.9 and (cols["roof"] as Color).g < 0.1)
	var c1 := BuildingBuilder.resolve_building_colors({}, "bldg_5_9")
	var c2 := BuildingBuilder.resolve_building_colors({}, "bldg_5_9")
	var c3 := BuildingBuilder.resolve_building_colors({}, "bldg_100_-42")
	_check("colors: deterministic", c1["wall"] == c2["wall"] and c1["roof"] == c2["roof"])
	_check("colors: tag-dependent", c1["wall"] != c3["wall"] or c1["roof"] != c3["roof"])

	# Stable tag: same poly → same tag; translated poly → a different tag.
	var tag1 := BuildingBuilder.building_tag(_square_poly(5.0))
	var moved := PackedVector2Array()
	for p in _square_poly(5.0):
		moved.append(p + Vector2(50, 50))
	_check("tag: stable", tag1 == BuildingBuilder.building_tag(_square_poly(5.0)))
	_check("tag: position-keyed", tag1 != BuildingBuilder.building_tag(moved))


func _test_materials() -> void:
	var wall := BuildingBuilder.make_wall_material()
	var roof := BuildingBuilder.make_roof_material()
	_check("materials: wall is ShaderMaterial", wall is ShaderMaterial)
	_check("materials: roof is ShaderMaterial", roof is ShaderMaterial)
	_check("materials: wall shader loaded",
		wall is ShaderMaterial and (wall as ShaderMaterial).shader != null)
	_check("materials: roof shader loaded",
		roof is ShaderMaterial and (roof as ShaderMaterial).shader != null)
	_check("materials: independent instances",
		BuildingBuilder.make_wall_material() != wall)


func _test_style_layer() -> void:
	var layer := BuildingStyleLayer.create_empty()
	var ok := layer.set_style("bldg_3_4", {
		"roof_shape": "gabled",
		"roof_pitch_deg": 35.0,
		"wall_color": Color(0.2, 0.4, 0.6, 1.0),
		"height_m": 11.5,
		"base_y_offset_m": -0.5,
		"elements": [{"kind": "door", "edge": 0, "u_m": 2.0, "v_m": 0.0,
			"w_m": 1.0, "h_m": 2.05}],
	})
	_check("style layer: set_style accepts", ok)

	# Round-trip through actual JSON text (what lands on disk).
	var json_text := JSON.stringify(layer.serialize())
	var reparsed: Variant = JSON.parse_string(json_text)
	var layer2 := BuildingStyleLayer.create_empty()
	layer2.deserialize(reparsed as Dictionary)
	var got := layer2.get_style("bldg_3_4")
	_check("style layer: round-trips shape", str(got.get("roof_shape", "")) == "gabled")
	_check("style layer: round-trips height", absf(float(got.get("height_m", 0.0)) - 11.5) < 1e-6)
	var col := BuildingStyleLayer.array_to_color(got.get("wall_color"), Color.BLACK)
	_check("style layer: color survives JSON",
		absf(col.r - 0.2) < 1e-5 and absf(col.g - 0.4) < 1e-5 and absf(col.b - 0.6) < 1e-5)
	var elems: Array = got.get("elements", [])
	_check("style layer: elements survive", elems.size() == 1
		and str((elems[0] as Dictionary).get("kind", "")) == "door")
	_check("style layer: all_tags", layer2.all_tags() == ["bldg_3_4"])
	layer2.remove_style("bldg_3_4")
	_check("style layer: remove", not layer2.has_style("bldg_3_4"))


func _test_style_overrides() -> void:
	var d := {"idx": 0, "points": _rect_poly(5.0, 3.0), "height_m": 8.0,
		"tags": {"building": "house"}}

	# No style: house defaults to gabled (record has no precomputed roof).
	var params := BuildingBuilder.resolve_building_params(d, {})
	_check("params: default roof from tags",
		str((params["roof"] as Dictionary).get("shape", "")) in ["gabled", "hipped", "pyramidal"])

	# Style overrides shape, pitch, height, colors, base offset.
	params = BuildingBuilder.resolve_building_params(d, {
		"roof_shape": "flat", "roof_pitch_deg": 45.0, "height_m": 12.0,
		"wall_color": [0.1, 0.2, 0.3, 1.0], "roof_color": "red",
		"base_y_offset_m": 1.25})
	var roof: Dictionary = params["roof"]
	_check("params: style shape wins", str(roof.get("shape", "")) == "flat")
	_check("params: style pitch wins", absf(float(roof.get("angle_deg", 0.0)) - 45.0) < 1e-5)
	_check("params: provenance user", str(roof.get("source", "")) == "user")
	_check("params: style height wins", absf(float(params["height_m"]) - 12.0) < 1e-5)
	var wall_c: Color = (params["colors"] as Dictionary)["wall"]
	_check("params: wall color array decoded", absf(wall_c.b - 0.3) < 1e-5)
	var roof_c: Color = (params["colors"] as Dictionary)["roof"]
	_check("params: roof color css decoded", roof_c.r > 0.9 and roof_c.g < 0.1)
	_check("params: base offset", absf(float(params["base_offset_m"]) - 1.25) < 1e-6)

	# Base offset moves the whole mesh vertically.
	var v0 := _mesh_data(_square_poly(5.0), 8.0, _roof_spec("flat"), _flat_grid())
	var buildings := [{"idx": 0, "points": _square_poly(5.0), "height_m": 8.0,
		"tags": {}, "roof": _roof_spec("flat")}]
	var mi := BuildingBuilder.build_single_building(
		buildings[0], {"base_y_offset_m": 2.0}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("params: offset mesh built", mi != null)
	if mi != null and not v0.is_empty():
		var max_y := -INF
		for s in mi.mesh.get_surface_count():
			for v in (mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
				max_y = maxf(max_y, v.y)
		var base_max := -INF
		for v in (v0["verts"] as PackedVector3Array):
			base_max = maxf(base_max, v.y)
		_check("params: offset shifts mesh +2 m", absf(max_y - (base_max + 2.0)) < 1e-3,
			"max %f vs %f" % [max_y, base_max])
		mi.free()


func _test_single_building_parity() -> void:
	# build_single_building with an empty style must vertex-match the same
	# building's merged-mesh build (one shared geometry code path).
	var d := {"idx": 0, "points": _rect_poly(5.0, 3.0), "height_m": 8.0,
		"tags": {"building": "house"}}
	var merged := _mesh_data(_rect_poly(5.0, 3.0), 8.0,
		BuildingBuilder.infer_roof_spec({"building": "house"}, _rect_poly(5.0, 3.0)),
		_tilted_grid(), {"building": "house"})
	var mi := BuildingBuilder.build_single_building(
		d, {}, _tilted_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("parity: single build ok", mi != null and not merged.is_empty())
	if mi == null or merged.is_empty():
		return
	_check("parity: same surface count",
		mi.mesh.get_surface_count() == int(merged["surface_count"]))
	var single_verts := PackedVector3Array()
	for s in mi.mesh.get_surface_count():
		single_verts += mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var merged_verts: PackedVector3Array = merged["verts"]
	var same := single_verts.size() == merged_verts.size()
	if same:
		for i in single_verts.size():
			if single_verts[i].distance_to(merged_verts[i]) > 1e-5:
				same = false
				break
	_check("parity: identical vertices", same,
		"single=%d merged=%d" % [single_verts.size(), merged_verts.size()])
	mi.free()


func _test_modal_script() -> void:
	var script := load("res://scenes/ui/house/home_designer_modal.gd")
	_check("modal: script loads", script != null and script is GDScript)
	_check("modal: hotkey action registered", InputMap.has_action("building_builder"))


func _test_facade_elements() -> void:
	# Door centered on edge 0 of a 10×10 square: edge (-5,-5)→(5,-5), outward -Z.
	var d := {"idx": 0, "points": _square_poly(5.0), "height_m": 8.0, "tags": {},
		"roof": _roof_spec("flat")}
	var style := {"elements": [
		{"kind": "door", "edge": 0, "u_m": 5.0, "v_m": 0.0, "w_m": 1.0, "h_m": 2.05}]}
	var mi := BuildingBuilder.build_single_building(
		d, style, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("facade: mesh built", mi != null)
	if mi == null:
		return
	_check("facade: third surface", mi.mesh.get_surface_count() == 3,
		"got %d" % mi.mesh.get_surface_count())
	if mi.mesh.get_surface_count() < 3:
		mi.free()
		return
	var arrays: Array = mi.mesh.surface_get_arrays(2)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var pos_ok := true
	var nrm_ok := true
	for i in verts.size():
		var v := verts[i]
		# Its boards lie on the -Z wall (at -5) and the rest is inside the opening.
		if v.z < -5.05 or v.z > -4.9 or absf(v.x) > 0.62 or v.y < -0.01 or v.y > 2.2:
			pos_ok = false
		if absf(v.x) > 0.501 and v.z > -4.999:
			nrm_ok = false
	_check("facade: the door sits on and in its wall", pos_ok)
	_check("facade: nothing beside the opening is buried in the wall", nrm_ok)
	_check("facade: faces are wound to the front", _facade_winding_ok(mi) and normals.size() == verts.size())
	mi.free()

	# Oversized element clamps inside the wall rectangle.
	var big := {"elements": [
		{"kind": "window", "edge": 0, "u_m": 100.0, "v_m": 50.0, "w_m": 50.0, "h_m": 50.0}]}
	mi = BuildingBuilder.build_single_building(
		d, big, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("facade: clamped mesh built", mi != null and mi.mesh.get_surface_count() == 3)
	if mi != null and mi.mesh.get_surface_count() == 3:
		var cl_verts: PackedVector3Array = \
			mi.mesh.surface_get_arrays(2)[Mesh.ARRAY_VERTEX]
		var inside := true
		for v in cl_verts:
			if absf(v.x) > 5.2 or v.y < -0.1 or v.y > 8.2:
				inside = false
		_check("facade: oversize clamped into wall", inside)
	if mi != null:
		mi.free()

## F-057 Phase 0: a window of a floor plan is an open hole (frame only, no
## panel), and the new door / window styles draw. Counts the vertices of the
## facade surface (6 per quad, 36 per board).
## Reference match pass: window grids, the triple and bay windows, the chimney's own
## place, size and material. Nothing changes for a house that uses none of them (the
## facade counts above and the chimney pin).
func _test_match_pass_look() -> void:
	var win := {"kind": "window", "edge": 0, "u_m": 5.0, "v_m": 0.9, "w_m": 1.8, "h_m": 1.5, "from_plan": true}
	var plain := _facade_verts(win.merged({"style": "double_hung"}))
	_check("match: an empty grid draws the plain window", _facade_verts(win.merged({"style": "double_hung", "grid": ""})) == plain)
	var col := _facade_verts(win.merged({"style": "double_hung", "grid": "colonial"}))
	var cross := _facade_verts(win.merged({"style": "double_hung", "grid": "cross"}))
	var craft := _facade_verts(win.merged({"style": "double_hung", "grid": "craftsman"}))
	_check("match: every grid adds bars, small panes the most",
		col > cross and cross > plain and craft > plain, "plain %d cross %d craftsman %d colonial %d" % [plain, cross, craft, col])
	_check("match: lights per sash by grid", BuildingBuilder.window_lights("cross", 0.6, 0.6) == Vector2i(2, 2)
		and BuildingBuilder.window_lights("", 0.6, 0.6) == Vector2i(1, 1)
		and BuildingBuilder.window_lights("craftsman", 0.9, 0.6).y == 1
		and BuildingBuilder.window_lights("colonial", 0.6, 0.75) == Vector2i(2, 2))
	_check("match: sashes by window style", BuildingBuilder.window_sashes("triple") == Vector2i(3, 1)
		and BuildingBuilder.window_sashes("double_hung") == Vector2i(2, 2) and BuildingBuilder.window_sashes("picture") == Vector2i(1, 1),
		"%s %s" % [BuildingBuilder.window_sashes("triple"), BuildingBuilder.window_sashes("double_hung")])
	var wide := win.merged({"w_m": 2.1, "h_m": 1.2})
	var triple := _facade_verts(wide.merged({"style": "triple"}))
	_check("match: a triple window has two mullions", triple > _facade_verts(wide.merged({"style": "picture"})), "%d" % triple)
	_check("match: the triple style is listed last", BuildingFeatures.WINDOW_STYLES.back() == "triple")
	# a bay stands out from the wall, faces wound outward
	var d := {"idx": 0, "points": _square_poly(5.0), "height_m": 8.0, "tags": {}, "roof": _roof_spec("flat")}
	var flat_mi := BuildingBuilder.build_single_building(d, {"elements": [wide.merged({"style": "triple", "grid": "cross"})]}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	var bay_mi := BuildingBuilder.build_single_building(d, {"elements": [wide.merged({"style": "triple", "grid": "cross", "bay_m": 0.4})]}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	var reach_flat := _facade_reach(flat_mi)
	var reach_bay := _facade_reach(bay_mi)
	_check("match: a bay reaches its depth out from the wall", reach_bay > reach_flat + 0.3 and reach_bay < reach_flat + 0.6, "%f vs %f" % [reach_bay, reach_flat])
	_check("match: facade triangles face the way their normals point (clockwise, Godot's front)", _facade_winding_ok(bay_mi) and _facade_winding_ok(flat_mi))
	if flat_mi != null:
		flat_mi.free()
	if bay_mi != null:
		bay_mi.free()
	# the chimney: no keys = no options (the pin holds the default); keys place and size it
	_check("match: no chimney keys, no options", BuildingBuilder.chimney_opts({"chimney": true}).is_empty())
	var co := BuildingBuilder.chimney_opts({"chimney_material": "stone", "chimney_at": [1.5, -0.5], "chimney_w_m": 1.1, "chimney_d_m": 0.8, "chimney_h_m": 1.4})
	_check("match: chimney options read back", str(co.get("material", "")) == "stone" and (co["at"] as Vector2).is_equal_approx(Vector2(1.5, -0.5))
		and is_equal_approx(float(co["w_m"]), 1.1) and is_equal_approx(float(co["h_m"]), 1.4))
	var tags := {"building": "house", "roof:shape": "gabled", "roof:angle": "30"}
	var hd := {"idx": 0, "points": _rect_poly(5.0, 4.0), "height_m": 8.0, "tags": tags}
	var mi := BuildingBuilder.build_single_building(hd, {"chimney": true, "chimney_material": "stone", "chimney_at": [2.0, 1.0],
		"chimney_w_m": 1.2, "chimney_d_m": 0.8, "chimney_h_m": 1.4}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("match: a stone chimney builds", mi != null)
	if mi == null:
		return
	var wa: Array = mi.mesh.surface_get_arrays(0)
	var wv: PackedVector3Array = wa[Mesh.ARRAY_VERTEX]
	var wn: PackedVector3Array = wa[Mesh.ARRAY_NORMAL]
	var wu2: PackedVector2Array = wa[Mesh.ARRAY_TEX_UV2]
	var ra: Array = mi.mesh.surface_get_arrays(1)
	var roof_top := _roof_max_y({"surfaces": [{}, {"verts": ra[Mesh.ARRAY_VERTEX]}]})
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	var n := 0
	var brick := 0
	for i in wv.size():
		var mode := int(floor(wu2[i].x)) % 16
		if mode == BuildingBuilder.WallMode.BRICK and wv[i].y > roof_top - 2.0:
			brick += 1
		if mode == BuildingBuilder.WallMode.STONE:
			n += 1
			lo = lo.min(wv[i])
			hi = hi.max(wv[i])
	_check("match: its faces are stone (only the clay flue on top is not)", n > brick and brick > 0, "stone %d flue %d" % [n, brick])
	var mid := (lo + hi) * 0.5
	_check("match: it stands where it was put", absf(mid.x - 2.0) < 0.12 and absf(mid.z - 1.0) < 0.12, "%s" % mid)
	_check("match: at its own size (with a cap course a little wider)", absf((hi.x - lo.x) - 1.2) < 0.2 and absf((hi.z - lo.z) - 0.8) < 0.2, "%f x %f" % [hi.x - lo.x, hi.z - lo.z])
	var out_ok := true
	for i in wv.size():
		if int(floor(wu2[i].x)) % 16 == BuildingBuilder.WallMode.STONE and absf(wn[i].y) < 0.5:
			var rel := wv[i] - mid
			if Vector2(wn[i].x, wn[i].z).dot(Vector2(rel.x, rel.z)) < -1e-3:
				out_ok = false
	_check("match: its faces point out", out_ok)
	_check("match: it rises over the roof", hi.y > roof_top - 1.5 and hi.y > lo.y + 1.4, "%f vs roof %f" % [hi.y, roof_top])
	mi.free()
	_check("match: a colour saved through JSON reads back", BuildingBuilder.style_color(
		JSON.parse_string(JSON.stringify({"c": Color(0.1, 0.2, 0.3)}))["c"], Color.MAGENTA).is_equal_approx(Color(0.1, 0.2, 0.3))
		and BuildingBuilder.style_color("#336699", Color.MAGENTA).is_equal_approx(Color("#336699"))
		and BuildingBuilder.style_color("(oops)", Color.MAGENTA) == Color.MAGENTA)
	_check("match: the stone wall mode resolves", int(BuildingBuilder.resolve_building_params(hd, {"wall_mode": 8})["wall_mode"]) == BuildingBuilder.WallMode.STONE)


## How far the facade surface (2) reaches along -Z from the footprint centre.
func _facade_reach(mi: MeshInstance3D) -> float:
	if mi == null or mi.mesh.get_surface_count() < 3:
		return -1.0
	var r := 0.0
	for v in (mi.mesh.surface_get_arrays(2)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		r = maxf(r, maxf(absf(v.x), absf(v.z)))
	return r


func _facade_winding_ok(mi: MeshInstance3D) -> bool:
	if mi == null or mi.mesh.get_surface_count() < 3:
		return false
	var a: Array = mi.mesh.surface_get_arrays(2)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var nn: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var idx: Variant = a[Mesh.ARRAY_INDEX]
	var count := v.size() if idx == null else (idx as PackedInt32Array).size()
	for t in range(0, count, 3):
		var i0 := t if idx == null else int(idx[t])
		var i1 := t + 1 if idx == null else int(idx[t + 1])
		var i2 := t + 2 if idx == null else int(idx[t + 2])
		var c := (v[i1] - v[i0]).cross(v[i2] - v[i0])
		if c.length() > 1e-9 and c.dot(nn[i0]) > 1e-9:
			return false
	return true


func _facade_verts(elem: Dictionary) -> int:
	var d := {"idx": 0, "points": _square_poly(5.0), "height_m": 8.0, "tags": {},
		"roof": _roof_spec("flat")}
	var mi := BuildingBuilder.build_single_building(
		d, {"elements": [elem]}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	if mi == null or mi.mesh.get_surface_count() < 3:
		if mi != null:
			mi.free()
		return -1
	var n := (mi.mesh.surface_get_arrays(2)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	mi.free()
	return n


## A window belongs to its wall: the casing lies on the face, the sash and the glass are in the
## opening, and the pane that lights up reaches under the sash all round.
func _test_window_seats() -> void:
	var d := {"idx": 0, "points": _square_poly(5.0), "height_m": 8.0, "tags": {}, "roof": _roof_spec("flat")}
	for bay: float in [0.0, 0.4]:
		var e := {"kind": "window", "type": "window", "edge": 0, "u_m": 5.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.4,
			"style": "double_hung", "from_plan": true, "bay_m": bay}
		var mi := BuildingBuilder.build_single_building(d, {"elements": [e]}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
		var on_wall := false
		var clear_n := 0
		for v in (mi.mesh.surface_get_arrays(2)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if absf(v.x) > 0.61 and absf(v.z + 5.0) < 1e-3:
				on_wall = true
			if v.z < -5.08 - bay:
				clear_n += 1
		_check("window: its casing starts at the wall and stays close (bay %.1f)" % bay, on_wall and clear_n == 0, "%d far out" % clear_n)
		var pane: MeshInstance3D = null
		for ch in mi.get_children():
			if ch.has_meta("bld_glass"):
				pane = ch
		var size: Vector2 = (pane.mesh as QuadMesh).size if pane != null else Vector2.ZERO
		var sight := Vector2(1.2, 1.4) - Vector2.ONE * 2.0 * (BuildingBuilder.JAMB_W_M + BuildingBuilder.SASH_W_M)
		_check("window: the glass fills the sash and stays in the opening (bay %.1f)" % bay,
			size.x > sight.x + 0.04 and size.y > sight.y + 0.04 and size.x < 1.2 and size.y < 1.4, str(size))
		_check("window: the glass is behind the face (bay %.1f)" % bay,
			pane != null and pane.position.z > -5.0 - bay and pane.position.z < -4.9 - bay, str(pane.position if pane != null else Vector3.ZERO))
		mi.free()


func _test_plan_facade_styles() -> void:
	var win := {"kind": "window", "edge": 0, "u_m": 5.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.2}
	var plain := _facade_verts(win.merged({"style": "double_hung"}))
	var planned := _facade_verts(win.merged({"style": "double_hung", "from_plan": true}))
	var fixed := _facade_verts(win.merged({"style": "fixed", "from_plan": true}))
	_check("plan facade: a from_plan window has no panel behind its frame",
		planned > 0 and plain == planned + 6, "plain %d planned %d" % [plain, planned])
	_check("plan facade: a plain fixed window still emits its panel",
		_facade_verts(win.merged({"style": "fixed"})) == fixed + 6)
	_check("plan facade: casement and slider draw the pair's mullion",
		_facade_verts(win.merged({"style": "casement", "from_plan": true})) == fixed + 36
		and _facade_verts(win.merged({"style": "slider", "from_plan": true})) == fixed + 36)
	_check("plan facade: fixed draws like picture (no mullion)",
		fixed == _facade_verts(win.merged({"style": "picture", "from_plan": true})))
	_test_window_seats()
	var door := {"kind": "door", "edge": 0, "u_m": 5.0, "v_m": 0.0, "w_m": 1.0, "h_m": 2.05}
	_check("plan facade: a pocket door draws like sliding without the mid strip",
		_facade_verts(door.merged({"style": "pocket"})) + 36 == _facade_verts(door.merged({"style": "sliding"})))
	_check("plan facade: the new styles are listed after the old ones",
		BuildingFeatures.DOOR_STYLES.slice(0, 4) == ["single", "double", "sliding", "garage"]
		and BuildingFeatures.WINDOW_STYLES.slice(0, 3) == ["double_hung", "picture", "pair"]
		and BuildingFeatures.DOOR_STYLES.has("pocket") and BuildingFeatures.WINDOW_STYLES.has("slider"))


func _test_wall_pick() -> void:
	var poly := _square_poly(5.0)
	# Ray straight at the -Z face: hits edge 0 at u = 6 (x = +1), v = 2.5.
	var pick := BuildingBuilder.pick_wall_point(
		poly, 0.0, 8.0, Vector3(1, 2.5, -20), Vector3(0, 0, 1))
	_check("pick: hit valid", bool(pick.get("valid", false)))
	if bool(pick.get("valid", false)):
		_check("pick: edge 0", int(pick["edge"]) == 0, "got %d" % int(pick["edge"]))
		_check("pick: u along edge", absf(float(pick["u_m"]) - 6.0) < 1e-4,
			"got %f" % float(pick["u_m"]))
		_check("pick: v above base", absf(float(pick["v_m"]) - 2.5) < 1e-4,
			"got %f" % float(pick["v_m"]))

	# Nearest face wins: ray through the whole building still reports edge 0.
	var through := BuildingBuilder.pick_wall_point(
		poly, 0.0, 8.0, Vector3(0, 4.0, -30), Vector3(0, 0, 1))
	_check("pick: nearest face wins", bool(through.get("valid", false))
		and int(through.get("edge", -1)) == 0)

	# Miss above the walls.
	var miss := BuildingBuilder.pick_wall_point(
		poly, 0.0, 8.0, Vector3(0, 20.0, -20), Vector3(0, 0, 1))
	_check("pick: miss above walls", not bool(miss.get("valid", false)))


## Regression: residential pitched footprints that arrive "messy" from OSM
## (duplicate vertices, near-collinear spikes, tiny gables) must still render
## BOTH walls and a roof — the "houses missing on first load" bug.
func _test_messy_footprints_render() -> void:
	# 1. Gabled house with a duplicated vertex + a collinear midpoint spike on
	#    one edge. Raw triangulation may reject this; the cleanup retry rescues it.
	var messy := PackedVector2Array([
		Vector2(-5, -3), Vector2(-5, -3),         # exact duplicate
		Vector2(0, -3.001),                        # near-collinear midpoint
		Vector2(5, -3), Vector2(5, 3), Vector2(-5, 3)])
	var out := _mesh_data(messy, 8.0, _roof_spec("gabled"), _flat_grid())
	_check("messy: gabled house renders", not out.is_empty())
	if not out.is_empty():
		var surfaces: Array = out["surfaces"]
		var walls: PackedVector3Array = (surfaces[0] as Dictionary)["verts"]
		var roof: PackedVector3Array = (surfaces[1] as Dictionary)["verts"]
		_check("messy: has wall geometry", walls.size() > 0)
		_check("messy: has roof geometry", roof.size() > 0,
			"roof verts %d" % roof.size())

	# 2. A small gabled footprint (5 m × 4 m = 20 m², just over the min-area
	#    filter) — a modest residential house/outbuilding.
	var tiny := _mesh_data(_rect_poly(2.5, 2.0), 3.0, _roof_spec("gabled"), _flat_grid())
	_check("messy: tiny gable renders", not tiny.is_empty())
	if not tiny.is_empty():
		var s2: Array = tiny["surfaces"]
		_check("messy: tiny gable has roof",
			(s2[1] as Dictionary)["verts"].size() > 0)

	# 3. Fallback: a star-shaped (self-crossing-ish) footprint tagged gabled must
	#    never come back roofless — the flat-cap fallback covers it.
	var star := PackedVector2Array([
		Vector2(-6, 0), Vector2(-1, 1), Vector2(0, 6), Vector2(1, 1),
		Vector2(6, 0), Vector2(1, -1), Vector2(0, -6), Vector2(-1, -1)])
	var star_out := _mesh_data(star, 7.0, _roof_spec("gabled"), _flat_grid())
	_check("messy: star footprint renders", not star_out.is_empty())
	if not star_out.is_empty():
		var s3: Array = star_out["surfaces"]
		_check("messy: star has walls + roof",
			(s3[0] as Dictionary)["verts"].size() > 0
			and (s3[1] as Dictionary)["verts"].size() > 0)


## Centered facade layout: door pins to the wall center, windows flank it
## symmetrically; with no door the windows form a symmetric centered group.
func _test_element_layout() -> void:
	var poly := _square_poly(5.0)  # edge 0 length 10 m, center at u = 5
	# 1 door + 2 windows on edge 0 → window, door(center), window.
	var elems: Array = [
		{"kind": "door", "edge": 0, "u_m": 0.0, "v_m": 0.0, "w_m": 1.0, "h_m": 2.05},
		{"kind": "window", "edge": 0, "u_m": 0.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.4},
		{"kind": "window", "edge": 0, "u_m": 0.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.4}]
	BuildingBuilder.layout_elements_on_edge(poly, 0, elems)
	var door_u := float((elems[0] as Dictionary)["u_m"])
	var w1_u := float((elems[1] as Dictionary)["u_m"])
	var w2_u := float((elems[2] as Dictionary)["u_m"])
	_check("layout: door centered", absf(door_u - 5.0) < 1e-4, "door u=%f" % door_u)
	_check("layout: windows straddle door",
		(w1_u - 5.0) * (w2_u - 5.0) < 0.0, "w1=%f w2=%f" % [w1_u, w2_u])
	_check("layout: windows symmetric about center",
		absf((w1_u - 5.0) + (w2_u - 5.0)) < 1e-4, "w1=%f w2=%f" % [w1_u, w2_u])

	# No door: 2 windows centered symmetrically about u = 5.
	var wins: Array = [
		{"kind": "window", "edge": 0, "u_m": 0.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.4},
		{"kind": "window", "edge": 0, "u_m": 0.0, "v_m": 0.9, "w_m": 1.2, "h_m": 1.4}]
	BuildingBuilder.layout_elements_on_edge(poly, 0, wins)
	var a := float((wins[0] as Dictionary)["u_m"])
	var b := float((wins[1] as Dictionary)["u_m"])
	_check("layout: windows centered group", absf((a + b) * 0.5 - 5.0) < 1e-4,
		"mid=%f" % ((a + b) * 0.5))
	_check("layout: windows non-overlapping", absf(a - b) >= 1.2, "gap=%f" % absf(a - b))

	# Everything stays inside the wall (u in [w/2, L - w/2]).
	for e in elems:
		var u := float((e as Dictionary)["u_m"])
		_check("layout: inside wall", u >= 0.4 and u <= 9.6, "u=%f" % u)


## When a dense city overflows MAX_BUILDINGS, build_buildings_node keeps the
## footprints nearest the map centre. Verify the distance sort orders records
## nearest-first and leaves the caller's array untouched.
func _test_building_sort() -> void:
	var far := _offset_square(500.0, 0.0, 4.0)
	var near := _offset_square(10.0, 0.0, 4.0)
	var mid := _offset_square(0.0, 120.0, 4.0)
	var recs: Array = [
		{"idx": 0, "points": far},
		{"idx": 1, "points": near},
		{"idx": 2, "points": mid}]
	var sorted: Array = BuildingBuilder._sort_by_distance_to_centre(recs)
	_check("sort: nearest first", int((sorted[0] as Dictionary)["idx"]) == 1,
		"got idx=%d" % int((sorted[0] as Dictionary)["idx"]))
	_check("sort: middle second", int((sorted[1] as Dictionary)["idx"]) == 2,
		"got idx=%d" % int((sorted[1] as Dictionary)["idx"]))
	_check("sort: farthest last", int((sorted[2] as Dictionary)["idx"]) == 0,
		"got idx=%d" % int((sorted[2] as Dictionary)["idx"]))
	_check("sort: input array not reordered", int((recs[0] as Dictionary)["idx"]) == 0,
		"input mutated")


## Autoloaded OSM houses must default to a dark-grey shingle roof + a typical
## siding colour, with OSM colour tags still overriding both.
func _test_default_colors() -> void:
	var colors := BuildingBuilder.resolve_building_colors({}, "bldg_10_20")
	var roof: Color = colors["roof"]
	_check("colors: default roof is dark", roof.r < 0.4 and roof.g < 0.4 and roof.b < 0.4,
		"roof=(%.2f,%.2f,%.2f)" % [roof.r, roof.g, roof.b])
	_check("colors: default roof is neutral grey (not brown/red)",
		absf(roof.r - roof.b) < 0.06 and absf(roof.g - roof.b) < 0.06,
		"roof=(%.2f,%.2f,%.2f)" % [roof.r, roof.g, roof.b])
	var wall: Color = colors["wall"]
	_check("colors: default siding within house range",
		wall.r > 0.2 and wall.g > 0.2 and wall.b > 0.2 and wall.r < 1.0,
		"wall=(%.2f,%.2f,%.2f)" % [wall.r, wall.g, wall.b])
	# Different footprints draw different siding tints (variation across a street).
	var other := BuildingBuilder.resolve_building_colors({}, "bldg_400_120")
	var w2: Color = other["wall"]
	_check("colors: siding varies between houses",
		absf(wall.r - w2.r) + absf(wall.g - w2.g) + absf(wall.b - w2.b) > 0.02)
	# roof:colour tag overrides the grey default with a warm brown.
	var tagged := BuildingBuilder.resolve_building_colors(
		{"roof:colour": "#804020"}, "bldg_10_20")
	var troof: Color = tagged["roof"]
	_check("colors: roof:colour overrides default", troof.r > troof.b + 0.1,
		"roof=(%.2f,%.2f,%.2f)" % [troof.r, troof.g, troof.b])


func _offset_square(cx: float, cz: float, half: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(cx - half, cz - half), Vector2(cx + half, cz - half),
		Vector2(cx + half, cz + half), Vector2(cx - half, cz + half)])


func _test_model_catalog() -> void:
	var structures := ModelCatalog.models_in_category("structures")
	_check("catalog: structures category populated", structures.size() >= 4,
		"got %d" % structures.size())
	var ids: Array[String] = []
	for m in structures:
		ids.append(str((m as Dictionary).get("id", "")))
	_check("catalog: starshade present", "starshade" in ids)
	for m in structures:
		var entry := m as Dictionary
		var id := str(entry.get("id", ""))
		# Procedural structures (pallet_rack/linkage/dome/mud_building) carry no
		# scene path — they build via instantiate()/build_node, so load_scene is
		# null by design. Verify those construct a node instead.
		if bool(entry.get("procedural", false)):
			var node := ModelCatalog.instantiate(id)
			_check("catalog: %s builds" % id, node != null)
			if node != null:
				node.free()
		else:
			_check("catalog: %s scene loads" % id, ModelCatalog.load_scene(id) != null)
	# StarShade real-world size stays sane through the inch-unit fit.
	var s := ModelCatalog.resolved_scale("starshade", 1.0)
	var h := float(ModelCatalog.mesh_metrics("starshade").unit_height) * s
	_check("catalog: starshade height sane", h > 1.5 and h < 12.0, "h=%.2f m" % h)


func _test_designer() -> void:
	_check("light: auto by day is off",
		not BuildingFeatures.light_on("auto", true, false))
	_check("light: auto at night with the switch is on",
		BuildingFeatures.light_on("auto", true, true))
	_check("light: forced on ignores the clock",
		BuildingFeatures.light_on("on", false, false))
	_check("light: off stays off at night",
		not BuildingFeatures.light_on("off", true, true))
	_check("light: auto with windows off stays dark",
		not BuildingFeatures.light_on("auto", false, true))
	var legacy := BuildingFeatures.resolve_element({
		"kind": "door", "edge": 0, "u_m": 5.0, "w_m": 1.0, "h_m": 2.05,
	})
	_check("legacy door keeps its width", is_equal_approx(float(legacy["w_m"]), 1.0))
	_check("legacy door keeps its height", is_equal_approx(float(legacy["h_m"]), 2.05))
	_check("legacy door gains a type", str(legacy.get("type", "")) == "door")
	_check("empty element list stays empty",
		BuildingFeatures.resolve_list([]).is_empty())
	var cottage := BuildingPresets.cottage()
	var poly := BuildingFeatures.footprint_of(cottage)
	var edge_len := poly[0].distance_to(poly[1])
	var elems := BuildingFeatures.resolve_list(cottage.get("elements", []))
	var door_id := ""
	for item in elems:
		if str((item as Dictionary).get("type", "")) == "door":
			door_id = str((item as Dictionary).get("id", ""))
			break
	_check("cottage door does not overlap its windows",
		not BuildingFeatures.overlaps(elems, 0, 4.0, 0.9, door_id))
	_check("a second door on the same spot is refused",
		BuildingFeatures.overlaps(elems, 0, 4.0, 0.9))
	var holes: Array = BuildingFeatures.holes_on_edge(elems, 0, edge_len, 0.0)
	var inside := not holes.is_empty()
	for hole in holes:
		var h: Dictionary = hole
		if float(h["u0"]) < -0.01 or float(h["u1"]) > edge_len + 0.01:
			inside = false
	_check("cottage openings stay inside the front wall", inside,
		"edge %.2f holes %d" % [edge_len, holes.size()])
	_check("clamp keeps a door off the corner",
		is_equal_approx(BuildingFeatures.clamp_u(0.0, 1.0, 10.0), 1.0))
	var elev := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var names: Array = BuildingPresets.builtins()
	for entry in names:
		var row: Dictionary = entry
		var spec: Dictionary = row["spec"]
		var node := BuildingBuilder.build_node(spec)
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		var surfaces := 0 if mi == null or mi.mesh == null else mi.mesh.get_surface_count()
		_check("preset %s builds" % str(row.get("id", "")), surfaces >= 2,
			"surfaces %d" % surfaces)
		node.free()
	var each := cottage.duplicate(true)
	var list: Array = each.get("elements", [])
	list.append({"type": "column", "edge": 0, "u_m": 2.2, "h_m": 2.4})
	list.append({"type": "light", "edge": 0, "u_m": 6.6, "style": "hanging", "lit": "on"})
	list.append({"type": "light", "edge": 0, "u_m": 3.2, "v_m": 2.2, "style": "down", "lit": "on"})
	each["elements"] = list
	var house := BuildingBuilder.build_node(each)
	var mesh := house.get_node_or_null("Mesh") as MeshInstance3D
	_check("a house with every feature builds", mesh != null and mesh.mesh != null)
	if mesh != null:
		_check("porch sconce is an omni", _count_lights(mesh, "omni") >= 1)
		_check("a down light is a spot", _count_lights(mesh, "spot") >= 1)
		_check("trim is its own surface", mesh.mesh.get_surface_count() >= 4,
			"surfaces %d" % mesh.mesh.get_surface_count())
		_check("south wall faces outward", _south_wall_outward(mesh))
	house.free()
	var one := {
		"width_m": 8.0, "depth_m": 6.0, "height_m": 3.2,
		"roof_shape": "flat", "light_windows": true,
		"elements": [{"type": "window", "edge": 0, "u_m": 4.0,
			"w_m": 0.9, "h_m": 1.4, "lit": "on", "style": "picture"}],
	}
	var lit := BuildingBuilder.build_node(one)
	var lit_mesh := lit.get_node_or_null("Mesh") as MeshInstance3D
	var area: AreaLight3D = null
	var glass_n := 0
	if lit_mesh != null:
		for ch in lit_mesh.get_children():
			if ch is AreaLight3D and area == null:
				area = ch
			if ch is MeshInstance3D and bool(ch.get_meta("bld_glass", false)):
				glass_n += 1
	_check("one lit window makes one area light", area != null and glass_n == 1,
		"glass %d" % glass_n)
	if area != null:
		var aim := -_composed_basis(area).z
		_check("the area light aims out of the wall", aim.dot(Vector3(0, 0, -1)) > 0.7,
			"aim %s" % aim)
		_check("the area light matches the glass",
			is_equal_approx(area.area_size.x, 0.9 - BuildingBuilder.JAMB_W_M)
			and is_equal_approx(area.area_size.y, 1.4 - BuildingBuilder.JAMB_W_M),
			"size %s" % area.area_size)
	lit.free()
	var many_el: Array = []
	for i in 12:
		many_el.append({"type": "window", "edge": 0, "u_m": 1.6 + float(i) * 2.3,
			"w_m": 0.9, "h_m": 1.2, "v_m": 0.9, "lit": "on"})
	var many := BuildingBuilder.build_node({
		"width_m": 30.0, "depth_m": 6.0, "height_m": 3.4,
		"roof_shape": "flat", "light_windows": true, "elements": many_el,
	})
	var many_mesh := many.get_node_or_null("Mesh") as MeshInstance3D
	var area_n := 0
	var panes := 0
	if many_mesh != null:
		area_n = _count_lights(many_mesh, "area")
		for ch in many_mesh.get_children():
			if ch is MeshInstance3D and bool(ch.get_meta("bld_glass", false)):
				panes += 1
	_check("area lights cap at 8", area_n == 8, "got %d" % area_n)
	_check("every window still has glass", panes == 12, "got %d" % panes)
	many.free()
	var rec := BuildingFeatures.record_for(BuildingPresets.cabin())
	var designed := BuildingBuilder.build_single_building(
		rec, BuildingPresets.cabin(), elev, 2, 400.0, 0.0)
	var osm := BuildingBuilder.build_single_building(
		{"points": _square_poly(5.0), "height_m": 4.0, "tags": {}}, {},
		_flat_grid(), GRID_RES, EXTENT_M, 0.0)
	var designed_n := 0
	var osm_n := 0
	if designed != null and designed.mesh != null:
		designed_n = (designed.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	if osm != null and osm.mesh != null:
		osm_n = (osm.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	_check("a generated footprint and an OSM polygon both mesh",
		designed_n > 0 and osm_n > 0, "designed %d osm %d" % [designed_n, osm_n])
	if designed != null:
		designed.free()
	if osm != null:
		osm.free()


func _composed_basis(n: Node3D) -> Basis:
	var b := n.transform.basis
	var p := n.get_parent()
	while p is Node3D:
		b = (p as Node3D).transform.basis * b
		p = p.get_parent()
	return b


func _count_lights(host: Node, kind: String) -> int:
	var n := 0
	for ch in host.get_children():
		if kind == "area" and ch is AreaLight3D:
			n += 1
		elif kind == "omni" and ch is OmniLight3D:
			n += 1
		elif kind == "spot" and ch is SpotLight3D:
			n += 1
	return n


func _south_wall_outward(mi: MeshInstance3D) -> bool:
	var arrays: Array = mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var facing := 0
	var wrong := 0
	for i in verts.size():
		if absf(verts[i].z + 3.0) > 0.2:
			continue
		if absf(normals[i].z) < 0.5:
			continue
		if normals[i].z < -0.5:
			facing += 1
		else:
			wrong += 1
	return facing > 0 and wrong == 0


# ---- F-023: houses that read as houses ----

const GABLE28 := {"building": "house", "roof:shape": "gabled", "roof:angle": "28"}


func _roof_max_y(data: Dictionary) -> float:
	var m := -INF
	if data.is_empty():
		return m
	var roof: Dictionary = (data["surfaces"] as Array)[1]
	for v in (roof["verts"] as PackedVector3Array):
		m = maxf(m, v.y)
	return m


func _test_street_heights() -> void:
	var small := _rect_poly(5.0, 3.0)  # 60 m2
	var d := {"idx": 0, "points": small, "height_m": 8.0, "tags": GABLE28}
	var p := BuildingBuilder.resolve_building_params(d, {})
	var rise := 3.0 * tan(deg_to_rad(28.0))
	_check("street: one storey wall", absf(float(p["roof"]["wall_m"]) - 3.0) < 1e-4,
		str(p["roof"].get("wall_m", -1)))
	_check("street: height = wall + pitch x run",
		absf(float(p["height_m"]) - (3.0 + rise)) < 1e-3, str(p["height_m"]))
	var big := _rect_poly(10.0, 7.0)  # 280 m2
	var p2 := BuildingBuilder.resolve_building_params(
		{"idx": 0, "points": big, "height_m": 8.0, "tags": {"building": "house"}}, {})
	_check("street: two storeys above 120 m2",
		absf(float(p2["roof"]["wall_m"]) - 5.7) < 1e-4, str(p2["roof"].get("wall_m", -1)))
	var p3 := BuildingBuilder.resolve_building_params(
		{"idx": 0, "points": big, "height_m": 8.0, "tags": {"building": "apartments"}}, {})
	_check("street: apartments keep the default height", absf(float(p3["height_m"]) - 8.0) < 1e-4)
	var p4 := BuildingBuilder.resolve_building_params({"idx": 0, "points": small,
		"height_m": 6.5, "tags": {"building": "house", "height": "6.5"}}, {})
	_check("street: tagged height kept", absf(float(p4["height_m"]) - 6.5) < 1e-4)
	var p5 := BuildingBuilder.resolve_building_params({"idx": 0, "points": big,
		"height_m": 8.4, "tags": {"building": "house", "building:levels": "3"}}, {})
	_check("street: levels give the wall", absf(float(p5["roof"]["wall_m"]) - 8.4) < 1e-4)
	var rec := BuildingFeatures.record_for({"height_m": 4.2, "footprint": [[0, 0], [8, 0], [8, 6], [0, 6]]})
	var p6 := BuildingBuilder.resolve_building_params(rec, {})
	_check("street: a designed house keeps its height", absf(float(p6["height_m"]) - 4.2) < 1e-4)
	# The mesh: eave at the wall height, ridge at wall + rise.
	var data := _mesh_data(small, 8.0, BuildingBuilder.infer_roof_spec(GABLE28, small),
		_flat_grid(), GABLE28)
	var max_y := _roof_max_y(data)
	_check("street: ridge at wall + rise", absf(max_y - (3.0 + rise)) < 0.02, "max %f" % max_y)


func _test_street_overhang() -> void:
	var poly := _rect_poly(5.0, 3.0)
	var data := _mesh_data(poly, 8.0, BuildingBuilder.infer_roof_spec(GABLE28, poly),
		_flat_grid(), GABLE28)
	var roof: Dictionary = (data["surfaces"] as Array)[1]
	var rv: PackedVector3Array = roof["verts"]
	var max_z := 0.0
	var max_x := 0.0
	var low_y := INF
	for v in rv:
		max_z = maxf(max_z, absf(v.z))
		max_x = maxf(max_x, absf(v.x))
		low_y = minf(low_y, v.y)
	_check("overhang: eaves past the long walls", absf(max_z - 3.35) < 0.02, "z %f" % max_z)
	_check("overhang: rakes past the gable ends", absf(max_x - 5.35) < 0.02, "x %f" % max_x)
	var rise := 3.0 * tan(deg_to_rad(28.0))
	var eave_drop := rise * 0.35 / 3.0
	_check("overhang: the slope runs on below the eave (fascia under it)",
		absf(low_y - (3.0 - eave_drop - BuildingBuilder.FASCIA_M)) < 0.02, "low %f" % low_y)
	# The Builder: a pitched hero house's eave is its roof, not trim boxes.
	var d := {"idx": 0, "points": _rect_poly(5.0, 4.0), "height_m": 6.0, "tags": {"building": "house"}}
	var mi := BuildingBuilder.build_single_building(d, {"overhang_m": 0.6, "height_m": 6.0},
		_flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("overhang: hero house has no eave trim boxes", mi != null and mi.mesh.get_surface_count() == 2,
		"surfaces %d" % (mi.mesh.get_surface_count() if mi != null else -1))
	if mi != null:
		var hv: PackedVector3Array = mi.mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX]
		var hz := 0.0
		for v in hv:
			hz = maxf(hz, absf(v.z))
		_check("overhang: hero roof reaches 0.6 m past the wall", absf(hz - 4.6) < 0.02, "z %f" % hz)
		mi.free()


func _test_street_windows_and_glow() -> void:
	var poly := _rect_poly(5.0, 3.0)
	var buildings := [{"idx": 0, "points": poly, "height_m": 8.0, "tags": {"building": "house"},
		"roof": BuildingBuilder.infer_roof_spec({"building": "house"}, poly)}]
	var node := BuildingBuilder.build_buildings_node(buildings, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
	var mi := BuildingBuilder.block_meshes(node)[0]
	var arr: Array = mi.mesh.surface_get_arrays(0)
	var cust: Variant = arr[Mesh.ARRAY_CUSTOM0]
	_check("windows: walls carry CUSTOM0", cust is PackedFloat32Array and (cust as PackedFloat32Array).size() > 0)
	if cust is PackedFloat32Array:
		var c: PackedFloat32Array = cust
		var lens := {}
		var grammar_ok := true
		for i in range(0, c.size(), 4):
			if c[i] > 0.0:
				lens[snappedf(c[i], 0.01)] = true
				if not int(c[i + 2]) in [1, 2, 4, 10, 11]:
					grammar_ok = false
		_check("windows: facade lengths 10 m and 6 m", lens.has(10.0) and lens.has(6.0), str(lens.keys()))
		_check("windows: auto pack uses a house grammar", grammar_ok)
	node.free()
	# Glow chips: a street of houses, about the pack's lit share lit, stable.
	var many: Array = []
	for i in 60:
		var off := Vector2(float(i % 10) * 20.0 - 90.0, float(i / 10) * 20.0 - 50.0)
		var pp := PackedVector2Array()
		for q in _rect_poly(4.0, 3.0):
			pp.append(q + off)
		many.append({"idx": i, "points": pp, "height_m": 8.0, "tags": {"building": "house"}})
	var n1 := BuildingBuilder.build_buildings_node(many, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
	var g1 := n1.get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	_check("glow: one MultiMesh of chips", g1 != null)
	var c1 := int(g1.get_meta("glow_count", 0)) if g1 != null else 0
	_check("glow: about half the houses lit", c1 >= 15 and c1 <= 50, "lit %d of 60" % c1)
	var n2 := BuildingBuilder.build_buildings_node(many, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
	var g2 := n2.get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	_check("glow: same chips every build", g2 != null and int(g2.get_meta("glow_count", 0)) == c1)
	n1.free()
	n2.free()


## The street in blocks: every building once, in the block its middle is in, the
## same geometry as one mesh would hold, one pair of materials for all.
func _test_street_blocks() -> void:
	_check("blocks: a middle west of 0 is block -1",
		BuildingBuilder.block_of(_rect_poly(4.0, 3.0)) == Vector2i(0, 0)
		and BuildingBuilder.block_of(PackedVector2Array([Vector2(-9, 1), Vector2(-1, 1), Vector2(-1, 9)])) == Vector2i(-1, 0))
	var many: Array = []
	var alone := {}
	for i in 12:
		var off := Vector2(float(i % 4) * 250.0 - 375.0, float(i / 4) * 250.0 - 250.0)
		var pp := PackedVector2Array()
		for q in _rect_poly(5.0, 3.0):
			pp.append(q + off)
		var rec := {"idx": i, "points": pp, "height_m": 8.0, "tags": {"building": "house"}}
		many.append(rec)
		var one := BuildingBuilder.build_buildings_node([rec], _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
		var k := BuildingBuilder.block_of(pp)
		for s in 2:
			var key := "%d_%d/%d" % [k.x, k.y, s]
			alone[key] = int(alone.get(key, 0)) + (BuildingBuilder.block_meshes(one)[0].mesh as ArrayMesh).surface_get_array_len(s)
		one.free()
	var node := BuildingBuilder.build_buildings_node(many, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
	var blocks := BuildingBuilder.block_meshes(node)
	_check("blocks: one mesh a block with buildings", blocks.size() * 2 == alone.size(), "%d blocks, %d wanted" % [blocks.size(), alone.size() / 2])
	var same := true
	var one_mat := true
	var tight := true
	for b in blocks:
		for s in 2:
			same = same and (b.mesh as ArrayMesh).surface_get_array_len(s) == int(alone.get("%s/%d" % [str(b.name).trim_prefix("Block_"), s], -1))
			one_mat = one_mat and b.get_surface_override_material(s) == blocks[0].get_surface_override_material(s)
		tight = tight and b.get_aabb().size.x < BuildingBuilder.BLOCK_M and b.get_aabb().size.z < BuildingBuilder.BLOCK_M
	_check("blocks: each holds its own buildings' vertices", same)
	_check("blocks: all share the wall and the roof material", one_mat)
	_check("blocks: bounds no wider than a block", tight)
	node.free()


## Ruin records in the street mesh (F-045): CUSTOM1 only in the blocks that hold
## one, the roof's CUSTOM0 everywhere, and a block built alone equal to the same
## block of the whole street.
func _test_street_ruins() -> void:
	var many: Array = []
	for i in 6:
		var pp := PackedVector2Array()
		for q in _rect_poly(5.0, 3.0):
			pp.append(q + Vector2(float(i % 3) * 420.0 - 400.0, 40.0 + float(i / 3) * 30.0))
		many.append({"idx": i, "points": pp, "height_m": 8.0, "tags": {"building": "house"}})
	var ruined := BuildingBuilder.building_tag(many[1]["points"])
	var rec := RuinModel.pack({"years": 60.0})
	var rule := func(tag: String, _c: Vector2) -> Color: return rec if tag == ruined else Color(0, 0, 0, 0)
	var plain := BuildingBuilder.build_buildings_node(many, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null)
	var node := _street(many, rule)
	var home := BuildingBuilder.block_name(BuildingBuilder.block_of(many[1]["points"]))
	var only_there := true
	var marked := 0
	var zero := 0
	for b in BuildingBuilder.block_meshes(node):
		for s in 2:
			var c: Variant = b.mesh.surface_get_arrays(s)[Mesh.ARRAY_CUSTOM1]
			only_there = only_there and (c != null) == (str(b.name) == home)
			if c is PackedFloat32Array:
				for v in (c as PackedFloat32Array).size() / 4:
					if c[v * 4 + 1] > 0.0:
						marked += 1
						only_there = only_there and c[v * 4] == 60.0
					else:
						zero += 1
	_check("ruins: CUSTOM1 only in the ruined house's block", only_there and marked > 0)
	_check("ruins: its neighbour in the block holds none", zero > 0, "%d marked, %d not" % [marked, zero])
	var r_ok := true
	for b in BuildingBuilder.block_meshes(plain):
		var m := b.mesh as ArrayMesh
		r_ok = r_ok and (m.surface_get_format(1) & Mesh.ARRAY_FORMAT_CUSTOM0) != 0 and (m.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM1) == 0
	_check("ruins: every roof carries its house's numbers, nothing more without records", r_ok)
	# Seed, height over the base, eave, wall material, as half floats.
	var rm := BuildingBuilder.block_meshes(plain)[0].mesh as ArrayMesh
	var rc: PackedByteArray = rm.surface_get_arrays(1)[Mesh.ARRAY_CUSTOM0]
	var rv: PackedVector3Array = rm.surface_get_arrays(1)[Mesh.ARRAY_VERTEX]
	_check("ruins: the roof's eave and height are the house's", rc.size() == rv.size() * 8
		and rc.decode_half(4) > 2.0 and absf(rc.decode_half(2) - rv[0].y) < 0.1 and rc.decode_half(0) >= 0.0 and rc.decode_half(0) <= 1.0,
		"%f %f %f y %f" % [rc.decode_half(0), rc.decode_half(2), rc.decode_half(4), rv[0].y])
	var key := BuildingBuilder.block_of(many[1]["points"])
	var alone := _street(many, rule, {key: true}, int(node.get_meta("visited")))
	var a := BuildingBuilder.block_meshes(alone)
	var full := node.get_node(home) as MeshInstance3D
	_check("ruins: one block built alone", a.size() == 1 and str(a[0].name) == home and alone.get_node_or_null("BuildingGlow") == null)
	_check("ruins: the same block as in the whole street",
		a.size() == 1 and a[0].mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] == full.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		and a[0].mesh.surface_get_arrays(1)[Mesh.ARRAY_CUSTOM1] == full.mesh.surface_get_arrays(1)[Mesh.ARRAY_CUSTOM1])
	_check("ruins: no further down the list than the street got", _street(many, rule, {key: true}, 1) == null)
	var glow := node.get_node_or_null("BuildingGlow") as MultiMeshInstance3D
	if glow != null:
		var tags := {}
		BuildingBuilder.mark_glow(glow, func(tag: String, _c: Vector2) -> float:
			tags[tag] = true
			return BuildingBuilder.CHIP_WORLD)
		var known := true
		for t: String in tags:
			known = known and many.any(func(d: Dictionary) -> bool: return BuildingBuilder.building_tag(d["points"]) == t)
		_check("ruins: every night light knows its house", known and not tags.is_empty(), str(tags.keys()))
	alone.free()
	node.free()
	plain.free()


func _street(list: Array, rule: Callable, only: Dictionary = {}, upto: int = 0) -> Node3D:
	return BuildingBuilder.build_buildings_node(list, _flat_grid(), GRID_RES, EXTENT_M, 0.0, null, null, 0.0, 0.0,
		PackedFloat32Array(), 0, 0, [], true, BuildingStylePacks.DEFAULT_ID, rule, only, upto)


func _test_street_packs() -> void:
	var poly := _rect_poly(5.0, 3.0)
	var d := {"idx": 0, "points": poly, "height_m": 8.0, "tags": {"building": "house"}}
	var pa := BuildingBuilder.resolve_building_params(d, {}, "adobe")
	_check("pack adobe: flat roof", str(pa["roof"]["shape"]) == "flat")
	_check("pack adobe: stucco walls", int(pa["wall_mode"]) == BuildingBuilder.WallMode.STUCCO)
	_check("pack adobe: adobe windows", int(pa["grammar"]) == BuildingStylePacks.GRAMMAR_ADOBE)
	_check("pack adobe: no eaves on a flat roof", float(pa["overhang_m"]) == 0.0)
	_check("pack adobe: one storey, no roof rise", absf(float(pa["height_m"]) - 3.0) < 1e-4,
		str(pa["height_m"]))
	var pc := BuildingBuilder.resolve_building_params(d, {}, "cottage")
	_check("pack cottage: steep gable", str(pc["roof"]["shape"]) == "gabled"
		and absf(float(pc["roof"]["angle_deg"]) - 40.0) <= 5.0)
	var tagged := {"idx": 0, "points": poly, "height_m": 8.0,
		"tags": {"building": "house", "roof:shape": "hipped", "building:material": "metal"}}
	var pt := BuildingBuilder.resolve_building_params(tagged, {}, "adobe")
	_check("pack: OSM roof shape wins", str(pt["roof"]["shape"]) == "hipped")
	_check("pack: OSM material wins", int(pt["wall_mode"]) == BuildingBuilder.WallMode.CORRUGATED)
	var po := BuildingBuilder.resolve_building_params(
		{"idx": 0, "points": poly, "height_m": 8.0, "tags": {"building": "office"}}, {}, "adobe")
	_check("pack: offices get block windows", int(po["grammar"]) == BuildingStylePacks.GRAMMAR_BLOCK)
	var every := true
	for id in BuildingStylePacks.ids():
		var pp := BuildingBuilder.resolve_building_params(d, {}, id)
		if float(pp["height_m"]) <= 0.0 or int(pp["grammar"]) < 1:
			every = false
	_check("pack: every pack resolves", every)
	var layer := BuildingStyleLayer.create_empty()
	layer.street_style = "ranch"
	var back := BuildingStyleLayer.create_empty()
	back.deserialize(JSON.parse_string(JSON.stringify(layer.serialize())))
	_check("pack: street style saved with the world", back.street_style == "ranch")
	back.deserialize({"street_style": "nonsense"})
	_check("pack: unknown style falls back", back.street_style == "auto")


# ---- Second aesthetic pass: materials, trim, chimneys, variety ----

func _test_street_variety() -> void:
	# A street of 60 houses in the auto style varies.
	var modes := {}
	var shapes := {}
	var mats := {}
	var trims := {}
	var shut := 0
	var chim := 0
	var two := 0
	for i in 60:
		var off := Vector2(float(i % 10) * 20.0, float(i / 10) * 20.0)
		var pp := PackedVector2Array()
		for q in _rect_poly(5.0, 4.0):
			pp.append(q + off)
		var pr := BuildingBuilder.resolve_building_params(
			{"idx": i, "points": pp, "height_m": 8.0, "tags": {"building": "house"}}, {})
		modes[int(pr["wall_mode"])] = true
		shapes[str(pr["roof"]["shape"])] = true
		mats[str(pr["roof_material"])] = true
		trims[int(pr["trim"])] = true
		if int(pr["shutters"]) >= 0:
			shut += 1
		if bool(pr["chimney"]):
			chim += 1
		if int(pr["upper_wall_mode"]) >= 0:
			two += 1
		var code := int(pr["wall_code"])
		if code % 16 != int(pr["wall_mode"]) or (code / 16) % 16 - 1 != int(pr["upper_wall_mode"]) \
				or code / 256 - 1 != int(pr["shutters"]):
			_check("variety: wall code decodes", false, str(code))
	_check("variety: 4+ wall materials on one street", modes.size() >= 4, str(modes.keys()))
	_check("variety: 2+ roof shapes", shapes.size() >= 2, str(shapes.keys()))
	_check("variety: 2+ trim colours", trims.size() >= 2, str(trims.keys()))
	_check("variety: some shutters, not all", shut > 2 and shut < 40, "%d" % shut)
	_check("variety: some chimneys, not all", chim > 5 and chim < 45, "%d" % chim)
	_check("variety: some two-tone houses", two > 2, "%d" % two)
	# Mission: clay tile roofs, arched grammar.
	var dm := {"idx": 0, "points": _rect_poly(6.0, 4.5), "height_m": 8.0, "tags": {"building": "house"}}
	var tile_n := 0
	for i in 20:
		var dd := dm.duplicate()
		var pp2 := PackedVector2Array()
		for q in _rect_poly(6.0, 4.5):
			pp2.append(q + Vector2(float(i) * 30.0, 0.0))
		dd["points"] = pp2
		var pm := BuildingBuilder.resolve_building_params(dd, {}, "mission")
		if str(pm["roof_material"]) == "tile":
			tile_n += 1
	_check("mission: mostly tile roofs", tile_n >= 12, "%d of 20" % tile_n)
	# OSM roof:material wins.
	var pt := BuildingBuilder.resolve_building_params({"idx": 0, "points": _rect_poly(5.0, 3.0),
		"height_m": 8.0, "tags": {"building": "house", "roof:material": "metal",
		"roof:shape": "gabled"}}, {}, "mission")
	_check("roof:material tag wins", str(pt["roof_material"]) == "metal")
	_check("brick tag gives brick", BuildingBuilder.resolve_wall_mode(
		{"building:material": "brick"}, _rect_poly(5.0, 3.0)) == BuildingBuilder.WallMode.BRICK)
	# The mesh: roof alpha = material, fascia in the trim colour, a chimney
	# standing over the ridge with outward faces, brick-coded.
	var tags := {"building": "house", "roof:shape": "gabled", "roof:angle": "30"}
	var d := {"idx": 0, "points": _rect_poly(5.0, 4.0), "height_m": 8.0, "tags": tags}
	var mi := BuildingBuilder.build_single_building(d, {"chimney": true, "roof_material": "metal",
		"trim": 4, "overhang_m": 0.4}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	_check("look: building built", mi != null)
	if mi == null:
		return
	var ra: Array = mi.mesh.surface_get_arrays(1)
	var rcol: PackedColorArray = ra[Mesh.ARRAY_COLOR]
	var has_metal := false
	var has_fascia := false
	for c in rcol:
		if absf(c.a - 0.75) < 0.01:
			has_metal = true
		if absf(c.a - 0.25) < 0.01 and absf(c.g - BuildingStylePacks.TRIM[4].g) < 0.01:
			has_fascia = true
	_check("look: metal roof alpha 0.75", has_metal)
	_check("look: fascia in the trim colour", has_fascia)
	var wa: Array = mi.mesh.surface_get_arrays(0)
	var wv: PackedVector3Array = wa[Mesh.ARRAY_VERTEX]
	var wn: PackedVector3Array = wa[Mesh.ARRAY_NORMAL]
	var wu2: PackedVector2Array = wa[Mesh.ARRAY_TEX_UV2]
	var roof_top := _roof_max_y({"surfaces": [{}, {"verts": ra[Mesh.ARRAY_VERTEX]}]})
	var chim_top := -INF
	var chim_out := true
	var chim_n := 0
	var centre := Vector3.ZERO
	for i in wv.size():
		if int(floor(wu2[i].x)) % 16 == BuildingBuilder.WallMode.BRICK and wv[i].y > roof_top - 2.0:
			chim_top = maxf(chim_top, wv[i].y)
			chim_n += 1
			centre += wv[i]
	if chim_n > 0:
		centre /= float(chim_n)
		for i in wv.size():
			if int(floor(wu2[i].x)) % 16 == BuildingBuilder.WallMode.BRICK and absf(wn[i].y) < 0.5:
				var rel := wv[i] - centre
				if Vector2(wn[i].x, wn[i].z).dot(Vector2(rel.x, rel.z)) < -1e-3:
					chim_out = false
	_check("look: chimney rises over the ridge", chim_top > roof_top + 0.5, "%f vs %f" % [chim_top, roof_top])
	_check("look: chimney faces point out", chim_n > 0 and chim_out)
	var wcol: PackedColorArray = wa[Mesh.ARRAY_COLOR]
	_check("look: wall alpha carries the trim index", wcol.size() > 0
		and int(wcol[0].a * 8.0) == 4, "%f" % (wcol[0].a if wcol.size() > 0 else -1.0))
	mi.free()


## Vertex-array hashes of build_single_building at the commit BEFORE roof
## pieces (F-057 phase 2). A house with no `roof_pieces` must build exactly as
## it did: any change to these means an old house moved. PIN_RECORD=1 prints
## the current hashes instead of checking.
const ROOF_PINS := {
	"gabled": -5543565534510986203, "hipped": 8928010971070868009,
	"pyramidal": -4748134812868529205, "skillion": -5957272004612471144,
	"l_gabled": -8326697640374511253, "overhang": -5542063021373432971,
	"chimney": 8412274842798131014}


func _l_poly() -> PackedVector2Array:
	return PackedVector2Array([Vector2(-6, -3), Vector2(6, -3), Vector2(6, 1),
		Vector2(-2, 1), Vector2(-2, 6), Vector2(-6, 6)])


func _arrays_hash(mi: MeshInstance3D) -> int:
	var h := 17
	for s in mi.mesh.get_surface_count():
		var a: Array = mi.mesh.surface_get_arrays(s)
		for k in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR,
				Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
			h = h * 31 + hash(a[k])
	return h


func _pin_cases() -> Dictionary:
	var out := {}
	var rect := _rect_poly(5.0, 3.5)
	var shapes := {"gabled": rect, "hipped": rect, "pyramidal": _rect_poly(4.0, 4.0),
		"skillion": rect, "l_gabled": _l_poly()}
	for name in shapes:
		var poly: PackedVector2Array = shapes[name]
		var shape: String = "gabled" if name == "l_gabled" else name
		var d := {"idx": 0, "points": poly, "height_m": 7.0, "tags": {"building": "house"},
			"roof": _roof_spec(shape, 30.0)}
		var mi := BuildingBuilder.build_single_building(d, {"height_m": 7.0},
			_flat_grid(), GRID_RES, EXTENT_M, 0.0)
		out[name] = _arrays_hash(mi) if mi != null else 0
		if mi != null:
			mi.free()
	var d2 := {"idx": 0, "points": rect, "height_m": 7.0, "tags": {"building": "house"},
		"roof": _roof_spec("gabled", 30.0)}
	var mi2 := BuildingBuilder.build_single_building(d2, {"height_m": 7.0, "overhang_m": 0.4},
		_flat_grid(), GRID_RES, EXTENT_M, 0.0)
	out["overhang"] = _arrays_hash(mi2) if mi2 != null else 0
	if mi2 != null:
		mi2.free()
	var mi3 := BuildingBuilder.build_single_building(d2, {"height_m": 7.0, "overhang_m": 0.4,
		"chimney": true}, _flat_grid(), GRID_RES, EXTENT_M, 0.0)
	out["chimney"] = _arrays_hash(mi3) if mi3 != null else 0
	if mi3 != null:
		mi3.free()
	return out


func _test_roof_pins() -> void:
	var now := _pin_cases()
	if OS.get_environment("PIN_RECORD") == "1":
		print("ROOF_PINS := ", now)
		return
	for name in now:
		_check("pin: %s builds exactly as before roof pieces" % name,
			ROOF_PINS.has(name) and int(ROOF_PINS[name]) == int(now[name]),
			"%s now %d" % [name, int(now[name])])


## roof_pieces in a style: its own roof shape, the walls below the highest ridge.
func _test_roof_pieces_style() -> void:
	var ps := [{"id": "rp1", "a": [-3, 0], "b": [3, 0], "w": [3, 3], "pitch": [30, 30]}]
	var d := {"id": "p", "points": _rect_poly(6.0, 3.0), "height_m": 7.0, "tags": {}}
	var r := BuildingBuilder.resolve_building_params(d, {"roof_pieces": ps})
	var rise := 3.0 * tan(deg_to_rad(30.0))
	_check("a style with pieces resolves to the pieces shape", str(r["roof"]["shape"]) == "pieces"
		and (r["roof"]["pieces"] as Array).size() == 1)
	_check("walls stand below the highest ridge", absf(float(r["roof"]["wall_m"]) - (7.0 - rise)) < 1e-6)
	_check("roof_rise_m is the highest ridge", absf(BuildingBuilder.roof_rise_m(r["roof"], _rect_poly(6.0, 3.0)) - rise) < 1e-6)
	var r2 := BuildingBuilder.resolve_building_params(d, {"roof_pieces": ps, "wall_top_m": 4.0})
	_check("a plan's wall top wins", absf(float(r2["roof"]["wall_m"]) - 4.0) < 1e-6)
