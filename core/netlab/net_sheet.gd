class_name NetSheet
extends RefCounted
## The Network Designer's diagram as data (plans/NETWORK_DESIGNER_PLAN.md
## Phase 2): where every device box, port, cable, Wi-Fi fan, radio link and
## power brick goes on a page. Both the on-screen diagram and the SVG export
## draw THIS, so they can never disagree.
##
## Page units are millimetres, x right, y DOWN (the screen's way; WireSheet
## uses y up, this does not need to).
##
## Columns, left to right: Internet | Router | Switches & PoE | Radio links &
## access points | Things (servers, computers, boards, cameras). Inside a
## column, devices stack in the order of what feeds them, so lines cross less.
##
## A cable leaves its port (on the box's bottom edge) straight down a short
## stub, runs along the gap under the box to a vertical channel between the
## columns (each cable its own lane, first fit), along it to the other box's
## height, and up into the other port. Nothing runs across a box. Power: each
## wall-powered device's brick stands on a rail along the bottom of the page,
## its cord in the column's left gap.
##
## layout(d) → {devices: {uid: {rect, col, ports: {pid: Vector2}, port_poe: {pid: bool},
##                               glyph, title, sub, level, powered}},
##              cables: [{uid, pts, round, kind, chip, chip_at, level, poe, a, b}],
##              radio: [{uid, kind wifi|ptp, a: Vector2, b: Vector2, pts (a curve), chip, level, da, db (device uids)}],
##              rail: {y, x0, x1}, bricks: [{uid, rect, label, cord}],
##              columns: [{x, w, title}], bounds: Rect2}
##
## Pure and autoload-free.

const COL_TITLES := ["Internet", "Router", "Switches & PoE", "Radio links & access points", "Things"]
const COL_OF_CLASS := {
	"uplink": 0, "modem": 0, "router": 1, "gateway": 1, "switch": 2, "injector": 2, "poe_adapter": 2,
	"splitter": 4, "ap": 3, "mesh_ap": 3, "ptp_radio": 3, "ptmp_ap": 3, "station": 3,
	"server": 4, "computer": 4, "board": 4, "camera": 4,
}
const BOX_H := 34.0
const BOX_MIN_W := 96.0
## The device picture at the box's left (page mm, square).
const ICON := 24.0
## Cable and cord corners are rounded by this much (page mm).
const CORNER_R := 2.6
const PORT_PITCH := 7.0
const PORT_W := 5.0
const ROW_GAP := 22.0
const COL_GAP := 46.0
const LANE := 2.6
const STUB := 3.0
const MARGIN := 12.0
const RAIL_GAP := 24.0
const BRICK := Vector2(16.0, 8.0)
## A length chip shows on runs longer than this on the page.
const CHIP_MIN_RUN := 30.0

const GLYPH_OF_CLASS := {
	"uplink": "uplink", "modem": "uplink", "router": "router", "gateway": "router", "switch": "switch",
	"injector": "injector", "poe_adapter": "injector", "splitter": "injector", "ap": "ap", "mesh_ap": "ap",
	"ptp_radio": "bridge", "ptmp_ap": "bridge", "station": "bridge", "server": "server",
	"computer": "client", "board": "board", "camera": "camera",
}


static var _wifi_named := {}


static func layout(d: Dictionary) -> Dictionary:
	_wifi_named.clear()
	var spec: Dictionary = d.get("spec", {}) as Dictionary
	var devs: Dictionary = d.get("devices", {}) as Dictionary
	var links: Dictionary = d.get("links", {}) as Dictionary
	var levels := _levels(d)
	# Columns and their stacking order.
	var cols: Array = [[], [], [], [], []]
	var order: Array = []
	for dv in spec.get("devices", []) as Array:
		order.append(str((dv as Dictionary)["uid"]))
	var parent := _parents(spec, devs)
	for uid in order:
		var c := int(COL_OF_CLASS.get(str((devs[uid]["row"] as Dictionary).get("class", "")), 4))
		(cols[c] as Array).append(uid)
	var rank := {}
	for c in 5:
		var arr: Array = cols[c]
		arr.sort_custom(func(x, y):
			var px := float(rank.get(str(parent.get(x, "")), -1))
			var py := float(rank.get(str(parent.get(y, "")), -1))
			if px != py:
				return px < py
			return order.find(x) < order.find(y))
		for i in arr.size():
			rank[arr[i]] = i + c * 1000
	# Lanes per gap: count what runs through each gap first, so the gap is wide enough.
	var gap_lanes := [0, 0, 0, 0, 0, 0]
	for lu in links:
		var l: Dictionary = links[lu]
		if str(l["kind"]) in ["wifi", "ptp"]:
			continue
		var ca := _col(devs, str(l["a"]["dev"]))
		var cb := _col(devs, str(l["b"]["dev"]))
		gap_lanes[_gap_for(ca, cb)] += 1
	var power_lanes := [0, 0, 0, 0, 0]
	for uid in order:
		if _has_brick(devs[uid]):
			power_lanes[_col(devs, uid)] += 1
	# Column x positions and widths.
	var columns: Array = []
	var x := MARGIN
	var col_w := []
	for c in 5:
		var w := 0.0
		for uid in cols[c]:
			w = maxf(w, _box_w(devs[uid]))
		col_w.append(w)
	for c in 5:
		var left_gap := COL_GAP + LANE * float(gap_lanes[c] + power_lanes[c])
		if (cols[c] as Array).is_empty() and c != 0 and int(gap_lanes[c]) == 0:
			left_gap = 0.0
		x += left_gap
		columns.append({"x": x, "w": float(col_w[c]), "title": COL_TITLES[c], "empty": (cols[c] as Array).is_empty(),
			"gap_left": x - left_gap})
		x += float(col_w[c])
	var right_edge := x + COL_GAP * 0.5 + LANE * float(gap_lanes[5])
	# Boxes.
	var out_devs := {}
	var max_y := MARGIN + 14.0
	for c in 5:
		var y := MARGIN + 14.0
		for uid in cols[c]:
			var dv: Dictionary = devs[uid]
			var w := _box_w(dv)
			var rect := Rect2(float(columns[c]["x"]) + (float(col_w[c]) - w) * 0.5, y, w, BOX_H)
			var ports := {}
			var poe := {}
			var plist: Array = (dv["row"] as Dictionary).get("ports", []) as Array
			var n := plist.size()
			for i in n:
				var pp := plist[i] as Dictionary
				var px := rect.position.x + (rect.size.x - PORT_PITCH * float(n - 1)) * 0.5 + PORT_PITCH * float(i)
				ports[str(pp["id"])] = Vector2(px, rect.end.y)
				poe[str(pp["id"])] = pp.has("poe_out")
			var r_row: Dictionary = dv["row"]
			var poe_n := 0
			for pp2 in plist:
				if (pp2 as Dictionary).has("poe_out"):
					poe_n += 1
			out_devs[uid] = {"rect": rect, "col": c, "ports": ports, "port_poe": poe, "look": NetLook.of(r_row),
				"size_mm": r_row.get("size_mm", [150, 30, 100]), "poe_n": poe_n, "lit": [],
				"glyph": str(GLYPH_OF_CLASS.get(str((dv["row"] as Dictionary).get("class", "")), "client")),
				"title": str(dv.get("label", "")), "sub": _sub_short(dv), "how": _how(dv), "level": str(levels.get(uid, "")),
				"powered": bool(dv.get("powered", false)), "model": str(dv.get("model", ""))}
			y += BOX_H + ROW_GAP
		max_y = maxf(max_y, y)
	# Cables.
	var used_lanes := [0, 0, 0, 0, 0, 0]
	var stub_n := {}
	var cables: Array = []
	var radio: Array = []
	var lkeys := links.keys()
	lkeys.sort()
	for lu in lkeys:
		var l: Dictionary = links[lu]
		var au := str(l["a"]["dev"])
		var bu := str(l["b"]["dev"])
		var lvl := str(levels.get("link:" + str(lu), ""))
		if str(l["kind"]) in ["wifi", "ptp"]:
			var ra: Rect2 = out_devs[au]["rect"]
			var rb: Rect2 = out_devs[bu]["rect"]
			var chip := ""
			var src_key := "%s|%s" % [au, str(l["kind"])]
			if float(l.get("length_m", -1.0)) > 0.0:
				chip = UiText.num(float(l["length_m"]), "m")
			if str(l["kind"]) == "wifi":
				chip = ("Wi-Fi · " + chip) if chip != "" else ""
				if chip == "" and not _wifi_named.has(src_key):
					chip = "Wi-Fi"
			_wifi_named[src_key] = true
			var ea := _edge_toward(ra, rb.get_center())
			var eb := _edge_toward(rb, ra.get_center())
			radio.append({"uid": str(lu), "kind": str(l["kind"]), "a": ea, "b": eb, "pts": _arc(ea, eb),
				"chip": chip, "level": lvl, "da": au, "db": bu})
			continue
		var pa := _port_pt(out_devs[au], str(l["a"].get("port", "")))
		var pb := _port_pt(out_devs[bu], str(l["b"].get("port", "")))
		var ca := int(out_devs[au]["col"])
		var cb := int(out_devs[bu]["col"])
		var g := _gap_for(ca, cb)
		var lane_x := _gap_x(columns, g, right_edge) + LANE * float(used_lanes[g])
		used_lanes[g] += 1
		var sa := STUB + LANE * float(int(stub_n.get(au, 0)))
		stub_n[au] = int(stub_n.get(au, 0)) + 1
		var sb := STUB + LANE * float(int(stub_n.get(bu, 0)))
		stub_n[bu] = int(stub_n.get(bu, 0)) + 1
		sa = minf(sa, ROW_GAP - 4.0)
		sb = minf(sb, ROW_GAP - 4.0)
		var pts := PackedVector2Array([pa, Vector2(pa.x, pa.y + sa), Vector2(lane_x, pa.y + sa),
			Vector2(lane_x, pb.y + sb), Vector2(pb.x, pb.y + sb), pb])
		var poe := str(l.get("poe_std", "")) != ""
		var chip2 := ""
		var run := absf(pa.x - lane_x) + absf(pa.y - pb.y) + absf(pb.x - lane_x)
		if poe:
			var pdu := bu if str((devs[bu]["power"] as Dictionary).get("link", "")) == str(lu) else au
			chip2 = "%s %s" % [_poe_word(str(l["poe_std"])), UiText.num(float(devs[pdu]["load"]["max"]), "W")]
		if float(l.get("length_m", -1.0)) > 0.0 and (run > CHIP_MIN_RUN or poe):
			chip2 = (chip2 + " · " if chip2 != "" else "") + UiText.num(float(l["length_m"]), "m")
		(out_devs[au]["lit"] as Array).append(str(l["a"].get("port", "")))
		(out_devs[bu]["lit"] as Array).append(str(l["b"].get("port", "")))
		cables.append({"uid": str(lu), "pts": pts, "round": fillet(pts, CORNER_R), "kind": str(l["kind"]), "chip": chip2,
			"chip_at": Vector2(lane_x, (pts[2].y + pts[3].y) * 0.5), "level": lvl, "poe": poe, "a": au, "b": bu})
	# Power rail and bricks.
	# Each brick gets its own slot along the rail, in cord order, so none sit
	# on top of each other; its cord drops from beside its device, jogs over
	# on its own height and down into the brick.
	var p_used := [0, 0, 0, 0, 0]
	var feeds: Array = []
	for uid in order:
		if not _has_brick(devs[uid]):
			continue
		var c := int(out_devs[uid]["col"])
		feeds.append({"uid": uid, "cord_x": float(columns[c]["x"]) - 4.0 - LANE * float(p_used[c])})
		p_used[c] += 1
	feeds.sort_custom(func(a, b): return float(a["cord_x"]) > float(b["cord_x"]))
	var jog_room := STUB + LANE * float(feeds.size())
	var rail_y := max_y + RAIL_GAP + jog_room
	var bricks: Array = []
	var next_x := INF
	var right_most := 0.0
	for i in feeds.size():
		var fd: Dictionary = feeds[i]
		var uid := str(fd["uid"])
		var rect: Rect2 = out_devs[uid]["rect"]
		var cord_x := float(fd["cord_x"])
		var slot := minf(cord_x, next_x - BRICK.x - 4.0)
		slot = maxf(slot, MARGIN + BRICK.x * 0.5)
		next_x = slot
		right_most = maxf(right_most, slot)
		var brect := Rect2(Vector2(slot - BRICK.x * 0.5, rail_y - BRICK.y - 6.0), BRICK)
		var jog_y := brect.position.y - STUB - LANE * float(i)
		var pw: Dictionary = devs[uid]["power"]
		var ad: Dictionary = NetCatalog.ADAPTERS.get(str(pw.get("adapter", "")), {}) as Dictionary
		var cord := PackedVector2Array([Vector2(rect.position.x, rect.get_center().y), Vector2(cord_x, rect.get_center().y),
			Vector2(cord_x, jog_y), Vector2(slot, jog_y), Vector2(slot, brect.position.y)])
		bricks.append({"uid": uid, "rect": brect, "label": str(ad.get("label", "Power")), "cord": fillet(cord, CORNER_R),
			"v": float(ad.get("v", 0.0))})
	var bounds := Rect2(Vector2.ZERO, Vector2(right_edge + MARGIN, rail_y + MARGIN))
	return {"devices": out_devs, "cables": cables, "radio": radio,
		"rail": {"y": rail_y, "x0": MARGIN, "x1": right_edge}, "bricks": bricks,
		"columns": columns, "bounds": bounds}


static func _levels(d: Dictionary) -> Dictionary:
	var out := {}
	var rank := {"error": 3, "warn": 2, "info": 1}
	for c in d.get("checks", []) as Array:
		var cd := c as Dictionary
		var lv := str(cd["level"])
		if lv == "info":
			continue
		for id in cd.get("ids", []) as Array:
			if int(rank.get(lv, 0)) > int(rank.get(str(out.get(id, "")), 0)):
				out[str(id)] = lv
		var fx: Dictionary = (cd.get("fix", {}) as Dictionary).get("args", {}) as Dictionary
		if fx.has("link") and str(fx["link"]) != "":
			out["link:" + str(fx["link"])] = lv
	return out


## Who feeds whom: a device's parent = the end of its first cable that sits
## in an earlier column.
static func _parents(spec: Dictionary, devs: Dictionary) -> Dictionary:
	var out := {}
	for l in spec.get("links", []) as Array:
		var a := str(l["a"]["dev"])
		var b := str(l["b"]["dev"])
		if not devs.has(a) or not devs.has(b):
			continue
		var ca := _col(devs, a)
		var cb := _col(devs, b)
		if ca < cb and not out.has(b):
			out[b] = a
		elif cb < ca and not out.has(a):
			out[a] = b
	return out


static func _col(devs: Dictionary, uid: String) -> int:
	return int(COL_OF_CLASS.get(str((devs[uid]["row"] as Dictionary).get("class", "")), 4))


## The gap a cable runs in: the one right of the left-hand column (5 = the
## page's right edge, for two things in the last column).
static func _gap_for(ca: int, cb: int) -> int:
	return mini(maxi(ca, cb), 4) if ca != cb else mini(ca + 1, 5)


static func _gap_x(columns: Array, g: int, right_edge: float) -> float:
	if g >= 5:
		var last: Dictionary = columns[4]
		return float(last["x"]) + float(last["w"]) + 6.0
	return float((columns[g] as Dictionary)["gap_left"]) + 6.0


static func _box_w(dv: Dictionary) -> float:
	var n := ((dv["row"] as Dictionary).get("ports", []) as Array).size()
	return maxf(BOX_MIN_W, PORT_PITCH * float(n) + 8.0)


## The corners of an orthogonal polyline rounded by up to `r` (never more than
## half the shorter leg), each as a few arc points. Drawing only: hit tests
## use the square polyline.
static func fillet(pts: PackedVector2Array, r: float, steps: int = 5) -> PackedVector2Array:
	if pts.size() < 3 or r <= 0.01:
		return pts
	var out := PackedVector2Array()
	out.append(pts[0])
	for i in range(1, pts.size() - 1):
		var p := pts[i]
		var da := pts[i - 1] - p
		var db := pts[i + 1] - p
		var la := da.length()
		var lb := db.length()
		if la < 0.01 or lb < 0.01:
			continue
		var rr := minf(r, minf(la, lb) * 0.5)
		var p0 := p + da / la * rr
		var p1 := p + db / lb * rr
		out.append(p0)
		for k in range(1, steps):
			var t := float(k) / float(steps)
			out.append(p0.lerp(p, t).lerp(p.lerp(p1, t), t))
		out.append(p1)
	out.append(pts[pts.size() - 1])
	return out


## A gentle arc from a to b (radio links), bowed to the right of a → b.
static func _arc(a: Vector2, b: Vector2) -> PackedVector2Array:
	var d := b - a
	var n := Vector2(-d.y, d.x).normalized() * clampf(d.length() * 0.12, 2.0, 18.0)
	var c := (a + b) * 0.5 + n
	var out := PackedVector2Array()
	for k in 17:
		var t := float(k) / 16.0
		out.append(a.lerp(c, t).lerp(c.lerp(b, t), t))
	return out


static func _has_brick(dv: Dictionary) -> bool:
	var pw: Dictionary = dv.get("power", {}) as Dictionary
	var via := str(pw.get("via", ""))
	return via != "poe" and via != "none" and via != "" and bool(pw.get("ok", false))


static func _sub(dv: Dictionary, _d: Dictionary) -> String:
	var r: Dictionary = dv["row"]
	var w := UiText.num(float(dv["own"]["typ"]), "W")
	var pw: Dictionary = dv.get("power", {}) as Dictionary
	var how := ""
	match str(pw.get("via", "")):
		"poe":
			how = _poe_word(str(pw.get("std", ""))) if bool(pw.get("ok", false)) else "no PoE"
		"none":
			how = "" if bool(r.get("antenna_only", false)) else "no power"
		"usb_c":
			how = "USB-C"
		"dc_barrel", "dc_terminal":
			how = "DC adapter"
		_:
			how = "outlet"
	return "%s · %s" % [str(r.get("model", "")), w] + ((" · " + how) if how != "" else "")


## "U6+ · 6 W": the model and its typical draw (the card's second line).
static func _sub_short(dv: Dictionary) -> String:
	return "%s · %s" % [str((dv["row"] as Dictionary).get("model", "")), UiText.num(float(dv["own"]["typ"]), "W")]


## How it is powered, in one or two words ("PoE+", "USB-C", "Outlet").
static func _how(dv: Dictionary) -> String:
	var r: Dictionary = dv["row"]
	var pw: Dictionary = dv.get("power", {}) as Dictionary
	match str(pw.get("via", "")):
		"poe":
			return _poe_word(str(pw.get("std", ""))) if bool(pw.get("ok", false)) else "No PoE"
		"none":
			return "Passive" if bool(r.get("antenna_only", false)) else "No power"
		"usb_c":
			return "USB-C"
		"dc_barrel", "dc_terminal":
			return "DC adapter"
	return "Outlet"


static func _poe_word(std: String) -> String:
	match std:
		"af":
			return "PoE"
		"at":
			return "PoE+"
		"bt3", "bt4":
			return "PoE++"
		"passive24":
			return "24 V PoE"
		"passive27":
			return "27 V PoE"
		"passive48":
			return "48 V PoE"
	return "PoE"


static func _port_pt(od: Dictionary, pid: String) -> Vector2:
	var ports: Dictionary = od["ports"]
	if ports.has(pid):
		return ports[pid]
	var r: Rect2 = od["rect"]
	return Vector2(r.get_center().x, r.end.y)


static func _edge_toward(r: Rect2, p: Vector2) -> Vector2:
	var c := r.get_center()
	var dir := p - c
	if dir.length() < 0.001:
		return c
	var tx := (r.size.x * 0.5) / maxf(absf(dir.x), 0.0001)
	var ty := (r.size.y * 0.5) / maxf(absf(dir.y), 0.0001)
	return c + dir * minf(tx, ty)


## Hit tests on the page (mm). → uid / "" ; port → {dev, port} / {}.
static func device_at(lay: Dictionary, p: Vector2) -> String:
	for uid in lay["devices"]:
		if (lay["devices"][uid]["rect"] as Rect2).grow(1.0).has_point(p):
			return str(uid)
	return ""


static func port_at(lay: Dictionary, p: Vector2, r: float = 3.5) -> Dictionary:
	var best := {}
	var bd := r
	for uid in lay["devices"]:
		var ports: Dictionary = lay["devices"][uid]["ports"]
		for pid in ports:
			var dd := (ports[pid] as Vector2).distance_to(p)
			if dd < bd:
				bd = dd
				best = {"dev": str(uid), "port": str(pid)}
	return best


static func cable_at(lay: Dictionary, p: Vector2, r: float = 2.0) -> String:
	var best := ""
	var bd := r
	for c in lay["cables"]:
		var pts: PackedVector2Array = c["pts"]
		for i in pts.size() - 1:
			var q := Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])
			var dd := q.distance_to(p)
			if dd <= bd:
				bd = dd
				best = str(c["uid"])
	return best


const SVG_COL := {"error": "#e5534b", "warn": "#d9a23a", "": "#3fb8af"}


## The diagram as an SVG (page mm, dark background).
static func svg(lay: Dictionary, title: String = "Network") -> String:
	var b: Rect2 = lay["bounds"]
	var w := b.size.x
	var h := b.size.y + 10.0
	var s := PackedStringArray()
	s.append('<svg xmlns="http://www.w3.org/2000/svg" width="%smm" height="%smm" viewBox="0 0 %s %s">' % [_f(w), _f(h), _f(w), _f(h)])
	s.append('<rect x="0" y="0" width="%s" height="%s" fill="#0f1628"/>' % [_f(w), _f(h)])
	s.append('<text x="%s" y="8" font-family="sans-serif" font-size="5" fill="#e6edf7">%s</text>' % [_f(MARGIN), _esc(title)])
	for c in lay["columns"]:
		if bool(c.get("empty", false)):
			continue
		s.append('<text x="%s" y="%s" font-family="sans-serif" font-size="3" fill="#8b98b0">%s</text>' % [_f(float(c["x"])), _f(MARGIN + 8.0), _esc(str(c["title"]))])
	var rail: Dictionary = lay["rail"]
	s.append('<line x1="%s" y1="%s" x2="%s" y2="%s" stroke="#d9a23a" stroke-width="0.8"/>' % [_f(float(rail["x0"])), _f(float(rail["y"])), _f(float(rail["x1"])), _f(float(rail["y"]))])
	for br in lay["bricks"]:
		s.append('<polyline points="%s" fill="none" stroke="#8a8f99" stroke-width="0.4" stroke-linejoin="round"/>' % _pts(br["cord"]))
		var r: Rect2 = br["rect"]
		s.append('<rect x="%s" y="%s" width="%s" height="%s" rx="1" fill="#2a2f3a" stroke="#d9a23a" stroke-width="0.3"/>' % [_f(r.position.x), _f(r.position.y), _f(r.size.x), _f(r.size.y)])
		s.append('<line x1="%s" y1="%s" x2="%s" y2="%s" stroke="#d9a23a" stroke-width="0.4"/>' % [_f(r.get_center().x), _f(r.end.y), _f(r.get_center().x), _f(float(rail["y"]))])
	for c in lay["cables"]:
		var col := str(SVG_COL.get(str(c["level"]), "#3fb8af"))
		s.append('<polyline points="%s" fill="none" stroke="#0b0f18" stroke-width="%s" stroke-linejoin="round"/>' % [_pts(c["round"]), "1.6" if bool(c["poe"]) else "1.3"])
		s.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="%s" stroke-linejoin="round"/>' % [_pts(c["round"]), col, "0.9" if bool(c["poe"]) else "0.6"])
		if str(c["chip"]) != "":
			var m: Vector2 = c["chip_at"]
			s.append('<text x="%s" y="%s" font-family="sans-serif" font-size="2.4" fill="%s">%s</text>' % [_f(m.x + 1.0), _f(m.y), "#f0c94a" if bool(c["poe"]) else "#cfd8e6", _esc(str(c["chip"]))])
	for r2 in lay["radio"]:
		var a: Vector2 = r2["a"]
		var bb: Vector2 = r2["b"]
		s.append('<polyline points="%s" fill="none" stroke="%s" stroke-width="0.6" stroke-dasharray="2,1.5"/>' % [_pts(r2["pts"]), str(SVG_COL.get(str(r2["level"]), "#7fb3ff"))])
	for uid in lay["devices"]:
		var dv: Dictionary = lay["devices"][uid]
		var r3: Rect2 = dv["rect"]
		var stroke := str(SVG_COL.get(str(dv["level"]), "#41506b"))
		s.append('<rect x="%s" y="%s" width="%s" height="%s" rx="2" fill="#18213a" stroke="%s" stroke-width="0.5"/>' % [_f(r3.position.x), _f(r3.position.y), _f(r3.size.x), _f(r3.size.y), stroke])
		var ic := Rect2(r3.position + Vector2(3.0, 3.0), Vector2(ICON, BOX_H - 9.0))
		s.append('<rect x="%s" y="%s" width="%s" height="%s" rx="1.5" fill="%s" stroke="#00000066" stroke-width="0.3"/>' % [_f(ic.position.x + 2.0), _f(ic.position.y + ic.size.y * 0.3), _f(ic.size.x - 4.0), _f(ic.size.y * 0.45), "#" + ((dv["look"] as Dictionary)["body"] as Color).to_html(false)])
		var tx0 := r3.position.x + ICON + 6.0
		s.append('<text x="%s" y="%s" font-family="sans-serif" font-size="3" fill="#e6edf7">%s</text>' % [_f(tx0), _f(r3.position.y + 8.0), _esc(str(dv["title"]))])
		s.append('<text x="%s" y="%s" font-family="sans-serif" font-size="2.2" fill="#8b98b0">%s</text>' % [_f(tx0), _f(r3.position.y + 12.5), _esc(str(dv["sub"]))])
		for pid in dv["ports"]:
			var p: Vector2 = dv["ports"][pid]
			s.append('<rect x="%s" y="%s" width="%s" height="3" fill="%s"/>' % [_f(p.x - PORT_W * 0.5), _f(p.y - 3.0), _f(PORT_W), "#f0c94a" if bool(dv["port_poe"][pid]) else "#9aa7bd"])
	s.append("</svg>")
	return "\n".join(s)


static func _f(x: float) -> String:
	return str(snappedf(x, 0.01))


static func _pts(p: PackedVector2Array) -> String:
	var parts := PackedStringArray()
	for v in p:
		parts.append("%s,%s" % [_f(v.x), _f(v.y)])
	return " ".join(parts)


static func _esc(t: String) -> String:
	return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")
