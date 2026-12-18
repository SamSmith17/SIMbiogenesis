extends SceneTree
## PropMoveHistory (offline, F-049 slice 2): one entry per finished move, undo /
## redo order, redo cleared by a new push, the cap, entries of deleted props
## dropped, no-op moves ignored, plus source pins on the hooks (grab / Move end
## in save_prop_from_node, the gumball commit, the key gate).
##   Godot --headless --path . --script core/placed_models/prop_move_history_selftest.gd

const EXPECTED_CHECKS := 39

var _checks := 0
var _fails := 0


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("  FAIL: ", what)


func _pose(x: float, z: float = 0.0, yaw: float = 0.0) -> Dictionary:
	return {"x": x, "z": z, "yaw": yaw, "pitch": 0.0, "roll": 0.0, "y_offset": 0.0, "scale": 1.0}


func _src(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""


func _init() -> void:
	var h := PropMoveHistory.new()
	_check(not h.can_undo() and not h.can_redo(), "empty")
	_check(h.undo().is_empty() and h.redo().is_empty(), "nothing to undo or redo")
	_check(not h.push("", _pose(0), _pose(1)), "empty id refused")
	_check(not h.push("a", {}, _pose(1)), "empty pose refused")
	_check(not h.push("a", _pose(1), _pose(1.00001)), "a move that changed nothing is not pushed")
	_check(h.undo_size() == 0, "no entries yet")

	_check(h.push("a", _pose(0), _pose(5), "Tent"), "push a")
	_check(h.push("b", _pose(1), _pose(2, 3, 90), "Dome"), "push b")
	_check(h.undo_size() == 2 and not h.can_redo(), "two entries")
	var alive_all := func(_id: String) -> bool: return true
	var e := h.undo(alive_all)
	_check(str(e["id"]) == "b" and absf(float(e["before"]["x"]) - 1.0) < 1e-6, "undo takes the newest, before = old pose")
	_check(str(e["label"]) == "Dome", "label kept")
	_check(h.can_redo() and h.redo_size() == 1, "redo holds it")
	var r := h.redo(alive_all)
	_check(str(r["id"]) == "b" and float(r["after"]["yaw"]) == 90.0, "redo returns the after pose")
	_check(h.undo_size() == 2, "redo puts it back on the undo stack")
	h.undo(alive_all)
	h.undo(alive_all)
	_check(not h.can_undo() and h.redo_size() == 2, "undone twice")
	_check(h.undo(alive_all).is_empty(), "empty undo")
	_check(h.push("c", _pose(0), _pose(9), "Pod"), "new push")
	_check(not h.can_redo(), "a new move clears redo")

	# Deleted props are dropped, and the next live entry is used.
	h.clear()
	h.push("a", _pose(0), _pose(1))
	h.push("gone", _pose(0), _pose(1))
	h.push("b", _pose(0), _pose(1))
	var only_ab := func(id: String) -> bool: return id != "gone"
	_check(str(h.undo(only_ab)["id"]) == "b", "b first")
	_check(str(h.undo(only_ab)["id"]) == "a", "gone skipped")
	_check(h.undo(only_ab).is_empty() and h.undo_size() == 0, "and dropped for good")
	h.clear()
	h.push("a", _pose(0), _pose(1))
	h.push("b", _pose(0), _pose(1))
	h.undo(alive_all)
	h.drop_id("b")
	_check(not h.can_redo() and h.undo_size() == 1, "drop_id clears both stacks")
	_check(h.undo_size() == 1, "a stays")

	# Cap.
	h.clear()
	for i in range(PropMoveHistory.CAP + 12):
		h.push("p%d" % i, _pose(0), _pose(float(i + 1)))
	_check(h.undo_size() == PropMoveHistory.CAP, "capped at 30")
	_check(str(h.undo(alive_all)["id"]) == "p%d" % (PropMoveHistory.CAP + 11), "newest kept")
	var oldest := {}
	while h.can_undo():
		oldest = h.undo(alive_all)
	_check(str(oldest["id"]) == "p12", "oldest dropped")

	# pose_of.
	var p := PropMoveHistory.pose_of({"x": 1, "z": 2, "yaw": 3, "model_id": "dome"})
	_check(p["x"] == 1.0 and p["pitch"] == 0.0 and p["scale"] == 1.0 and not p.has("ground_y"), "pose_of defaults, no ground_y")
	_check(not p.has("model_id"), "pose_of keeps only pose keys")
	_check(PropMoveHistory.pose_of({}).is_empty(), "empty record, empty pose")
	var g1 := _pose(0)
	g1["ground_y"] = 4.0
	h.clear()
	_check(h.push("a", _pose(0), _pose(2).merged({"ground_y": 4.0})), "ground_y on one side only still pushes")
	var ge := h.undo()
	_check(not ge["before"].has("ground_y") and not ge["after"].has("ground_y"), "one-sided ground_y left alone")
	_check(PropMoveHistory.same_pose(g1, g1), "same_pose")

	# A change that is not a pose (one fixture inside its room's prop).
	h.clear()
	_check(h.push_patch("r", {"space_spec": {"a": 1}}, {"space_spec": {"a": 2}}, "Sink"), "a patch is recorded")
	_check(not h.push_patch("r", {"a": 1}, {"a": 1}), "no change, no entry")
	_check(h.undo()["before"] == {"space_spec": {"a": 1}} and h.can_redo(), "and comes back as it was")

	# Source pins.
	var tl := _src("res://core/terrain/terrain_loader.gd")
	_check(tl.contains("func save_prop_from_node") and tl.contains("record_prop_move(prop.prop_id"), "grab + Move end in save_prop_from_node, which records")
	_check(tl.contains("_try_prop_move_undo(event)") and tl.contains("tool_overlay_name()"), "the key is gated on open tools")
	_check(tl.contains("is_command_or_control_pressed()") and tl.contains("k.alt_pressed"), "exact modifier match")
	var ui := _src("res://scenes/ui/placed_prop_edit_ui.gd")
	_check(ui.contains("record_prop_move"), "the gumball commit records")

	print("PropMoveHistory selftest: %d checks, %d failed" % [_checks, _fails])
	if _checks != EXPECTED_CHECKS:
		print("  FAIL: expected %d checks, ran %d" % [EXPECTED_CHECKS, _checks])
		_fails += 1
	print("PASS" if _fails == 0 else "FAIL")
	quit(1 if _fails > 0 else 0)
