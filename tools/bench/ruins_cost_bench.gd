extends RefCounted

## What the ruined street costs on the GPU (F-045), variants alternated back to back:
##   tools\harness.ps1 -World berlin -RunScript res://tools/bench/ruins_cost_bench.gd -Label ruins_cost -Timeout 1500 -UserArgs @("--window-size=1920x1080")
## plain = the stock shaders, ruined = the ruined ones at 60 years,
## plain_copy = the stock text in a shader made at run time (2026-12-20 on Berlin
## it cost as much as the ruined one: the cost is having a second shader, not
## its work; a shader file or a duplicate() costs the same, a new material does
## not help), copy_drawn_first = that copy with render_priority -100 (draw order
## moves it a little). The materials are read off the street at
## every swap and each variant's picture is compared with the plain one: a swap on
## materials nobody draws reads as "free".

const ROUNDS := 6
var _tree: SceneTree
var _main: Node
var _loader: Node
var _made: Dictionary = {}   # variant -> {base shader: shader}
var _orig: Dictionary = {}   # block MeshInstance3D -> [material 0, material 1]
var _dups: Dictionary = {}   # variant -> {material: its own copy}


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	_loader = main.get_node("TerrainLoader")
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
	var ruins: RuinRuntime = _loader.call("ruins")
	ruins.layer.replace_with({"world": {"on": true, "mode": "years", "years": 60.0, "verdancy": 1.0}})
	await _tree.create_timer(12.0).timeout
	while ruins.is_busy():
		await _tree.process_frame
	for base: Shader in [BuildingBuilder.WALL_SHADER, BuildingBuilder.ROOF_SHADER]:
		var probe := ShaderMaterial.new()
		probe.shader = base
		BuildingBuilder.set_ruin_look(probe, true)
		var code := probe.shader.code
		var copy := _shader(base.code)
		for kv: Array in [["plain", base], ["ruined", probe.shader], ["plain_copy", copy],
				["copy_drawn_first", copy]]:
			if not _made.has(kv[0]):
				_made[kv[0]] = {}
			_made[kv[0]][base] = kv[1]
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
		for k: String in _made:      # compile first
			_put(k)
			await _tree.create_timer(2.0).timeout
			pics[k] = main.get_viewport().get_texture().get_image()
		var shows := _diff(pics["plain"], pics["ruined"])
		ok = ok and shows > 0.5
		print("ruins_cost %s: ruined differs from plain by %.2f levels (%d materials)%s" % [view[0], shows, _mats().size(),
			"" if shows > 0.5 else " - NOT DRAWN, the numbers below mean nothing"])
		var got := {}
		for r in ROUNDS:
			for k: String in _made:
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
	main.call("pop_camera_claim", "ruins_cost")
	_loader.call("set_vegetation_hidden_transient", false)
	cam.queue_free()
	return {"ok": ok}


func _shader(code: String) -> Shader:
	var out := Shader.new()
	out.code = code
	return out


func _mats() -> Dictionary:
	var out := {}
	for b in BuildingBuilder.block_meshes(_loader.get("_buildings_root")):
		for s in 2:
			out[b.get_surface_override_material(s)] = s
	return out


func _put(variant: String) -> void:
	# *_new_material: the same shader on a NEW material put on the meshes.
	var fresh := variant.ends_with("_new_material")
	if _orig.is_empty():
		for b in BuildingBuilder.block_meshes(_loader.get("_buildings_root")):
			_orig[b] = [b.get_surface_override_material(0), b.get_surface_override_material(1)]
	if not _dups.has(variant):
		_dups[variant] = {}
	for b: MeshInstance3D in _orig:
		for si in 2:
			var om: ShaderMaterial = _orig[b][si]
			var want_m: ShaderMaterial = om
			if fresh:
				if not (_dups[variant] as Dictionary).has(om):
					var d := om.duplicate() as ShaderMaterial
					d.shader = _made[variant][BuildingBuilder.WALL_SHADER if si == 0 else BuildingBuilder.ROOF_SHADER]
					d.set_shader_parameter("ruin_receive", 1.0)
					_dups[variant][om] = d
				want_m = _dups[variant][om]
			if b.get_surface_override_material(si) != want_m:
				b.set_surface_override_material(si, want_m)
	if fresh:
		return
	var mats := _mats()
	var prio := -100 if variant.ends_with("_drawn_first") else (100 if variant.ends_with("_drawn_last") else 0)
	for m: ShaderMaterial in mats:
		m.render_priority = prio
		var base: Shader = BuildingBuilder.WALL_SHADER if mats[m] == 0 else BuildingBuilder.ROOF_SHADER
		var want: Shader = _made[variant][base]
		if m.shader != want:
			m.shader = want
		m.set_shader_parameter("ruin_receive", 1.0)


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
