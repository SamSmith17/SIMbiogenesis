extends SceneTree

## MimicWorldSource (offline): the true isometric and its inverse, a run's
## corners kept in order, things placed at their world spots, the rest in a
## "Not placed" row, a line with no run dashed.
##   Godot --headless --path . --script core/scada/mimic_world_selftest.gd

const EXPECTED_CHECKS := 19

var _n := 0
var _fails := 0


func _check(label: String, cond: bool, detail: String = "") -> void:
	_n += 1
	if not cond:
		_fails += 1
		push_error("FAIL: %s  %s" % [label, detail])
	else:
		print("  ok  %s" % label)


func _initialize() -> void:
	var iso := MimicWorldSource.Iso.new()
	iso.origin = Vector3(3.0, 1.0, -2.0)
	var worst := 0.0
	for v: Vector3 in [Vector3(0, 0, 0), Vector3(10, 2, -5), Vector3(-7, 0.5, 4), Vector3(3, 1, -2)]:
		var back := iso.from_2d(iso.to_2d(v), v.y)
		worst = maxf(worst, back.distance_to(v))
	_check("the isometric and its inverse agree", worst < 1e-4, "%.6f m" % worst)
	_check("x and z at 30° to the horizontal",
		absf((iso.to_2d(iso.origin + Vector3(1, 0, 0)) - iso.to_2d(iso.origin)).angle() - deg_to_rad(30.0)) < 1e-4)
	_check("up is up the screen", iso.to_2d(iso.origin + Vector3.UP).y < iso.to_2d(iso.origin).y)
	_check("a height drag reads back the height",
		absf(iso.height_at(iso.to_2d(Vector3(4, 2.5, 1)), Vector3(4, 0, 1)) - 2.5) < 1e-4)
	# A schematic with three things and two lines.
	var items := [
		{"id": "t1", "type": "resource", "specs": {"name": "Tank", "resource_kind": "water"}, "x": 0.0, "y": 0.0},
		{"id": "p1", "type": "processor", "specs": {"name": "Filter"}, "x": 200.0, "y": 0.0},
		{"id": "t2", "type": "resource", "specs": {"name": "Day tank", "resource_kind": "water"}, "x": 400.0, "y": 0.0},
	]
	var conns := [
		{"id": "c1", "polarity": "resource", "resource_type": "water", "source_item_id": "t1", "target_item_id": "p1",
			"source_handle_id": "res_out_0", "target_handle_id": "res_in_0"},
		{"id": "c2", "polarity": "resource", "resource_type": "water", "source_item_id": "p1", "target_item_id": "t2",
			"source_handle_id": "res_out_0", "target_handle_id": "res_in_0"},
	]
	var sch := MimicGraphSource.build(items, conns)
	var pos := {"t1": Vector3(0, 0, 0), "p1": Vector3(6, 0, 0)}
	var run := PackedVector3Array([Vector3(0.5, 0.4, 0), Vector3(1.0, 0.4, 0), Vector3(1.0, 0.4, 2.0),
		Vector3(5.0, 0.4, 2.0), Vector3(5.0, 0.4, 0.0), Vector3(5.5, 0.4, 0.0)])
	var doc := MimicWorldSource.build(sch, pos, {"c1": run})
	var by := {}
	for e: Dictionary in doc["elements"]:
		by[str(e["id"])] = e
	var iso2 := MimicWorldSource.iso_of(doc)
	var foot_t1 := iso2.to_2d(Vector3(0, 0, 0))
	var e1: Dictionary = by["t1"]
	_check("a placed thing stands on its world spot",
		absf((e1["pos"] as Vector2).x - foot_t1.x) < 1e-3
		and absf((e1["pos"] as Vector2).y + (e1["size"] as Vector2).y * 0.5 - foot_t1.y) < 1e-3)
	_check("something with no place waits in the Not placed row", bool((by["t2"] as Dictionary).get("unplaced", false)))
	var c1: Dictionary = {}
	var c2: Dictionary = {}
	for p: Dictionary in doc["pipes"]:
		if str(p["id"]) == "c1":
			c1 = p
		elif str(p["id"]) == "c2":
			c2 = p
	_check("the run's line follows its corners in order", (c1["corners"] as PackedVector2Array).size() == run.size()
		and (c1["corners"] as PackedVector2Array)[2].distance_to(iso2.to_2d(run[2])) < 1e-3)
	_check("its bends are the corners between the stubs", (c1["bends"] as PackedVector2Array).size() == run.size() - 4)
	_check("a line with no run is dashed", bool(c2.get("dashed", false)) and bool(c2.get("not_built", false)))
	_check("the doc is As built", bool(doc.get("built", false)))
	_check("far things are drawn first", _depth_sorted(doc["elements"] as Array))
	# A scope: only t1 and p1 (and the line between them) are drawn, framed on them.
	var scope := {"t1": true, "p1": true}
	var sf := MimicWorldSource.scope_filter(items, conns, scope)
	_check("scope_filter keeps the scope's items", (sf["items"] as Array).size() == 2)
	_check("scope_filter keeps only lines with both ends inside", (sf["conns"] as Array).size() == 1
		and str((sf["conns"] as Array)[0]["id"]) == "c1")
	_check("an empty scope is everything", (MimicWorldSource.scope_filter(items, conns, {})["items"] as Array).size() == 3
		and (MimicWorldSource.scope_filter(items, conns, null)["conns"] as Array).size() == 2)
	var sch2 := MimicGraphSource.build(items, conns)
	var doc2 := MimicWorldSource.build(sch2, {"t1": Vector3(0, 0, 0), "p1": Vector3(6, 0, 0), "t2": Vector3(400, 0, 400)},
		{"c1": run}, null, scope)
	var ids2 := []
	for e: Dictionary in doc2["elements"]:
		ids2.append(str(e["id"]))
	_check("a scoped As built draws only the scope", ids2.has("t1") and ids2.has("p1") and not ids2.has("t2"), str(ids2))
	_check("the scoped picture is framed on the scope, not on a far thing",
		(doc2["bounds"] as Rect2).size.x < 2000.0 and (doc2["pipes"] as Array).size() == 1)
	_check("a scoped doc is still As built", bool(doc2.get("built", false)))
	var biggest := 0.0
	for e2: Dictionary in doc2["elements"]:
		var sz: Vector2 = e2["size"]
		biggest = maxf(biggest, maxf(sz.x, sz.y))
	_check("a scoped picture is drawn larger with its symbols kept small",
		is_equal_approx(float(doc2["iso_scale"]), MimicWorldSource.SCALE * MimicWorldSource.SCOPED_ZOOM)
		and biggest <= MimicWorldSource.SCOPED_SYMBOL_MAX + 0.01, "biggest %.1f" % biggest)
	_check("check count matches EXPECTED_CHECKS", _n + 1 == EXPECTED_CHECKS, "ran %d" % (_n + 1))
	print("MIMIC WORLD SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)


func _depth_sorted(els: Array) -> bool:
	for i: int in range(els.size() - 1):
		if float((els[i] as Dictionary).get("depth", 0.0)) < float((els[i + 1] as Dictionary).get("depth", 0.0)):
			return false
	return true
