extends RefCounted

## Look sheets for Ruins and reclamation (F-045, the wall and roof look): the
## densest street of a world at a ladder of conditions, from three views.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/diag/ruins_look_sheet.gd -Label ruins_sheet -Timeout 900
## Not a check: it only makes pictures (and prints any shader that did not
## compile as a plain picture would show). Under screenshots\ruins_look\:
##   sheet_<view>.png  = every condition side by side for one view
##   s_<view>_<name>.png = each picture on its own
## Env: RLS_ONLY=name,name (conditions), RLS_VIEWS=street,close,air,yard,
##      RLS_HOUR=13 (the hour of the day), RLS_TAG=<suffix for the file names>.

const CONDS := [
	["y0", {"on": false}],
	["y20", {"on": true, "years": 20.0, "verdancy": 0.6}],
	["y60_bleak", {"on": true, "years": 60.0, "verdancy": 0.05}],
	["y60_verdant", {"on": true, "years": 60.0, "verdancy": 0.95}],
	["y150_bleak", {"on": true, "years": 150.0, "verdancy": 0.05}],
	["y150_verdant", {"on": true, "years": 150.0, "verdancy": 0.95}],
	["y300_bleak", {"on": true, "years": 300.0, "verdancy": 0.05}],
	["y300_verdant", {"on": true, "years": 300.0, "verdancy": 0.95}],
	["fire", {"on": true, "years": 4.0, "verdancy": 0.3, "fire": 0.85}],
	["flood", {"on": true, "years": 4.0, "verdancy": 0.3, "flood_m": 1.8}],
]

var _tree: SceneTree
var _main: Node
var _cam: Camera3D
var _dir := "user://screenshots/ruins_look"


func run(main: Node, _harness: Node) -> Dictionary:
	_main = main
	_tree = main.get_tree()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_dir))
	var loader: Node = main.get_node("TerrainLoader")
	var hour := float(OS.get_environment("RLS_HOUR")) if OS.has_environment("RLS_HOUR") else 13.0
	var tag := OS.get_environment("RLS_TAG")
	main.set("time_scale", 0.0)
	main.set("day_time", hour)
	var style0 := RenderStylePrefs.style()
	RenderStylePrefs.set_style(RenderStyle.REALISTIC)
	for n in main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	var player := main.get_node_or_null("Player") as Node3D
	if player != null:
		player.process_mode = Node.PROCESS_MODE_DISABLED
	_cam = Camera3D.new()
	_cam.far = 6000.0
	_cam.fov = 60.0
	main.add_child(_cam)
	main.call("push_camera_claim", "ruins_sheet", {"camera_id": _cam.get_instance_id(), "hide_player_mesh": true})
	loader.call("set_vegetation_hidden_transient", true)
	var ruins: RuinRuntime = loader.call("ruins")
	var world0 := ruins.layer.serialize()
	ruins.layer.replace_with({"world": {}})
	await _wait(1.0)
	while ruins.is_busy():
		await _tree.process_frame
	var check: RefCounted = (load("res://tools/checks/ruins_look_check.gd") as GDScript).new()
	check.set("_main", main)
	check.set("_tree", _tree)
	check.set("_cam", _cam)
	var house: Dictionary = check.call("_house", loader)
	if house.is_empty():
		print("ruins-sheet: no street found")
		return {"ok": false}
	var only := OS.get_environment("RLS_ONLY").split(",", false)
	var views := OS.get_environment("RLS_VIEWS").split(",", false)
	if views.is_empty():
		views = PackedStringArray(["street", "close", "air"])
	var h: Vector2 = house["c"]
	var c: Vector2 = house["block_c"]
	var gy := TerrainSurfaceQuery.ground_height_at(main, h.x, h.y)
	for view in views:
		match view:
			"street":
				check.call("_aim", c, house)
			"close":
				var r := float(house["r"])
				_cam.global_position = Vector3(h.x + r * 0.5 + 7.0, gy + 2.2, h.y + r * 0.5 + 9.0)
				_cam.look_at(Vector3(h.x, gy + 3.2, h.y), Vector3.UP)
			"yard":
				_cam.global_position = Vector3(h.x - 22.0, gy + 5.0, h.y + 14.0)
				_cam.look_at(Vector3(h.x + 6.0, gy + 3.0, h.y - 4.0), Vector3.UP)
			_:
				var cy := TerrainSurfaceQuery.ground_height_at(main, c.x, c.y)
				_cam.global_position = Vector3(c.x + 70.0, cy + 60.0, c.y + 90.0)
				_cam.look_at(Vector3(c.x, cy, c.y), Vector3.UP)
		await _wait(1.5)
		var pics: Array = []
		for cond: Array in CONDS:
			if not only.is_empty() and not (str(cond[0]) in only):
				continue
			var w := {"on": false, "mode": "years", "years": 0.0, "verdancy": 0.5, "fire": 0.0, "flood_m": 0.0,
				"quake": 0.0, "wind": 0.0}
			w.merge(cond[1], true)
			ruins.layer.set_world(w)
			ruins.refresh()
			await _wait(0.8)
			await _tree.process_frame
			await _tree.process_frame
			var img := main.get_viewport().get_texture().get_image()
			img.save_png("%s/s_%s_%s%s.png" % [_dir, view, cond[0], tag])
			pics.append([cond[0], img])
		_sheet(pics, "%s/sheet_%s%s.png" % [_dir, view, tag])
		print("ruins-sheet: %s, %d pictures" % [view, pics.size()])
	loader.call("set_vegetation_hidden_transient", false)
	ruins.layer.replace_with(world0)
	RenderStylePrefs.set_style(style0)
	main.call("pop_camera_claim", "ruins_sheet")
	_cam.queue_free()
	await _wait(0.5)
	return {"ok": true}


func _wait(s: float) -> void:
	await _tree.create_timer(s).timeout


## Pictures in two columns, each 960 wide.
func _sheet(pics: Array, path: String) -> void:
	if pics.is_empty():
		return
	var cols := 2
	var cw := 960
	var first: Image = pics[0][1]
	var ch := int(round(float(cw) * float(first.get_height()) / float(first.get_width())))
	var rows := int(ceil(float(pics.size()) / float(cols)))
	var out := Image.create(cw * cols, ch * rows, false, Image.FORMAT_RGB8)
	for i in pics.size():
		var im := (pics[i][1] as Image).duplicate() as Image
		im.convert(Image.FORMAT_RGB8)
		im.resize(cw, ch, Image.INTERPOLATE_LANCZOS)
		out.blit_rect(im, Rect2i(0, 0, cw, ch), Vector2i((i % cols) * cw, (i / cols) * ch))
	out.save_png(path)
