extends RefCounted

## Vining crops on trellises on a REAL world (sandbox, windowed):
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/food_vine_look_check.gd -Label food_vine -Timeout 900
##
## Places every vine preset in the library (Gourd Tunnel, Hop Yard Row, Grape
## Row, Kiwi Pergola, Bean Teepee, Pea Fence, Cucumber A-frame, Squash Patch,
## Pumpkin Patch) through the graph library's own placement path on open
## ground near the player, in a 3 x 3 grid. Nothing is saved: the props and
## their graph nodes are removed again; the clock and the player are put back.
##
## Asserted:
##   - each preset places a vine_trellis prop whose record carries the crop's
##     trellis_spec, plant_abs_h and kind vine_trellis (never a grow bed spec);
##   - each has a bound graph plant node;
##   - its model is a VineTrellis of that crop with a structure and vines, the
##     vines on vine.gdshader;
##   - the clock drives the season: an annual is in its first days when just
##     planted; a grapevine is dormant in January and growing in July;
##   - held late in the season the fruit is out (fixed_f reaches the shader).
## Pictures under user://screenshots/food_vine/: the whole plot, each trellis
## close, and from inside the gourd tunnel looking down it.
##
## Prints `food_vine_look_check note: ...` lines and ONE result line.

const DIR := "user://screenshots/food_vine"
const TAG := "food_vine_look_check"
const PRESETS := ["Gourd Tunnel", "Hop Yard Row", "Grape Row", "Kiwi Pergola", "Bean Teepee",
	"Pea Fence", "Cucumber A-frame", "Squash Patch", "Pumpkin Patch"]
const CELL_M := 14.0
const SHADER := "res://vegetation/vines/vine.gdshader"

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


func _find_site(loader: Node, p: Vector3) -> Vector2:
	var excluded: Callable = loader.call("veg_point_excluded_callable")
	var span := CELL_M * 3.0
	var best := Vector2(p.x + 30.0, p.z)
	var best_n := 1 << 30
	for ix in range(-8, 9):
		for iz in range(-8, 9):
			var c := Vector2(p.x + ix * 25.0, p.z + iz * 25.0)
			var blocked := false
			for o: Vector2 in [Vector2.ZERO, Vector2(span, 0.0), Vector2(span, span),
					Vector2(0.0, span), Vector2(span * 0.5, span * 0.5), Vector2(span * 0.5, -10.0)]:
				if bool(excluded.call(c + o)):
					blocked = true
					break
			if blocked:
				continue
			var n := int(loader.call("forest_trees_within", c.x + span * 0.5, c.y + span * 0.5, 45.0))
			if n == 0:
				return c
			if n < best_n:
				best_n = n
				best = c
	_note("no empty field within 200 m: using one with %d trees within 45 m" % best_n)
	return best


func _look(tree: SceneTree, loader: Node, player: CharacterBody3D, from: Vector2, at: Vector3,
		eye_lift: float = 0.0) -> void:
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(from.x, float(loader.call("ground_height_at", from.x, from.y)) + 0.15 + eye_lift, from.y)
	await _frames(tree, 16)
	for _i in 2:
		var cam := player.get_viewport().get_camera_3d()
		var eye := cam.global_position if cam != null else player.global_position + Vector3(0.0, 1.7, 0.0)
		var d := at - eye
		player.rotation.y = atan2(-d.x, -d.z)
		if cam != null:
			cam.rotation.x = atan2(d.y, Vector2(d.x, d.z).length())
		await _frames(tree, 8)


func _shot(main: Node, name: String) -> void:
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [DIR, name])
	_note("shot %s" % name)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	var player := main.get_node_or_null("Player") as CharacterBody3D
	var graph: Node = loader.call("_find_system_graph_view") if loader != null else null
	_ok(loader != null and player != null and graph != null, "the world has a terrain loader, a player and a graph")
	if loader == null or player == null or graph == null:
		print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
		return {"ok": false, "misses": _misses}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	var xf0 := player.global_transform
	var hour0 := float(main.get("day_time"))
	var ts0 := float(main.get("time_scale"))
	var month0 := int(main.get("month"))
	var day0 := int(main.get("day"))
	main.set("time_scale", 0.0)
	main.set("month", 7)
	main.set("day", 20)
	main.set("day_time", 13.0)
	var origin := _find_site(loader, player.global_position)
	var before := {}
	for r in loader.call("placed_prop_records"):
		before[str((r as Dictionary).get("id", ""))] = true
	var placed: Array = []
	for k in PRESETS.size():
		var label: String = PRESETS[k]
		var preset := ComponentPresets.find_preset_by_label(label)
		_ok(not preset.is_empty(), "%s: the preset is in the library" % label)
		if preset.is_empty():
			continue
		var c := origin + Vector2((k % 3) * CELL_M + CELL_M * 0.5, (k / 3) * CELL_M + CELL_M * 0.5)
		var at := Vector3(c.x, float(loader.call("ground_height_at", c.x, c.y)), c.y)
		graph.call("_on_lib_place_model_requested", preset, "", at, false)
		await _frames(tree, 6)
		var rec: Dictionary = {}
		for r in loader.call("placed_prop_records"):
			var rd: Dictionary = r
			var id := str(rd.get("id", ""))
			if not before.has(id) and str(rd.get("model_id", "")) == VineTrellis.MODEL_ID:
				rec = rd
				before[id] = true
				break
		_ok(not rec.is_empty(), "%s: a vine_trellis prop was placed" % label)
		if rec.is_empty():
			continue
		var crop := str((preset["specs"] as Dictionary).get("vine_crop", ""))
		var ts: Dictionary = rec.get("trellis_spec", {}) if rec.get("trellis_spec") is Dictionary else {}
		_ok(str(ts.get("crop", "")) == crop, "%s: the record carries the crop (%s)" % [label, ts.get("crop", "")])
		_ok(ts.has("plant_abs_h"), "%s: the record carries the hour it was planted" % label)
		_ok(str(rec.get("kind", "")) == "vine_trellis" and not rec.has("grow_bed_spec"),
			"%s: kind vine_trellis, no grow bed spec (%s)" % [label, rec.get("kind", "")])
		placed.append({"label": label, "id": str(rec["id"]), "crop": crop, "c": c,
			"gid": str(rec.get("graph_item_id", ""))})
	await _frames(tree, 30)
	var model: Object = graph.get("model")
	for pd: Dictionary in placed:
		var gid: String = pd["gid"]
		var item: Dictionary = model.call("get_item", gid) if model != null and not gid.is_empty() else {}
		_ok(str(item.get("type", "")) == "plant", "%s: a bound graph plant node (%s)" % [pd["label"], gid])
		var prop := PlacedPropRuntime.find_by_prop_id(main, pd["id"])
		var vt: VineTrellis = null
		if prop != null:
			for ch in prop.get_children():
				if ch is VineTrellis:
					vt = ch
		_ok(vt != null, "%s: the model is a VineTrellis" % pd["label"])
		if vt == null:
			continue
		pd["vt"] = vt
		_ok(vt.crop_id() == pd["crop"], "%s: of the crop asked for (%s)" % [pd["label"], vt.crop_id()])
		var vines := vt.get_node_or_null("Vines") as MeshInstance3D
		var sm := vines.material_override as ShaderMaterial if vines != null else null
		_ok(sm != null and sm.shader != null and sm.shader.resource_path == SHADER,
			"%s: the vines are on vine.gdshader" % pd["label"])
		var st := vt.stats()
		_note("%s: %s on %s, %d plants, %d leaves, %d fruit, %d tris, season %.2f" % [pd["label"],
			vt.crop_id(), vt.form_id(), st["plants"], st["leaves"], st["fruits"], st["tris"], vt.season_f()])
		if not VineCrops.is_perennial(vt.crop_id()):
			_ok(vt.season_f() >= 0.0 and vt.season_f() < 0.05,
				"%s: just planted, the annual is in its first days (%.3f)" % [pd["label"], vt.season_f()])
	# The calendar drives a perennial: dormant in January, growing in July.
	var grape: VineTrellis = null
	for pd: Dictionary in placed:
		if pd.get("crop", "") == "grape" and pd.has("vt"):
			grape = pd["vt"]
	if grape != null:
		var july := grape.season_f()
		# The NEXT January (this January is before it was planted).
		var year0 := int(main.get("year"))
		main.set("year", year0 + 1)
		main.set("month", 1)
		main.set("day", 15)
		await tree.create_timer(0.7).timeout
		var jan := grape.season_f()
		_ok(july > 0.15 and july < 1.0 and jan > 1.0,
			"the grapevine grows in July (%.2f) and is dormant in January (%.2f)" % [july, jan])
		main.set("year", year0)
		main.set("month", 7)
		main.set("day", 20)
		await tree.create_timer(0.7).timeout
	# Shots: held where each crop is in fruit.
	for pd: Dictionary in placed:
		if not pd.has("vt"):
			continue
		var cr := VineCrops.info(pd["crop"])
		# Just ripe, before the leaves turn.
		var fshow := clampf(minf(float(cr["ripe_at"]) + 0.06, float(cr["sen_from"]) - 0.02), 0.4, 0.95)
		(pd["vt"] as VineTrellis).set_fixed_f(fshow)
		var vines2 := (pd["vt"] as Node).get_node_or_null("Vines") as MeshInstance3D
		var sm2 := vines2.material_override as ShaderMaterial if vines2 != null else null
		var raw: Variant = sm2.get_shader_parameter("fixed_f") if sm2 != null else null
		_ok(raw != null and absf(float(raw) - fshow) < 1e-4, "%s: the held season reaches the shader" % pd["label"])
	await _frames(tree, 10)
	var mid := origin + Vector2(CELL_M * 1.5, CELL_M * 1.5)
	var gm := float(loader.call("ground_height_at", mid.x, mid.y))
	await _look(tree, loader, player, Vector2(mid.x - 4.0, origin.y - 16.0), Vector3(mid.x, gm + 1.0, mid.y), 0.0)
	await _shot(main, "vines_plot")
	for pd: Dictionary in placed:
		if not pd.has("vt"):
			continue
		var c: Vector2 = pd["c"]
		var g := float(loader.call("ground_height_at", c.x, c.y))
		var r := TrellisForms.resolve((pd["vt"] as VineTrellis).spec)
		var H := maxf(float(r["height_m"]), 0.8)
		var back := maxf(float(r["length_m"]), H) * 0.75 + 2.5
		await _look(tree, loader, player, Vector2(c.x + back * 0.35, c.y - back), Vector3(c.x, g + H * 0.5, c.y))
		await _shot(main, "%s_close" % str(pd["crop"]))
		if str(pd["crop"]) == "bottle_gourd":
			var L := float(r["length_m"])
			await _look(tree, loader, player, Vector2(c.x - 0.5 * L + 0.4, c.y), Vector3(c.x + L * 0.3, g + 1.9, c.y))
			await _shot(main, "gourd_tunnel_inside")
	# Clean up: the props and the graph nodes they made.
	for pd: Dictionary in placed:
		if model != null and not str(pd["gid"]).is_empty() and model.has_method("remove_item"):
			model.call("remove_item", pd["gid"])
		loader.call("delete_prop_by_id", pd["id"])
	await _frames(tree, 10)
	player.velocity = Vector3.ZERO
	player.global_transform = xf0
	main.set("month", month0)
	main.set("day", day0)
	main.set("day_time", hour0)
	main.set("time_scale", ts0)
	if _misses.is_empty():
		print("%s PASS" % TAG)
		return {"ok": true}
	print("%s FAIL: %s" % [TAG, "; ".join(PackedStringArray(_misses))])
	return {"ok": false, "misses": _misses}
