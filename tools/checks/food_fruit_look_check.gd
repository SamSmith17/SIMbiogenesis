extends RefCounted

## Fruit on the tree (F-054 slices 5a + 5b) on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_fruit_look_check.gd -Label food_fruit -Timeout 900
##
## It paints a small stand beside the player: three apples and two walnuts, old
## enough to bear, on open ground. They use the world's own crown (leaf sprays
## on foliage.gdshader by default). Nothing is saved: the records
## are taken out again, the stand's graph node (when one was made) is removed, and
## the clock, the crop held, the player and the UI are put back.
##
## Asserted (uniforms on the materials, never pixels):
##   - the close foliage shader, the shell crown and the impostor compile and
##     carry the fruit uniforms;
##   - day 280 (inside apple's and walnut's windows), full hold: fruit_show and
##     fruit_swell above 0 and fruit_drop 0 on every apple and walnut close
##     material; fruit_form is the pomme for apple and the husk for walnut;
##     a material of a species with no food block stays at 0;
##   - day 100 (outside both): show, swell and drop are 0.
## Pictures, under user://screenshots/food_fruit/, through the player's own camera:
##   apple_close_in, apple_close_in_realistic (when the world has a visual style), walnut_close_in, both_wide_in, apple_close_out, walnut_close_out.
##
## Prints `food_fruit_look_check note: ...` lines and ONE result line.

const DIR := "user://screenshots/food_fruit"
const TAG := "food_fruit_look_check"
const FOLIAGE := "res://vegetation/foliage.gdshader"
const CANOPY := "res://vegetation/leaf_canopy.gdshader"
const IMPOSTOR := "res://vegetation/veg_impostor.gdshader"
const DAY_IN := 280
const DAY_OUT := 100
## Old enough to bear in full (apple bears from 4, walnut from 8) and full grown.
const AGE_Y := 15.0
## Tree spots relative to the stand's centre (x east, z south), metres.
const APPLES := [Vector2(-9.0, -6.5), Vector2(-9.0, 0.0), Vector2(-9.0, 6.5)]
const WALNUTS := [Vector2(14.0, -10.0), Vector2(14.0, 10.0)]

var _misses: Array = []


func _ok(cond: bool, what: String) -> void:
	if not cond:
		_misses.append(what)
		print("%s miss: %s" % [TAG, what])


func _note(what: String) -> void:
	print("%s note: %s" % [TAG, what])


func _frames(tree: SceneTree, n: int) -> void:
	for _i in n:
		await tree.process_frame


func _secs(tree: SceneTree, s: float) -> void:
	await tree.create_timer(s).timeout


func _num(v: Variant) -> float:
	return float(v) if (v is float or v is int) else 0.0


## Every material the sync pushes fruit to, as {sm, species, canopy}.
func _fruit_materials(env: Node) -> Array:
	var out: Array = []
	var species_of: Dictionary = env.get("_material_species")
	for sm in env.get("_materials"):
		if not is_instance_valid(sm) or (sm as ShaderMaterial).shader == null:
			continue
		var path := (sm as ShaderMaterial).shader.resource_path
		if path != FOLIAGE and path != CANOPY and path != IMPOSTOR:
			continue
		out.append({"sm": sm, "species": str(species_of.get(sm, "")), "canopy": path == FOLIAGE or path == CANOPY})
	return out


func _canopy_of(env: Node, species: String) -> Array:
	var out: Array = []
	for m: Dictionary in _fruit_materials(env):
		if bool(m["canopy"]) and str(m["species"]) == species:
			out.append(m["sm"])
	return out


## The clock moved to `doy` at 13:00 (nudged a day at a time across a leap day).
func _go_to_day(main: Node, doy: int) -> void:
	for _i in 4:
		var now := int(main.get("day_of_year"))
		var h := float(main.call("get_absolute_hours"))
		main.call("set_absolute_hours", h - float(main.get("day_time")) + 13.0 + float(doy - now) * 24.0)
		if int(main.get("day_of_year")) == doy:
			return


## Food-forest nodes whose crop the two species' materials read.
func _stand_nodes(graph: Node) -> Array:
	var out: Array = []
	var model: Variant = graph.get("model") if graph != null else null
	if model == null or not (model.get("items") is Array):
		return out
	for it in model.get("items"):
		if not (it is Dictionary) or str((it as Dictionary).get("type", "")) != "plant":
			continue
		var sp: Variant = (it as Dictionary).get("specs", {})
		if sp is Dictionary and bool((sp as Dictionary).get("food_forest", false)) \
				and str((sp as Dictionary).get("food_dominant", "")) in ["apple", "walnut"]:
			out.append(sp)
	return out


func _has_node_for(graph: Node, tag: String) -> bool:
	var model: Variant = graph.get("model") if graph != null else null
	if model == null or not (model.get("items") is Array):
		return false
	for it in model.get("items"):
		if it is Dictionary and str((it as Dictionary).get("type", "")) == "plant" \
				and str(((it as Dictionary).get("specs", {}) as Dictionary).get("osm_tag", "")) == tag:
			return true
	return false


## Nothing picked: the crop held is the year's fruit on every such node.
func _fill_holds(graph: Node) -> void:
	for sp: Dictionary in _stand_nodes(graph):
		sp["crop_held_kg"] = float(sp.get("food_kg_per_year", 0.0))


## Open ground near the player with room for the stand: no tree within 30 m and
## no tree spot on a road, a building or water. Nearest first. Falls back to the
## emptiest spot tried.
func _find_site(loader: Node, p: Vector3) -> Vector2:
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var cands: Array = []
	for ix in range(-6, 7):
		for iz in range(-6, 7):
			cands.append(Vector2(p.x + ix * 20.0, p.z + iz * 20.0))
	var here := Vector2(p.x, p.z)
	cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_squared_to(here) < b.distance_squared_to(here))
	var best := here + Vector2(0.0, -30.0)
	var best_n := 1 << 30
	for c: Vector2 in cands:
		var blocked := false
		for o: Vector2 in APPLES + WALNUTS:
			if bool(excluded.call(c + o)):
				blocked = true
				break
		if blocked:
			continue
		var n := int(loader.call("forest_trees_within", c.x, c.y, 30.0))
		if n == 0:
			return c
		if n < best_n:
			best_n = n
			best = c
	_note("no empty spot within 120 m: using one with %d trees within 30 m" % best_n)
	return best


## The player moved to `from` (on the ground) and their camera aimed at `at`.
func _look(tree: SceneTree, loader: Node, player: CharacterBody3D, from: Vector2, at: Vector3) -> void:
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(from.x, float(loader.call("ground_height_at", from.x, from.y)) + 0.15, from.y)
	await _frames(tree, 20)
	for _i in 2:
		var cam := player.get_viewport().get_camera_3d()
		var eye := cam.global_position if cam != null else player.global_position + Vector3(0.0, 1.7, 0.0)
		var d := at - eye
		player.rotation.y = atan2(-d.x, -d.z)
		if cam != null:
			cam.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())
		await _frames(tree, 10)


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])
	_note("shot %s" % name)


## The fruit uniforms of one species' leaf-canopy materials on the day set.
func _read(env: Node, species: String) -> Dictionary:
	var out := {"n": 0, "show": 1.0, "swell": 1.0, "drop": 0.0, "form": -1.0,
			"show_max": 0.0, "swell_max": 0.0}
	for sm: ShaderMaterial in _canopy_of(env, species):
		out["n"] = int(out["n"]) + 1
		out["show"] = minf(float(out["show"]), _num(sm.get_shader_parameter("fruit_show")))
		out["swell"] = minf(float(out["swell"]), _num(sm.get_shader_parameter("fruit_swell")))
		out["drop"] = maxf(float(out["drop"]), _num(sm.get_shader_parameter("fruit_drop")))
		out["show_max"] = maxf(float(out["show_max"]), _num(sm.get_shader_parameter("fruit_show")))
		out["swell_max"] = maxf(float(out["swell_max"]), _num(sm.get_shader_parameter("fruit_swell")))
		out["form"] = _num(sm.get_shader_parameter("fruit_form"))
	return out


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var env: Node = tree.root.get_node_or_null("VegetationEnvironmentSync")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var layer: VegetationLayer = loader.get("_vegetation_layer") if loader != null else null
	_ok(loader != null and env != null and player != null and layer != null,
		"the world has a terrain loader, a vegetation layer, the vegetation sync and a player")
	if loader == null or env == null or player == null or layer == null:
		print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
		return {"ok": false, "misses": _misses}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))

	# A shader that does not compile draws a stand-in and raises no script error.
	for path: String in [FOLIAGE, CANOPY, IMPOSTOR]:
		var sh := load(path) as Shader
		var names: Array = []
		if sh != null:
			for par in RenderingServer.get_shader_parameter_list(sh.get_rid()):
				names.append(str((par as Dictionary).get("name", "")))
		var missing: Array = []
		for u in ["fruit_show", "fruit_swell", "fruit_drop", "fruit_color", "fruit_form", "fruit_hang"]:
			if u not in names:
				missing.append(u)
		_ok(names.size() > 5 and missing.is_empty(),
			"%s compiles and carries the fruit uniforms (%d parameters, missing %s)" % [path.get_file(), names.size(), str(missing)])

	# ---- What gets put back.
	var ts0 := float(main.get("time_scale"))
	var h0 := float(main.call("get_absolute_hours"))
	var xf0 := player.global_transform
	var cam0 := player.get_viewport().get_camera_3d()
	var pitch0 := cam0.rotation.x if cam0 != null else 0.0
	var shown0 := bool(loader.call("show_vegetation"))
	var graph: Node = loader.call("_find_system_graph_view")
	var holds0: Array = []
	for sp: Dictionary in _stand_nodes(graph):
		holds0.append([sp, sp.get("crop_held_kg", null)])
	var hidden: Array = []
	for n in main.find_children("*", "CanvasLayer", true, false):
		if (n as CanvasLayer).visible:
			(n as CanvasLayer).visible = false
			hidden.append(n)
	main.set("time_scale", 0.0)
	if not shown0:
		loader.call("set_show_vegetation", true)

	# ---- The stand: painted records, never saved.
	var site := _find_site(loader, player.global_position)
	var now_y := float((loader.call("_growth_style") as Dictionary)[VegetationGrowth.KEY_NOW])
	var had_key := {"apple": layer.bulk.has("apple"), "walnut": layer.bulk.has("walnut")}
	var ids: Array = []
	var spots := {"apple": APPLES, "walnut": WALNUTS}
	for species: String in spots:
		if not layer.ensure_species_key(species):
			_ok(false, "%s can be painted on this world" % species)
			continue
		var k := 0
		for o: Vector2 in spots[species]:
			var id := "fruit_look_%s_%d" % [species, k]
			k += 1
			(layer.bulk[species] as Array).append({
				"x": site.x + o.x, "z": site.y + o.y,
				"yaw": float(k) * 1.9, "scale": 1.0,
				"born_y": now_y - AGE_Y,
				"plant_id": id,
			})
			ids.append(id)
	loader.call("_rebuild_vegetation")
	var waited := 0.0
	while waited < 25.0 and (_canopy_of(env, "apple").is_empty() or _canopy_of(env, "walnut").is_empty()):
		await _secs(tree, 0.5)
		waited += 0.5
	_ok(not _canopy_of(env, "apple").is_empty(), "the planted apples drew with a close leaf material")
	_ok(not _canopy_of(env, "walnut").is_empty(), "the planted walnuts drew with a close leaf material")
	_note("stand at (%.0f, %.0f), %d trees, materials after %.1f s" % [site.x, site.y, ids.size(), waited])

	# The stand's node, when its ground is an area that has none yet (a second
	# mark would replace a node the world already has).
	var marked_tag := ""
	var polys: Variant = (loader.get("_auto_veg_data") as Dictionary).get("polygons", [])
	if polys is Array and graph != null:
		for i in (polys as Array).size():
			var info: Dictionary = loader.call("get_veg_area_info", i)
			if not bool(info.get("valid", false)) or str(info.get("kind", "")) == "farmland":
				continue
			if not Geometry2D.is_point_in_polygon(site, info["points"]):
				continue
			if _has_node_for(graph, str(info["tag"])):
				_note("area %s already has a node: not marked again" % str(info["tag"]))
				break
			var res: Dictionary = loader.call("mark_food_stand", i)
			if bool(res.get("ok", false)):
				marked_tag = str(info["tag"])
			_note("marked area %s: %s" % [str(info["tag"]), str(res)])
			break
	if marked_tag.is_empty():
		_note("no stand node made (a species with no node counts as unpicked)")

	# ---- In season: day 280, nothing picked.
	_go_to_day(main, DAY_IN)
	_fill_holds(graph)
	# The loader walks the graph at most twice a second; the sync pushes 5 times a second.
	await _secs(tree, 2.5)
	_fill_holds(graph)
	await _secs(tree, 1.0)
	var doy_in := int(main.get("day_of_year"))
	for species: String in ["apple", "walnut"]:
		var fd := VegSpeciesRegistry.food(species)
		_ok(VegFoodYield.in_window(doy_in, int(fd["harvest_start_doy"]), int(fd["harvest_end_doy"])),
			"day %d is inside %s's harvest window" % [doy_in, species])
		var r := _read(env, species)
		_note("day %d %s: %s" % [doy_in, species, str(r)])
		_ok(int(r["n"]) > 0 and float(r["show"]) > 0.5 and float(r["swell"]) > 0.05,
			"in season %s shows swollen fruit (show %.2f, swell %.2f on %d materials)" % [species, float(r["show"]), float(r["swell"]), int(r["n"])])
		_ok(int(r["n"]) > 0 and float(r["drop"]) < 0.005,
			"in season with a full hold %s has dropped nothing (drop %.3f)" % [species, float(r["drop"])])
		var want := float(OrchardYear.fruit_look(species)["form"])
		_ok(int(r["n"]) > 0 and absf(float(r["form"]) - want) < 0.01,
			"%s's fruit_form is %d (%s)" % [species, int(want), "pomme" if species == "apple" else "husk"])
	_ok(int(OrchardYear.fruit_look("apple")["form"]) == OrchardYear.FRUIT_FORM_POMME
			and int(OrchardYear.fruit_look("walnut")["form"]) == OrchardYear.FRUIT_FORM_HUSK,
		"apple is the pomme and walnut the husk")
	# A species with no food block never shows fruit, whatever the day.
	var plain := 0
	var plain_bad: Array = []
	for m: Dictionary in _fruit_materials(env):
		if VegSpeciesRegistry.is_food_species(str(m["species"])):
			continue
		plain += 1
		var sm: ShaderMaterial = m["sm"]
		if _num(sm.get_shader_parameter("fruit_show")) > 0.0 or _num(sm.get_shader_parameter("fruit_swell")) > 0.0 \
				or _num(sm.get_shader_parameter("fruit_drop")) > 0.0 or _num(sm.get_shader_parameter("fruit_form")) > 0.0:
			plain_bad.append(str(m["species"]))
	if plain > 0:
		_ok(plain_bad.is_empty(), "no material of a species without food shows fruit on day %d (%d read, wrong: %s)" % [doy_in, plain, str(plain_bad)])
	else:
		_note("no close or impostor material of a species without food is registered: not checked")

	# The pictures. The apples stand in a row to the west, the walnuts to the east.
	var gy := float(loader.call("ground_height_at", site.x, site.y))
	var apple_at := Vector3(site.x + APPLES[1].x, gy + 3.8, site.y + APPLES[1].y)
	var apple_from := site + Vector2(-1.5, 0.0)
	# Level with the crown from 7 m off, so the walnut fills the picture (from
	# further back and looking up, the shot was a neighbouring conifer and sky).
	var walnut_at := Vector3(site.x + WALNUTS[0].x, gy + 5.5, site.y + WALNUTS[0].y)
	var walnut_from := site + Vector2(WALNUTS[0].x - 7.0, WALNUTS[0].y)
	await _look(tree, loader, player, apple_from, apple_at)
	await _shot(main, "apple_close_in")
	# The same without the world's visual style (a grade shifts the fruit's colour).
	var style0 := RenderStylePrefs.style()
	if style0 != RenderStyle.REALISTIC:
		RenderStylePrefs.set_style(RenderStyle.REALISTIC)
		await _secs(tree, 1.0)
		await _shot(main, "apple_close_in_realistic")
		RenderStylePrefs.set_style(style0)
		await _secs(tree, 0.5)
	await _look(tree, loader, player, walnut_from, walnut_at)
	await _shot(main, "walnut_close_in")
	await _look(tree, loader, player, site + Vector2(2.0, 40.0), Vector3(site.x + 2.0, gy + 6.0, site.y))
	await _shot(main, "both_wide_in")

	# ---- Out of season: day 100.
	_go_to_day(main, DAY_OUT)
	await _secs(tree, 3.5)
	var doy_out := int(main.get("day_of_year"))
	for species: String in ["apple", "walnut"]:
		var fd2 := VegSpeciesRegistry.food(species)
		_ok(not VegFoodYield.in_window(doy_out, int(fd2["harvest_start_doy"]), int(fd2["harvest_end_doy"])),
			"day %d is outside %s's harvest window" % [doy_out, species])
		var r2 := _read(env, species)
		_note("day %d %s: %s" % [doy_out, species, str(r2)])
		_ok(int(r2["n"]) > 0 and float(r2["show_max"]) <= 0.0 and float(r2["swell_max"]) <= 0.0
				and float(r2["drop"]) <= 0.0,
			"out of season %s shows nothing (show %.2f, swell %.2f, drop %.2f)" % [species, float(r2["show_max"]), float(r2["swell_max"]), float(r2["drop"])])
	await _look(tree, loader, player, apple_from, apple_at)
	await _shot(main, "apple_close_out")
	await _look(tree, loader, player, walnut_from, walnut_at)
	await _shot(main, "walnut_close_out")

	# ---- Put back what was there.
	var removed := FoodStand.remove_planted(layer.bulk, ids)
	for species: String in had_key:
		if not bool(had_key[species]) and layer.bulk.has(species) and (layer.bulk[species] as Array).is_empty():
			layer.bulk.erase(species)
	loader.call("_rebuild_vegetation")
	if not marked_tag.is_empty() and graph != null:
		graph.call("remove_imported_food_stand", marked_tag)
	for pair: Array in holds0:
		var sp0: Dictionary = pair[0]
		if pair[1] == null:
			sp0.erase("crop_held_kg")
		else:
			sp0["crop_held_kg"] = pair[1]
	main.call("set_absolute_hours", h0)
	main.set("time_scale", ts0)
	player.velocity = Vector3.ZERO
	player.global_transform = xf0
	if cam0 != null and is_instance_valid(cam0):
		cam0.rotation.x = pitch0
	if not shown0:
		loader.call("set_show_vegetation", false)
	for n in hidden:
		if is_instance_valid(n):
			(n as CanvasLayer).visible = true
	await _frames(tree, 10)
	_ok(removed == ids.size(), "the planted trees were taken out again (%d of %d)" % [removed, ids.size()])
	_ok(absf(float(main.call("get_absolute_hours")) - h0) < 1.0e-6, "the clock is where it was")

	if _misses.is_empty():
		print("%s PASS" % TAG)
	else:
		print("%s FAIL: %d miss(es): %s" % [TAG, _misses.size(), "; ".join(PackedStringArray(_misses))])
	return {"ok": _misses.is_empty(), "misses": _misses, "shots": DIR}
