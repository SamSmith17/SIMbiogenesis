extends RefCounted

## The grass UI in the running game: the Tune look preview draws the new lawn
## and meadow (not the old mats), and the area Fill drawer has its Ground
## picker and Add to graph. Shots under screenshots\sward_ui\.
##   tools\harness.ps1 -World mtvernon -RunScript res://tools/checks/sward_ui_check.gd -Label sward_ui -Timeout 600

var _fails: Array = []


func _ok(cond: bool, what: String) -> void:
	print("sward-ui %s: %s" % ["PASS" if cond else "FAIL", what])
	if not cond:
		_fails.append(what)


func _shot(main: Node, name: String) -> void:
	var tree := main.get_tree()
	for _i in 12:
		await tree.process_frame
	var img := main.get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("user://screenshots/sward_ui")
	img.save_png("user://screenshots/sward_ui/%s.png" % name)


func _find_all(root: Node, cls: String, out: Array) -> void:
	for c in root.get_children():
		if c.is_class(cls):
			out.append(c)
		_find_all(c, cls, out)


func run(main: Node, _harness: Node) -> Dictionary:
	var tree := main.get_tree()
	var loader: Node = main.get_node_or_null("TerrainLoader")
	_ok(loader != null, "a terrain loader")
	if loader == null:
		return {"ok": false, "fails": _fails}
	var ui: Node = loader.get("_vegetation_preview_ui")
	_ok(ui != null, "the Tune look window exists")
	if ui != null:
		for pair: Array in [[VegetationPaint.Preset.GRASS_LAWN, "lawn"], [VegetationPaint.Preset.GRASS_FIELD, "meadow"]]:
			loader.call("open_vegetation_preview_editor", int(pair[0]), "")
			for _i in 90:
				await tree.process_frame
			var swards: Array = []
			_find_all(ui, "Node3D", swards)
			var n_sward := 0
			var tufts := 0
			for n: Node in swards:
				if n is SwardRuntime:
					n_sward += 1
					tufts += int((n as SwardRuntime).state().get("tufts", 0))
			_ok(n_sward == 1, "the %s preview is drawn by the new grass (%d renderer)" % [pair[1], n_sward])
			_ok(tufts > 50, "it has blades (%d tufts)" % tufts)
			var mats := 0
			var mmis: Array = []
			_find_all(ui, "MultiMeshInstance3D", mmis)
			for m: MultiMeshInstance3D in mmis:
				var sm := m.material_override as ShaderMaterial
				if sm != null and sm.shader != null and sm.shader.resource_path.ends_with("grass.gdshader"):
					mats += 1
			_ok(mats == 0, "no old grass mats in the %s preview (%d)" % [pair[1], mats])
			await _shot(main, "tune_%s" % pair[1])
			if ui.has_method("close"):
				ui.call("close")
			for _i in 10:
				await tree.process_frame

	var polys: Array = (loader.get("_auto_veg_data") as Dictionary).get("polygons", [])
	_ok(polys.size() > 0, "the map has vegetation areas (%d)" % polys.size())
	if polys.size() > 0:
		loader.call("open_veg_area_modal", 0)
		for _i in 30:
			await tree.process_frame
		var fill: Node = loader.get("_veg_area_fill_ui")
		var cover: Node = fill.find_child("fill_cover", true, false) if fill != null else null
		var add: Node = fill.find_child("fill_add_graph", true, false) if fill != null else null
		_ok(cover is OptionButton and (cover as OptionButton).item_count >= 6,
			"the Fill drawer has a Ground picker (%d choices)" % ((cover as OptionButton).item_count if cover is OptionButton else 0))
		_ok(add is Button, "and an Add to graph button")
		if fill != null:
			var report: Dictionary = UiAudit.run(main.get_viewport())
			var errs: int = int(report.get("errors", 0))
			_ok(errs == 0, "UiAudit finds no errors with the drawer open (%d)" % errs)
		await _shot(main, "fill_drawer")
		if fill != null and fill.has_method("close"):
			fill.call("close")
	return {"ok": _fails.is_empty(), "fails": _fails}
