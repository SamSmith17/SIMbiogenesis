extends RefCounted

## What the ruined street costs on the GPU (F-045), conditions alternated back to back:
##   tools\harness.ps1 -World berlin -RunScript res://tools/bench/ruins_cost_bench.gd -Label ruins_cost -Timeout 1500 -UserArgs @("--window-size=1920x1080")
## Since Phase 3 the look is part of the wall and roof shaders themselves (one
## shader each). Until then the ruined street ran a second pair of shaders made
## at run time, and on Berlin ANY second building shader cost about 2 ms on the
## street view (measured 2026-12-20 on the commit before: plain 28.1 ms,
## ruined +2.4, the stock text as a run-time copy +2.0), which is why.
## Conditions:
##   plain    = the street's materials do not take the look (ruin_receive 0)
##   y0       = they do, and the world is at 0 years (what an untouched world pays)
##   y60, y300 = the world at 60 / 300 years, verdant
##   y60_bleak = 60 years with no plants
##   y60_whole = 60 years with nothing cut away (as during a sun and shade study)
##   y60_tier0 = 60 years at the lowest detail
## Each condition's picture is compared with the plain one: a condition nobody
## draws reads as "free". Env RCB_ONLY=a,b limits the conditions (plain is kept),
## RCB_ROUNDS the rounds.

var ROUNDS := 6
const CONDS := {
	"plain": {},
	"y0": {"on": false},
	"y60": {"on": true, "years": 60.0, "verdancy": 1.0},
	"y300": {"on": true, "years": 300.0, "verdancy": 1.0},
	"y60_bleak": {"on": true, "years": 60.0, "verdancy": 0.0},
	"y60_whole": {"on": true, "years": 60.0, "verdancy": 1.0},
	"y60_tier0": {"on": true, "years": 60.0, "verdancy": 1.0},
	"y300_whole": {"on": true, "years": 300.0, "verdancy": 1.0},
}
var _tree: SceneTree
var _main: Node
var _loader: Node
var _ruins: RuinRuntime


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_loader = main.get_node("TerrainLoader")
	if OS.has_environment("RCB_ROUNDS"):
		ROUNDS = maxi(1, int(OS.get_environment("RCB_ROUNDS")))
	main.set("time_scale", 0.0)
	main.set("day_time", 13.0)
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	var cam := Camera3D.new()
	cam.far = 6000.0
	cam.fov = 60.0
	main.add_child(cam)
	main.call("push_camera_claim", "ruins_cost", {"camera_id": cam.get_instance_id(), "hide_player_mesh": true})
	_loader.call("set_vegetation_hidden_transient", true)
	_ruins = _loader.call("ruins")
	_ruins.layer.replace_with({"world": {"on": true, "mode": "years", "years": 60.0, "verdancy": 1.0}})
	await _tree.create_timer(12.0).timeout
	while _ruins.is_busy():
		await _tree.process_frame
	# The runtime must not write over what a condition sets.
	_ruins.set_process(false)
	var names: Array = CONDS.keys()
	var only := OS.get_environment("RCB_ONLY").split(",", false)
	if not only.is_empty():
		names = names.filter(func(k: String) -> bool: return k == "plain" or k in only)
	# The street the look check stands in, from the same spot.
	var check: RefCounted = (load("res://tools/checks/ruins_look_check.gd") as GDScript).new()
	check.set("_main", main)
	check.set("_tree", _tree)
	check.set("_cam", cam)
	var house: Dictionary = check.call("_house", _loader)
	var c: Vector2 = house["block_c"]
	check.call("_aim", c, house)
	var street := cam.global_position
	var h: Vector2 = house["c"]
	var hy := TerrainSurfaceQuery.ground_height_at(main, h.x, h.y) + 2.5
	var gy := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
	var rid := main.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var ok := true
	for view: Array in [["street", street, Vector3(h.x, hy, h.y)],
			["air", Vector3(c.x + 130, gy + 90, c.y + 150), Vector3(c.x, gy, c.y)]]:
		cam.global_position = view[1]
		cam.look_at(view[2], Vector3.UP)
		var pics := {}
		for k: String in names:
			_put(k)
			await _tree.create_timer(1.5).timeout
			pics[k] = main.get_viewport().get_texture().get_image()
		var shows := _diff(pics["plain"], pics["y60"]) if pics.has("y60") else 1.0
		var same := _diff(pics["plain"], pics["y0"]) if pics.has("y0") else 0.0
		ok = ok and shows > 0.5
		print("ruins_cost %s: 60 years differs from plain by %.2f levels, 0 years by %.2f (%d materials)%s" % [
			view[0], shows, same, _mats().size(), "" if shows > 0.5 else " - NOT DRAWN, the numbers below mean nothing"])
		var got := {}
		for r in ROUNDS:
			for k: String in names:
				_put(k)
				for i in 35:
					await _tree.process_frame
				var ms: Array = []
				for i in 50:
					await _tree.process_frame
					ms.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
				ms.sort()
				if not got.has(k):
					got[k] = []
				(got[k] as Array).append(ms[25])
		var line := "ruins_cost %s:" % view[0]
		for k: String in got:
			var diffs: Array = []
			for r in ROUNDS:
				diffs.append(snappedf(float(got[k][r]) - float(got["plain"][r]), 0.01))
			diffs.sort()
			var abs_ms := (got[k] as Array).duplicate()
			abs_ms.sort()
			line += "\n    %-12s %.2f ms, less plain %s" % [k, abs_ms[ROUNDS / 2], str(diffs)]
		print(line)
	_put("plain")
	_ruins.set_process(true)
	main.call("pop_camera_claim", "ruins_cost")
	_loader.call("set_vegetation_hidden_transient", false)
	cam.queue_free()
	return {"ok": ok}


func _mats() -> Dictionary:
	var out := {}
	for b in BuildingBuilder.block_meshes(_loader.get("_buildings_root")):
		for s in 2:
			out[b.get_surface_override_material(s)] = s
	return out


func _put(cond: String) -> void:
	var w: Dictionary = CONDS[cond]
	var plain := cond == "plain"
	for m: ShaderMaterial in _mats():
		m.set_shader_parameter("ruin_receive", 0.0 if plain else 1.0)
	var world := {"on": true, "mode": "years", "years": 60.0, "verdancy": 1.0}
	world.merge(w, true)
	var tier := 0 if cond.ends_with("_tier0") else 2
	var vecs := RuinModel.world_vecs(world, float(_main.get("year")), 0.5, tier, not cond.ends_with("_whole"), true)
	for g: String in RuinRuntime.GLOBALS:
		RenderingServer.global_shader_parameter_set(g, vecs[g])


func _diff(a: Image, b: Image) -> float:
	var sum := 0.0
	var n := 0
	for y in range(0, a.get_height(), 6):
		for x in range(0, a.get_width(), 6):
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			sum += absf(p.r - q.r) + absf(p.g - q.g) + absf(p.b - q.b)
			n += 3
	return sum / n * 255.0
