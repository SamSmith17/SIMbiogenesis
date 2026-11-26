extends SceneTree

## Network Designer Phase 2 (offline): the diagram layout (NetSheet), share
## codes (NetPack) and the 3D studio (NetBuilder).
## plans/NETWORK_DESIGNER_PLAN.md §5.
##
## Carries EXPECTED_CHECKS; --import first.
##   godot --headless --path . --script core/netlab/net_sheet_selftest.gd

const EXPECTED_CHECKS := 38

var _checks := 0
var _fails := 0


func _init() -> void:
	var spec: Dictionary = NetAuto.propose({"uplink": "gen_starlink_std", "prefer": "unifi",
		"things": [{"kind": "server"}, {"kind": "this_computer"}, {"kind": "board"}, {"kind": "board"}, {"kind": "camera"}]})["spec"]
	var d := NetSolve.solve(spec)
	_test_sheet(d)
	_test_pack(spec)
	_test_builder(d)
	_test_looks(d)
	if _checks != EXPECTED_CHECKS:
		_fails += 1
		print("FAIL check count %d != EXPECTED_CHECKS %d" % [_checks, EXPECTED_CHECKS])
	print("NET SHEET SELFTEST %s  (%d checks, %d failed)" % ["PASS" if _fails == 0 else "FAIL", _checks, _fails])
	quit(0 if _fails == 0 else 1)


func _ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_fails += 1
		print("  FAIL " + what)


func _test_sheet(d: Dictionary) -> void:
	var lay := NetSheet.layout(d)
	var devs: Dictionary = lay["devices"]
	_ok(devs.size() == (d["spec"]["devices"] as Array).size(), "every device has a box (%d)" % devs.size())
	# No two boxes overlap.
	var overlap := false
	var keys := devs.keys()
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			if (devs[keys[i]]["rect"] as Rect2).grow(-0.5).intersects((devs[keys[j]]["rect"] as Rect2).grow(-0.5)):
				overlap = true
	_ok(not overlap, "no boxes overlap")
	# Columns run left to right by class.
	var up_x := INF
	var thing_x := -INF
	for uid in devs:
		var cls := str(d["devices"][uid]["row"]["class"])
		var rx := (devs[uid]["rect"] as Rect2).position.x
		if cls == "uplink":
			up_x = minf(up_x, rx)
		if cls in ["board", "camera", "server", "computer"]:
			thing_x = maxf(thing_x, rx)
	_ok(up_x < thing_x, "the internet is left of the things")
	# Cable routes are orthogonal, start and end on their ports, and miss other boxes.
	var ortho := true
	var ends := true
	var through := false
	for c in lay["cables"] as Array:
		var pts: PackedVector2Array = c["pts"]
		for k in pts.size() - 1:
			if absf(pts[k].x - pts[k + 1].x) > 0.01 and absf(pts[k].y - pts[k + 1].y) > 0.01:
				ortho = false
		var a: Dictionary = devs[c["a"]]
		var b: Dictionary = devs[c["b"]]
		if not ((a["rect"] as Rect2).grow(0.1).has_point(pts[0]) and (b["rect"] as Rect2).grow(0.1).has_point(pts[-1])):
			ends = false
		for k in range(1, pts.size() - 2):
			var mid := (pts[k] + pts[k + 1]) * 0.5
			for uid in devs:
				if (devs[uid]["rect"] as Rect2).grow(-1.0).has_point(mid):
					through = true
	_ok((lay["cables"] as Array).size() > 0, "there are cables")
	_ok(ortho, "cables run in straight legs")
	_ok(ends, "cables start and end on their devices")
	_ok(not through, "no cable runs through a box")
	# Picking.
	var any_uid := str(keys[0])
	var r: Rect2 = devs[any_uid]["rect"]
	_ok(NetSheet.device_at(lay, r.get_center()) == any_uid, "a click in a box picks it")
	var c0: Dictionary = (lay["cables"] as Array)[0]
	var cp: PackedVector2Array = c0["pts"]
	_ok(NetSheet.cable_at(lay, (cp[2] + cp[3]) * 0.5) == str(c0["uid"]), "a click on a cable picks it")
	var pd: Dictionary = devs[c0["a"]]
	var pp: Vector2 = (pd["ports"] as Dictionary).values()[0] if not (pd["ports"] as Dictionary).is_empty() else Vector2.INF
	_ok(pp == Vector2.INF or not NetSheet.port_at(lay, pp).is_empty(), "a click on a port picks it")
	_ok(NetSheet.device_at(lay, Vector2(-500, -500)) == "", "a click off the sheet picks nothing")
	var bounds: Rect2 = lay["bounds"]
	var inside := true
	for uid in devs:
		if not bounds.encloses(devs[uid]["rect"]):
			inside = false
	_ok(inside, "the page holds every box")
	var svg := NetSheet.svg(lay, "Test <net>")
	_ok(svg.begins_with("<svg") or svg.begins_with("<?xml"), "the SVG starts as SVG")
	_ok(svg.find("Test &lt;net&gt;") >= 0, "the SVG title is escaped")
	_ok(svg.count("<rect") >= devs.size(), "the SVG draws every box")


func _test_pack(spec: Dictionary) -> void:
	var code := NetPack.encode(spec)
	_ok(code.begins_with(NetPack.PREFIX), "a share code starts with its prefix")
	var back := NetPack.decode(code)
	_ok(bool(back["ok"]), "a share code reads back")
	_ok(NetSpec.key_of(back["spec"]) == NetSpec.key_of(NetPack.clean(spec)), "the design survives the round trip")
	# Junk is dropped.
	var dirty := spec.duplicate(true)
	(dirty["devices"] as Array).append({"uid": "x1", "model": "no_such_thing"})
	(dirty["devices"][0] as Dictionary)["place"] = {"graph_item_id": "secret_1", "prop_id": "p9", "pos": [1.0, 2.0]}
	(dirty["devices"][0] as Dictionary)["opts"]["ip"] = "192.168.1.1"
	var cleaned := NetPack.clean(dirty)
	var txt := JSON.stringify(cleaned)
	_ok(txt.find("no_such_thing") < 0, "unknown models are dropped")
	_ok(txt.find("secret_1") < 0 and txt.find("192.168.1.1") < 0, "site bindings and addresses never travel")
	_ok(not bool(NetPack.decode("hello")["ok"]), "random text is refused")
	_ok(not bool(NetPack.decode(NetPack.PREFIX + "AAAA:99")["ok"]), "a damaged code is refused")


func _test_builder(d: Dictionary) -> void:
	var b := NetBuilder.new()
	b.build(d)
	var n := 0
	for uid in d["devices"]:
		if b.device_box(str(uid)).size != Vector3.ZERO:
			n += 1
	_ok(n == (d["devices"] as Dictionary).size(), "every device stands in the studio (%d)" % n)
	var cables := 0
	for c in b.get_children():
		if str(c.name).begins_with("Cable_"):
			cables += 1
	_ok(cables > 0, "patch cables are drawn (%d)" % cables)
	# A ray straight at a jack picks it.
	var jks: Dictionary = b.jacks()
	var uid0 := str(jks.keys()[0])
	var pid0 := str((jks[uid0] as Dictionary).keys()[0])
	var jp: Vector3 = jks[uid0][pid0]
	var hit := b.pick_jack(jp + Vector3(0, 0, 1.0), Vector3(0, 0, -1))
	_ok(str(hit.get("dev", "")) == uid0, "a ray at a jack picks its device")
	var box := b.device_box(uid0)
	_ok(b.pick_device(box.get_center() + Vector3(0, 0, 2.0), Vector3(0, 0, -1)) != "", "a ray at a device picks it")
	b.set_status(uid0, "error")
	var red := b.status_of(uid0)
	b.set_status(uid0, "ok")
	_ok(red.r > 0.8 and red.g < 0.5 and b.status_of(uid0) != red, "a device's status light follows its state")
	b.set_label_mode("selected")
	b.set_selected(uid0)
	var other := ""
	for u in d["devices"]:
		if str(u) != uid0:
			other = str(u)
			break
	_ok(b.label_visible(uid0) and not b.label_visible(other), "only the selected device's name floats over it")
	b.free()


## Every catalog device has a look the 3D builder and the 2D icons know, and
## builds; cables draw with rounded corners that keep their ends.
func _test_looks(d: Dictionary) -> void:
	var bad: Array = []
	var dishes_ok := true
	for r in NetCatalog.all():
		var lk := NetLook.of(r as Dictionary)
		if not (str(lk["shape"]) in NetLook.SHAPES) or not (lk["body"] is Color):
			bad.append(str(r["id"]))
		if str(lk["shape"]) == "dish" and float(lk.get("dish_mm", 0.0)) < 200.0:
			dishes_ok = false
	_ok(bad.is_empty(), "every device has a known look %s" % str(bad))
	_ok(dishes_ok, "every dish has a reflector size")
	_ok(str(NetLook.of(NetCatalog.row("ui_u6_plus"))["shape"]) == "puck" and bool(NetLook.of(NetCatalog.row("ui_u6_plus"))["led_ring"]),
		"a UniFi AP is a puck with a light ring")
	_ok(str(NetLook.of(NetCatalog.row("ui_usw_24_poe"))["shape"]) == "rack", "a 19-inch switch is rack gear")
	var built := 0
	var b := NetBuilder.new()
	for r in NetCatalog.all():
		var rr := NetCatalog.resolve(str(r["id"]))
		b._device(str(r["id"]), {"row": rr, "label": "", "powered": true, "state": "ok", "lit": {}},
			Vector3.ZERO, NetPlace.size_of(rr), true)
		if b.get_node_or_null("Dev_" + str(r["id"])) != null:
			built += 1
	_ok(built == NetCatalog.all().size(), "every catalog device builds in 3D (%d)" % built)
	var ap := b.get_node_or_null("Dev_ui_lbe_5ac_gen2")
	_ok(ap != null and ap.get_node_or_null("Reflector") != null and ap.get_node_or_null("Bracket") != null,
		"a dish radio is drawn with its reflector and a clamp")
	var sw := b.get_node_or_null("Dev_ui_usw_lite_8_poe")
	_ok(sw != null and sw.find_children("PoeMark*", "", true, false).size() == 4, "a switch marks its PoE ports (4)")
	b.free()
	var lay := NetSheet.layout(d)
	var c0: Dictionary = (lay["cables"] as Array)[0]
	var sq: PackedVector2Array = c0["pts"]
	var rd: PackedVector2Array = c0["round"]
	_ok(rd.size() > sq.size() and rd[0] == sq[0] and rd[rd.size() - 1] == sq[sq.size() - 1], "cable corners are rounded, ends kept")
	var near := true
	for p in rd:
		var dmin := INF
		for i in sq.size() - 1:
			dmin = minf(dmin, Geometry2D.get_closest_point_to_segment(p, sq[i], sq[i + 1]).distance_to(p))
		if dmin > NetSheet.CORNER_R:
			near = false
	_ok(near, "a rounded cable stays within its corner radius of the square run")
	var radio_ok := true
	for r2 in lay["radio"]:
		if ((r2 as Dictionary)["pts"] as PackedVector2Array).size() < 3:
			radio_ok = false
	_ok(radio_ok, "radio links draw as curves")
