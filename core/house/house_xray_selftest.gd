extends SceneTree

## HouseXray (offline): idle it costs nothing (no process, no overlay, nothing
## ghosted), and `locate` finds the house and storey a player stands at.
##   Godot --headless --path . --script core/house/house_xray_selftest.gd

const EXPECTED_CHECKS := 14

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
	var xr := HouseXray.new()
	_check("idle: no _process", not xr.is_processing())
	_check("idle: no physics process", not xr.is_physics_processing())
	_check("idle: not peeking", not xr.is_peeking())
	_check("idle: nothing ghosted", xr.ghosted_count() == 0 and xr.house_id() == "")
	_check("a press with no world finds no house", not xr.press())
	_check("...and stays off", not xr.is_peeking() and not xr.is_processing())
	xr.release()
	_check("a release when off is a no-op", xr.ghosted_count() == 0)
	xr.free()
	var rect := PackedVector2Array([Vector2(-5, -4), Vector2(5, -4), Vector2(5, 4), Vector2(-5, 4)])
	var doc := HouseDoc.normalize(HouseDoc.from_footprint(rect, 2))
	var xf := Transform3D(Basis.IDENTITY, Vector3(100, 20, 50))
	var in0 := HouseXray.locate(doc, xf, Vector3(100, 20.1, 50))
	_check("inside the footprint, on the ground floor", bool(in0.get("inside", false)) and int(in0.get("storey", -1)) == 0)
	var up := HouseXray.locate(doc, xf, Vector3(100, 20 + HouseDoc.storey_y(doc, 1) + 0.1, 50))
	_check("upstairs reads storey 1", int(up.get("storey", -1)) == 1)
	var near := HouseXray.locate(doc, xf, Vector3(100 + 5.0 + 2.0, 20, 50))
	_check("two metres outside counts as next to it", not near.is_empty() and not bool(near["inside"]) and absf(float(near["dist"]) - 2.0) < 0.01)
	_check("ten metres away is not", HouseXray.locate(doc, xf, Vector3(116, 20, 50)).is_empty())
	var turned := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(0, 0, 0))
	_check("a turned house is found in its own frame", not HouseXray.locate(doc, turned, Vector3(0, 0, 4.5)).is_empty()
		and HouseXray.locate(doc, turned, Vector3(0, 0, 4.5))["inside"] == true)
	_check("the action name is the one the InputMap has", HouseXray.ACTION == "xray_peek")
	_check("check count matches EXPECTED_CHECKS", _n + 1 == EXPECTED_CHECKS, "ran %d" % (_n + 1))
	print("HOUSE XRAY SELFTEST %s  (%d checks)" % ["PASS" if _fails == 0 else "FAIL", _n])
	quit(0 if _fails == 0 else 1)
