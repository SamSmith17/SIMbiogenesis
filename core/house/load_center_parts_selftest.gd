extends SceneTree

## Offline checks for a house panel's 3D parts (F-061 P2a, LoadCenterParts): a slot in
## the dead front for every used space and a filler on every empty one, every triangle
## wound to its normal, handles inside their breaker's space and thrown the right way,
## the door hung on its left edge, the directory card's lines, and the triangle budget.
## Run (after --import):
##   Godot --headless --path . --script core/house/load_center_parts_selftest.gd

const EXPECTED_CHECKS := 49

var _pass := 0
var _fail := 0


func _initialize() -> void:
	_test_slots()
	_test_winding()
	_test_handles()
	_test_door()
	_test_card()
	_test_budget()
	_test_look()
	# the node needs the tree, which runs on the first frame
	process_frame.connect(_node_tests, CONNECT_ONE_SHOT)


func _finish() -> void:
	var total := _pass + _fail
	if total != EXPECTED_CHECKS:
		_fail += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [total, EXPECTED_CHECKS])
	print("load_center_parts_selftest: %d passed, %d failed" % [_pass, _fail])
	print("PASS" if _fail == 0 else "FAILED")
	quit(1 if _fail > 0 else 0)


func _ok(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("FAIL ", what)


func _node_tests() -> void:
	var n := LoadCenterNode.new()
	n.panel_id = "f1"
	n._lc = _panel()
	n._circuits = [{"id": "f1.1", "name": "Kitchen", "amps": 15.0}, {"id": "f1.2", "name": "Range", "amps": 30.0}]
	root.add_child(n)
	_ok(n.breaker_count() == 5, "the node has a handle for every breaker (%d)" % n.breaker_count())
	var det := n.get_node_or_null("Detail") as MeshInstance3D
	var far := n.get_node_or_null("Far") as MeshInstance3D
	_ok(det != null and far != null and det.visibility_range_end == LoadCenterNode.DETAIL_M
		and far.visibility_range_begin == LoadCenterNode.DETAIL_M, "detail to 12 m, the plain box beyond")
	var card := n.get_node_or_null("Door/Card") as Node3D
	_ok(card != null and card.get_child_count() > 3 and not card.visible, "the card has its lines, hidden while shut")
	_ok(n.door_at(Vector3(0.0, 0.0, 1.0), Vector3(0.0, 0.0, -1.0)) == 0 and n.prompt_for(0) == "Open the panel",
		"looking at the shut panel offers to open it")
	_ok(n.door_at(Vector3(0.0, 0.0, 5.0), Vector3(0.0, 0.0, -1.0)) == -1, "out of reach, nothing")
	n.snap_open(true)
	var ps := LoadCenter.space_pose(n._lc, 1)
	var c: Vector2 = ps["centre"]
	var idx := n.door_at(Vector3(c.x, c.y, 1.0), Vector3(0.0, 0.0, -1.0))
	_ok(idx == 1, "open, looking at space 1 picks its breaker (%d)" % idx)
	_ok(n.prompt_for(idx) == "Turn off 1: Kitchen", "the breaker says what it does (%s)" % n.prompt_for(idx))
	_ok(card.visible, "the card shows with the door open")
	# the card on the open door's inside: aimed at, it is its own part and takes a click
	var dxf := LoadCenterParts.door_xf(n._lc, 1.0)
	var cc := LoadCenterParts.card_rect(n._lc).get_center()
	var cp := dxf * Vector3(cc.x, cc.y, -0.0016)
	var inward := (dxf.basis * Vector3(0.0, 0.0, -1.0)).normalized()
	var ci := n.door_at(cp + inward * 0.8, -inward)
	_ok(ci == LoadCenterNode.CARD_IDX and n.prompt_for(ci) == "Edit the circuit directory" and n.takes_click(ci)
		and not n.takes_click(1), "aimed at the card on the open door: Edit the circuit directory, on a click (%d)" % ci)
	var glow := n.get_node_or_null("Door/Card/CardGlow") as Node3D
	n.set_door_hover(ci)
	var lit := glow != null and glow.visible
	n.set_door_hover(-1)
	_ok(lit and not glow.visible, "the card lights while aimed at, and goes dark after")
	_ok(n.door_at(cp - inward * 0.8, inward) != LoadCenterNode.CARD_IDX, "the card is not picked through the door's outside")
	n.set_show_inside(true)
	_ok(n.show_inside() and n.is_open() and n.get_node_or_null("Door/Card") != null,
		"Show inside keeps the door open and its parts named")
	n.free()
	_finish()


## A 20-space panel with a 2-pole, a tandem pair and singles.
func _panel() -> Dictionary:
	var lc := LoadCenter.defaults()
	lc["breakers"] = [
		{"space": 1, "poles": 1, "half": "", "amps": 15.0, "kind": "std", "role": "branch", "circuit": "f1.1", "label": "", "backup": false},
		{"space": 2, "poles": 2, "half": "", "amps": 30.0, "kind": "std", "role": "branch", "circuit": "f1.2", "label": "", "backup": false},
		{"space": 3, "poles": 1, "half": "a", "amps": 15.0, "kind": "std", "role": "branch", "circuit": "f1.3", "label": "", "backup": false},
		{"space": 3, "poles": 1, "half": "b", "amps": 15.0, "kind": "std", "role": "branch", "circuit": "f1.4", "label": "", "backup": false},
		{"space": 7, "poles": 1, "half": "", "amps": 20.0, "kind": "std", "role": "spare", "circuit": "", "label": "", "backup": false},
	]
	return LoadCenter.normalize(lc)


func _test_slots() -> void:
	var lc := _panel()
	var sc := LoadCenterParts.slot_counts(lc)
	# used: 1, 2, 4 (the 2-pole's second space), 3, 7
	_ok(int(sc["slots"]) == 5, "a slot for every used space (5, got %d)" % int(sc["slots"]))
	_ok(int(sc["slots"]) + int(sc["fillers"]) == 20, "slots and fillers make the 20 spaces")
	var empty := LoadCenter.normalize(LoadCenter.defaults())
	_ok(int(LoadCenterParts.slot_counts(empty)["fillers"]) == 20, "an empty panel is all fillers")
	var m := LoadCenterParts.static_mesh(lc)
	_ok(m.has_surface("deadfront") and m.has_surface("filler"), "the dead front and fillers are drawn")
	var inside := LoadCenterParts.static_mesh(lc, {"inside": true})
	_ok(not inside.has_surface("deadfront") and not inside.has_surface("filler"), "Show inside leaves the dead front off")
	_ok(inside.has_surface("copper") and inside.has_surface("breaker") and inside.has_surface("tub"),
		"inside: the tub, the bars and the breakers")


func _test_winding() -> void:
	var lc := _panel()
	var m := LoadCenterParts.static_mesh(lc)
	var bad: Array = []
	for s: String in LoadCenterParts.SURFACES:
		if not m.winding_ok(s):
			bad.append(s)
	_ok(bad.is_empty(), "every static triangle faces out (bad: %s)" % [bad])
	var d := LoadCenterParts.door_mesh(lc)
	_ok(d.winding_ok("door") and d.winding_ok("card"), "the door's triangles face out")
	_ok(LoadCenterParts.far_mesh(lc).triangle_count() > 0, "the far stand-in has a box")
	# the box: inside the tub's outline, the front at z = 0
	var bx := LoadCenter.box_size(lc)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for t: Array in m.triangles("tub"):
		for p: Vector3 in t:
			lo = Vector3(minf(lo.x, p.x), minf(lo.y, p.y), minf(lo.z, p.z))
			hi = Vector3(maxf(hi.x, p.x), maxf(hi.y, p.y), maxf(hi.z, p.z))
	_ok(absf(hi.x - lo.x - bx.x) < 0.001 and absf(hi.y - lo.y - bx.y) < 0.001, "the tub is the box's size")
	_ok(absf(hi.z) < 0.001 and absf(lo.z + bx.z) < 0.001, "the tub runs from the face back to its depth")


func _test_handles() -> void:
	var lc := _panel()
	var breakers: Array = lc["breakers"]
	var inside_all := true
	for b: Dictionary in breakers:
		var ps := LoadCenter.space_pose(lc, int(b["space"]), int(b["poles"]), str(b["half"]))
		var c: Vector2 = ps["centre"]
		var sz: Vector2 = ps["size"]
		var hs := LoadCenterParts.handle_size(lc, b)
		var xf := LoadCenterParts.handle_xf(lc, b, "on")
		var o := xf.origin
		if absf(o.y - c.y) > 1e-4 or absf(o.x - c.x) > sz.x * 0.5 or hs.y > sz.y:
			inside_all = false
	_ok(inside_all, "every handle sits in its breaker's space and fits it")
	var left: Dictionary = breakers[0]
	var right: Dictionary = breakers[1]
	var on_l := LoadCenterParts.handle_xf(lc, left, "on").basis.z
	var off_l := LoadCenterParts.handle_xf(lc, left, "off").basis.z
	var tr_l := LoadCenterParts.handle_xf(lc, left, "tripped").basis.z
	_ok(on_l.x < -0.1 and off_l.x > 0.1, "on the left column ON leans to the box's side, OFF to the middle")
	_ok(absf(tr_l.x) < 0.01, "a tripped handle stands half way")
	var on_r := LoadCenterParts.handle_xf(lc, right, "on").basis.z
	_ok(on_r.x > 0.1, "on the right column ON leans right")
	var tall := LoadCenterParts.handle_size(lc, right)
	var small := LoadCenterParts.handle_size(lc, left)
	_ok(tall.y > small.y * 1.8, "a 2-pole handle spans both its spaces (a tie bar)")
	var ha := LoadCenterParts.handle_xf(lc, breakers[2], "on").origin
	var hb := LoadCenterParts.handle_xf(lc, breakers[3], "on").origin
	_ok(ha.y > hb.y and absf(ha.y - hb.y - LoadCenter.PITCH_M * 0.5) < 1e-4, "a tandem's two handles stand half a space apart")
	_ok(LoadCenterParts.handle_xf(lc, left, "on").origin.z > LoadCenterParts.DEADFRONT_Z,
		"a handle stands out through the dead front")


func _test_door() -> void:
	var lc := _panel()
	var ds := LoadCenterParts.door_size(lc)
	var bx := LoadCenter.box_size(lc)
	_ok(ds.x > bx.x and ds.y > bx.y, "the door covers the box")
	var shut := LoadCenterParts.door_xf(lc, 0.0)
	var mid_shut := shut * Vector3(ds.x * 0.5, 0.0, 0.0)
	_ok(absf(mid_shut.x) < 1e-4 and mid_shut.z > LoadCenterParts.DEADFRONT_Z, "shut, the door's middle is over the box, in front of the dead front")
	var open := LoadCenterParts.door_xf(lc, 1.0)
	var free_edge := open * Vector3(ds.x, 0.0, 0.0)
	_ok(free_edge.z > ds.x * 0.8 and free_edge.x < -bx.x * 0.5, "open, the door swings out on its left hinge")
	_ok(shut.origin.is_equal_approx(open.origin), "the hinge does not move")


func _test_card() -> void:
	var lc := _panel()
	lc["make"] = "Sample"
	var circuits := [{"id": "f1.1", "name": "Kitchen", "amps": 15.0}, {"id": "f1.2", "name": "Range", "amps": 30.0},
		{"id": "f1.3", "name": "Bath", "amps": 15.0}, {"id": "f1.4", "name": "Hall", "amps": 15.0}]
	var lines := LoadCenterParts.card_lines(lc, circuits)
	var numbers := lines.filter(func(ln: Dictionary) -> bool: return str(ln.get("role", "")) == "number")
	_ok(numbers.size() == 20 and str((lines[0] as Dictionary)["text"]).contains("CIRCUIT DIRECTORY"),
		"the card has a heading and a number for every space (%d)" % numbers.size())
	var by := {}
	for ln: Dictionary in lines:
		if str(ln.get("role", "")) == "name":
			by[int(ln["space"])] = str(ln["text"])
	var space3: Array = lines.filter(func(ln: Dictionary) -> bool: return str(ln.get("role", "")) == "name" and int(ln["space"]) == 3)
	_ok(str(by.get(1, "")).contains("Kitchen 15 A"), "space 1 reads Kitchen 15 A")
	_ok(space3.size() == 2 and float((space3[0] as Dictionary)["pos"].y) != float((space3[1] as Dictionary)["pos"].y)
		and str(space3[0]["text"] + space3[1]["text"]).contains("Bath") and str(space3[0]["text"] + space3[1]["text"]).contains("Hall"),
		"a tandem space names both circuits, one on each half-line")
	_ok(str(by.get(7, "")).contains("spare"), "a spare reads spare")
	var r := LoadCenterParts.card_rect(lc)
	var inside := true
	for ln: Dictionary in lines:
		if not r.grow(0.001).has_point(ln["pos"] as Vector2):
			inside = false
	_ok(inside, "every line is on the card")
	var left_x := float((numbers[0] as Dictionary)["pos"].x)
	var right_x := float((numbers[1] as Dictionary)["pos"].x)
	_ok(left_x < right_x, "odd spaces in the left column, even in the right")
	circuits[0]["name"] = "Kitchen counter by the window, east"
	var fits := true
	var cut := false
	for ln: Dictionary in LoadCenterParts.card_lines(lc, circuits):
		var room := float(ln.get("width", r.size.x))
		if float(ln["size"]) * 0.56 * float(str(ln["text"]).length()) > room + 1e-6:
			fits = false
		if str(ln["text"]).ends_with("…"):
			cut = true
		if str(ln.get("role", "")) == "name" and int(ln["space"]) == 1 and float(ln["size"]) < LoadCenterParts.CARD_TEXT_MIN - 1e-6:
			fits = false
	_ok(fits and cut, "a long name is cut short to fit its column, never smaller than readable")


func _test_budget() -> void:
	var lc := LoadCenter.defaults()
	lc["spaces"] = 40
	lc["box_mm"] = LoadCenter.box_mm_for(40)
	var bs: Array = []
	for s in range(1, 41):
		for h in ["a", "b"]:
			bs.append({"space": s, "poles": 1, "half": h, "amps": 15.0, "kind": "std", "role": "branch",
				"circuit": "", "label": "", "backup": false})
	lc["tandem_ok"] = "all"
	lc["breakers"] = bs
	lc = LoadCenter.normalize(lc)
	var tris := LoadCenterParts.static_mesh(lc).triangle_count() + LoadCenterParts.door_mesh(lc).triangle_count()
	_ok(tris <= 9000, "a full 40-space panel of tandems stays under 9,000 triangles (%d)" % tris)
	for i in bs.size():
		bs[i]["circuit"] = "c%d" % i
	lc["breakers"] = bs
	var inside := LoadCenterParts.static_mesh(lc, {"inside": true})
	_ok(inside.triangle_count() <= 20000, "and with every cable drawn inside, under 20,000 (%d)" % inside.triangle_count())


## P2b: the inside view's wires, the numbers on the cover, ratings, sheath colours.
func _test_look() -> void:
	var lc := _panel()
	var inside := LoadCenterParts.static_mesh(lc, {"inside": true})
	var bad: Array = []
	for sf: String in LoadCenterParts.SURFACES:
		if not inside.winding_ok(sf):
			bad.append(sf)
	_ok(bad.is_empty(), "the cover-off view's triangles face out too (bad: %s)" % [bad])
	var bx := LoadCenter.box_size(lc)
	var out := 0
	for t: Array in inside.triangles("wire"):
		for q: Vector3 in t:
			if absf(q.x) > bx.x * 0.5 + 1e-4 or q.z > 0.001 or q.z < -bx.z - 1e-4 or q.y > bx.y * 0.5 + 0.03 \
					or q.y < -bx.y * 0.5 - 1e-4:
				out += 1
	_ok(inside.triangle_count() > LoadCenterParts.static_mesh(lc, {"inside": true, "_": 0}).triangle_count() - 1
		and inside.has_surface("wire") and out == 0, "the cables are drawn inside the box (%d points outside)" % out)
	var w := LoadCenterParts.sheath_color(15.0)
	var y := LoadCenterParts.sheath_color(20.0)
	var o := LoadCenterParts.sheath_color(30.0)
	_ok(w.b > 0.8 and y.r > 0.8 and y.b < 0.4 and o.r > 0.8 and o.g < 0.6 and o.g > y.g * 0.4,
		"sheaths: white for 15 A, yellow for 20 A, orange for 30 A")
	var nums := LoadCenterParts.space_numbers(lc)
	var outer := LoadCenter.BUS_HALF_M + LoadCenter.BREAKER_LEN_M
	var placed := nums.size() == 20
	for nb: Dictionary in nums:
		var pp: Vector2 = nb["pos"]
		var odd := int(str(nb["text"])) % 2 == 1
		if absf(pp.x) <= outer or absf(pp.x) >= bx.x * 0.5 or (pp.x < 0.0) != odd:
			placed = false
	_ok(placed, "a number for each space beside its slot, odd on the left")
	_ok(LoadCenterParts.rating_text({"amps": 20.0}) == "20", "a 20 A breaker's handle reads 20")
	var plain := LoadCenterParts.static_mesh(lc).triangle_count()
	var lc2 := lc.duplicate(true)
	(lc2["breakers"] as Array)[0]["kind"] = "gfci"
	_ok(LoadCenterParts.static_mesh(lc2).triangle_count() > plain, "a GFCI breaker has its test button")
