class_name DeckBuilder
extends RefCounted

## What a bridge is built of (F-058 phase 5b), pure and worker-safe: a plate on beams,
## an edge upstand with a plain rail, walls under its two ends and piers between,
## never closer than PIER_CLEAR to a road, a railway or water below. Works from
## DeckProfile's records; the carriageway itself is the street ribbon, run on across.
## Every number marked "estimate" is ours.

## Piers stand about this far apart (m, estimate); a shorter bridge has none.
const PIER_MIN_M := 25.0
const PIER_STEP_M := 31.0
const PIER_CLEAR := 1.5
const PIER_R := 0.45
## A span over water longer than this gets a pier in the water after all (m, estimate).
const WET_SPAN_M := 45.0
## A pier this short is not worth standing (m under the deck).
const PIER_LOW := 1.2
const FOOT_M := 2.5          # piers and end walls go this far into the ground
const PLATE_M := 0.3
const UPSTAND_H := 0.25
const RAIL_H := 1.05
const BEAM_W := 0.45
const BEAM_STEP := 2.6
const RAIL_BELOW := 3.0      # half a railway's track bed
## A street lies on the deck where its height is this close.
const ON_DECK := 0.8

const CONCRETE := "concrete"
const STEEL := "steel"
## A bridge no longer than this on a small road is steel girders (m, estimate), and so
## is one built before this year.
const SHORT_STEEL_M := 18.0
const OLD_BEFORE := 1950
const GIRDER_W := 0.28
## What a face is, for deck.gdshader (its DK_* constants mirror these).
const K_OPEN := 0
const K_UNDER := 1
const K_GIRDER := 2
const K_GALV := 3
const K_JOINT := 4
const K_PAVING := 5
const K_FLOOR := 6
const K_SHELTER := 7
## Rust reaches this far along the beams from a bearing (m).
const BEARING_M := 3.0
## The slab's own top lies this far under the street drawn on it (m).
const UNDER_STREET := 0.03
## An expansion joint: how long along the street, and how far over it (m).
const JOINT_M := 0.3
const JOINT_LIFT := 0.015
## Wing walls: how long, and only beside an end wall at least this high (m).
const WING_M := 5.0
const WING_MIN_M := 1.5
## Paving on the bank under an end: rows this far from the wall, kept where the ground
## falls at least PAVING_FALL_M from one to the next.
const PAVING_ROWS: Array[float] = [0.45, 2.0, 3.5, 5.0, 6.5]
const PAVING_FALL_M := 0.25
## The shadow's box: this far in from the deck's sides and under its top (m).
const SHADE_INSET := 0.1
const SHADE_TOP := 0.1
## A bank's W-beam runs on at most this far from the bridge (m).
const APPROACH_MAX_M := 60.0


## Fills each record's `piers` [{s, y, foot, cols}], `open` (per side, a byte a segment:
## 1 = no rail, another street joins there), `made_of`, `rail` (BarrierBuilder's kind),
## `arrays` {concrete, metal (barriers and joints), shadow} and `faces`.
## `fin` = the ground as the streets leave it (banks and cuts), for what lies on it.
static func build(net: StreetNet, decks: Array, gr: StreetGround, under: Array = [], fin: StreetGround = null) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var stats := {"piers": 0, "piers_skipped": 0, "deck_tris": 0, "rail_tris": 0}
	var ends := _chain_ends(net)
	for d: Dictionary in decks:
		var near := _near(net, d)
		var foot := bool(d.get("foot", false))
		var ci := int(d.get("ci", -1))
		var tags: Dictionary = net.chains[ci].get("tags", {}) if ci >= 0 and ci < net.chains.size() else {}
		d["made_of"] = made_of(str(d.get("cls", "")), float(d["L"]), tags, foot)
		d["rail"] = BarrierBuilder.kind_for(str(d.get("cls", "")), foot)
		d["open"] = open_sides(net, d, near)
		d["piers"] = piers(net, d, near, gr, under, stats)
		_mesh(net, d, gr, fin, near, ends)
		stats["deck_tris"] = int(stats["deck_tris"]) + (d["arrays"]["concrete"][0] as PackedVector3Array).size() / 3
		stats["rail_tris"] = int(stats["rail_tris"]) + (d["arrays"]["metal"][0] as PackedVector3Array).size() / 3
	stats["build_ms"] = StreetNet._ms(t0)
	return stats


## The streets whose boxes touch the deck's, itself left out.
static func _near(net: StreetNet, d: Dictionary) -> PackedInt32Array:
	var pts: PackedVector2Array = d["pts"]
	var bb := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		bb = bb.expand(p)
	bb = bb.grow(float(d["w"]) + 4.0)
	var out := PackedInt32Array()
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if c["dead"] or ci == int(d.get("ci", -1)):
			continue
		var b := Rect2((c["pts"] as PackedVector2Array)[0], Vector2.ZERO)
		for p: Vector2 in c["pts"]:
			b = b.expand(p)
		if bb.intersects(b.grow(float(c["wt"])), true):
			out.append(ci)
	return out


static func _heights(c: Dictionary) -> Dictionary:
	return c["dk"] if c["bridge"] and c.has("dk") else (c if c.has("hs") else {})


## [right, left]: where a ramp or a junction joins the deck, its edge stays open.
static func open_sides(net: StreetNet, d: Dictionary, near: PackedInt32Array) -> Array:
	var pts: PackedVector2Array = d["pts"]
	var out: Array = []
	for side: float in [1.0, -1.0]:
		var o := PackedByteArray()
		o.resize(pts.size() - 1)
		for i in pts.size() - 1:
			for f: float in [0.15, 0.5, 0.85]:
				var n := (d["n"][i] as Vector2).lerp(d["n"][i + 1], f)
				var p := pts[i].lerp(pts[i + 1], f) + n * (float(d["w"]) - 0.25) * side
				var y := lerpf(d["y"][i], d["y"][i + 1], f)
				if _joined_at(net, near, p, y):
					o[i] = 1
					break
		out.append(o)
	return out


static func _joined_at(net: StreetNet, near: PackedInt32Array, p: Vector2, y: float) -> bool:
	for ci in near:
		var c: Dictionary = net.chains[ci]
		var on := _heights(c)
		if on.is_empty():
			continue
		var h := StreetNet.nearest(c, p)
		if not h[2] and absf(float(h[1])) < float(c["wt"]) + 0.2 \
				and absf(float(StreetProfile.surface(on, h[0], h[1])[0]) - y) < ON_DECK:
			return true
		for k: String in ["cl_a", "cl_b"]:
			var cl: Variant = c.get(k)
			if cl != null and (cl as Dictionary).has("plane") and Geometry2D.is_point_in_polygon(p, cl["poly"]) \
					and absf(StreetProfile.plane_h(cl["plane"], p) - y) < ON_DECK:
				return true
	return false


# ---- piers --------------------------------------------------------------------

## Free of every road, railway and water by PIER_CLEAR, the column's own size included.
static func clear_at(net: StreetNet, near: PackedInt32Array, under: Array, p: Vector2, top: float, wet := false) -> bool:
	for ci in near:
		var c: Dictionary = net.chains[ci]
		var on := _heights(c)
		var h := StreetNet.nearest(c, p)
		if h[2] and p.distance_to(StreetNet.point_at(c, h[0])) > float(c["wt"]) + PIER_CLEAR + PIER_R:
			continue
		if absf(float(h[1])) < float(c["wt"]) + PIER_CLEAR + PIER_R \
				and (on.is_empty() or float(StreetProfile.surface(on, h[0], 0.0)[0]) < top):
			return false
	for u: Dictionary in under:
		var pts: PackedVector2Array = u["pts"]
		if u["kind"] == "water":
			if wet:
				continue
			if Geometry2D.is_point_in_polygon(p, pts):
				return false
			for i in pts.size():
				if p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[i], pts[(i + 1) % pts.size()])) < PIER_CLEAR + PIER_R:
					return false
		else:
			for i in pts.size() - 1:
				if p.distance_to(Geometry2D.get_closest_point_to_segment(p, pts[i], pts[i + 1])) < RAIL_BELOW + PIER_CLEAR + PIER_R:
					return false
	return true


## Across the deck, where a pier's columns stand (m from its middle).
static func columns(half: float) -> PackedFloat32Array:
	if half < 2.6:
		return PackedFloat32Array([0.0])
	var n := maxi(2, ceili((2.0 * half - 2.0) / 5.5) + 1)
	var out := PackedFloat32Array()
	for i in n:
		out.append(lerpf(-half + 1.2, half - 1.2, float(i) / float(n - 1)))
	return out


static func piers(net: StreetNet, d: Dictionary, near: PackedInt32Array, gr: StreetGround, under: Array, stats: Dictionary) -> Array:
	var out: Array = []
	var ln := float(d["L"])
	var want: Array = []    # [where, how far it may be moved either way]
	if ln >= PIER_MIN_M:
		var m := maxi(2, roundi(ln / PIER_STEP_M))
		for i in range(1, m):
			want.append([ln * float(i) / float(m), ln / float(m) * 0.45])
	var j := int(d.get("joint", -1))
	if j >= 0:   # two bridge ways meet end to end over nothing: held up near the join
		want.append([1.0 if j == 0 else ln - 1.0, minf(ln * 0.4, 12.0)])
	for q: Array in want:
		var got := false
		var steps := ceili(float(q[1]))
		for wet: bool in ([false, true] if ln > WET_SPAN_M else [false]):
			for k in steps * 2 + 1:
				var off := float((k + 1) / 2) * (1.0 if k % 2 == 1 else -1.0)
				var s := float(q[0]) + off
				if s < 0.8 or s > ln - 0.8:
					continue
				var x := _pier_at(net, d, near, gr, under, s, wet)
				if x.is_empty():
					continue
				got = true
				if wet or float(x["y"]) - float(x["low"]) > PIER_LOW:
					out.append(x)
				break
			if got:
				break
		if not got:
			stats["piers_skipped"] = int(stats.get("piers_skipped", 0)) + 1
	stats["piers"] = int(stats.get("piers", 0)) + out.size()
	return out


static func _pier_at(net: StreetNet, d: Dictionary, near: PackedInt32Array, gr: StreetGround, under: Array, s: float, wet := false) -> Dictionary:
	var a := _along(d, s)
	var y := float(a[2]) - float(d["depth"])
	var low := INF
	var cols := PackedVector2Array()
	for lat in columns(float(d["w"])):
		var p: Vector2 = a[0] + (a[1] as Vector2) * lat
		if not clear_at(net, near, under, p, y, wet):
			return {}
		low = minf(low, gr.under(p.x, p.y))
		cols.append(p)
	return {"s": s, "y": y, "low": low, "foot": low - FOOT_M, "cols": cols, "p": a[0], "n": a[1], "t": a[3]}


## [centre, across, height, tilt] at `s` along a deck.
static func _along(d: Dictionary, s: float) -> Array:
	var pts: PackedVector2Array = d["pts"]
	var f := clampf(s / float(d["ds"]), 0.0, pts.size() - 1.001)
	var i := int(f)
	f -= i
	return [pts[i].lerp(pts[i + 1], f), (d["n"][i] as Vector2).lerp(d["n"][i + 1], f).normalized(),
		lerpf(d["y"][i], d["y"][i + 1], f), lerpf(d["t"][i], d["t"][i + 1], f)]


# ---- what it is made of -----------------------------------------------------------

## Steel girders under a concrete slab, or concrete all through. The mapped material
## decides where there is one; else short spans on small roads, old bridges and
## footbridges are steel (estimate).
static func made_of(cls: String, span: float, tags: Dictionary, foot := false) -> String:
	var mat := str(tags.get("bridge:material", tags.get("material", ""))).to_lower()
	if mat in ["steel", "metal", "iron"]:
		return STEEL
	if mat in ["concrete", "reinforced_concrete", "prestressed_concrete", "stone", "masonry", "brick"]:
		return CONCRETE
	var how := str(tags.get("bridge:structure", "")).to_lower()
	if how in ["truss", "suspension", "cable-stayed", "simple-suspension", "bascule", "lift", "swing"]:
		return STEEL
	if foot:
		return STEEL
	var year := str(tags.get("start_date", "")).substr(0, 4).to_int()
	if year > 1700 and year < OLD_BEFORE:
		return STEEL
	if span <= SHORT_STEEL_M and not (cls in ["motorway", "trunk", "primary", "motorway_link", "trunk_link"]):
		return STEEL
	return CONCRETE


## A face's four bytes for deck.gdshader: its kind, the bridge's seed, how much runs
## down it from a joint, how near a bearing it is.
static func tint(kind: int, seed01: float, run := 0.0, rust := 0.0) -> Color:
	return Color(float(kind) / 255.0, seed01, clampf(run, 0.0, 1.0), clampf(rust, 0.0, 1.0))


static func _seed(d: Dictionary) -> float:
	var p: Vector2 = (d["pts"] as PackedVector2Array)[0]
	return fposmod(p.x * 0.0137 + p.y * 0.0071 + float(d["L"]) * 0.031, 1.0)


# ---- the mesh -------------------------------------------------------------------

## Triangles gathered for one surface: [vertices, normals, uv, colours]. `tint` is what
## the next faces are made of.
class Geo:
	var v: Array = []
	var n: Array = []
	var uv: Array = []
	var col: Array = []
	var tint := Color(0, 0, 0, 0)

	## a, b, c, d round a face; `out` = the way it faces. `cols` = a colour a corner.
	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, out: Vector3, cols: Array = []) -> void:
		var m := (b - a).cross(c - a)
		if m.length_squared() < 1e-12:
			m = (c - a).cross(d - a)
			if m.length_squared() < 1e-12:
				return
		m = m.normalized()
		var away := m.dot(out) >= 0.0    # it was given anticlockwise as seen from outside
		if not away:
			m = -m
		# Metres: on a wall, level along it and up (so boards lie level and water runs
		# down, whichever way the face was given); on a flat face, along its first edge
		# and across.
		var eu := (b - a).normalized()
		var ev := m.cross(eu)
		var org := a
		if absf(m.y) < 0.7:
			eu = Vector3.UP.cross(m).normalized()
			ev = Vector3.UP
			org = Vector3.ZERO
		var ua := Vector2((a - org).dot(eu), (a - org).dot(ev))
		var ub := Vector2((b - org).dot(eu), (b - org).dot(ev))
		var uc := Vector2((c - org).dot(eu), (c - org).dot(ev))
		var ud := Vector2((d - org).dot(eu), (d - org).dot(ev))
		var ca: Color = cols[0] if cols.size() == 4 else tint
		var cb: Color = cols[1] if cols.size() == 4 else tint
		var cc: Color = cols[2] if cols.size() == 4 else tint
		var cd: Color = cols[3] if cols.size() == 4 else tint
		if away:   # Godot's front face is clockwise
			v.append_array([a, c, b, a, d, c])
			uv.append_array([ua, uc, ub, ua, ud, uc])
			col.append_array([ca, cc, cb, ca, cd, cc])
		else:
			v.append_array([a, b, c, a, c, d])
			uv.append_array([ua, ub, uc, ua, uc, ud])
			col.append_array([ca, cb, cc, ca, cc, cd])
		n.append_array([m, m, m, m, m, m])

	## A box from `a` to `b`, `hw` either way along `side`, `hh` along `up`. `ca`, `cb` =
	## its colour at each end (else the tint).
	func beam(a: Vector3, b: Vector3, side: Vector3, up: Vector3, ends := false, ca: Variant = null, cb: Variant = null) -> void:
		var r := [side + up, side - up, -side - up, -side + up]
		var o := [side, -up, -side, up]
		var cols: Array = [] if ca == null else [ca, cb, cb, ca]
		for k in 4:
			quad(a + r[k], b + r[k], b + r[(k + 1) % 4], a + r[(k + 1) % 4], o[k], cols)
		if ends:
			var keep := tint
			if ca != null:
				tint = ca
			quad(a + r[0], a + r[1], a + r[2], a + r[3], a - b)
			if cb != null:
				tint = cb
			quad(b + r[0], b + r[1], b + r[2], b + r[3], b - a)
			tint = keep

	func arrays() -> Array:
		return [PackedVector3Array(v), PackedVector3Array(n), PackedVector2Array(uv), PackedColorArray(col)]


## Chain ends by where they are, for finding the road a bridge runs on into.
static func _end_key(p: Vector2) -> Vector2i:
	return Vector2i(roundi(p.x * 4.0), roundi(p.y * 4.0))


static func _chain_ends(net: StreetNet) -> Dictionary:
	var out := {}
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if c["dead"] or (c["bridge"] and c.has("dk")) or not c.has("hs"):
			continue
		var pts: PackedVector2Array = c["pts"]
		for en in 2:
			var k := _end_key(pts[0] if en == 0 else pts[pts.size() - 1])
			if not out.has(k):
				out[k] = []
			(out[k] as Array).append([ci, en])
	return out


## W-beams on the banks a bridge is reached by: [[line, out]] for each side of the road
## it runs on into, for as long as the bank beside it is BarrierBuilder.EMBANK_M high.
static func approach_rails(net: StreetNet, d: Dictionary, ends: Dictionary, gr: StreetGround) -> Array:
	var out: Array = []
	if int(d.get("ci", -1)) < 0:
		return out
	var pts: PackedVector2Array = d["pts"]
	for en in 2:
		if not bool((d.get("ab", [true, true]) as Array)[en]):
			continue
		var at := pts[0] if en == 0 else pts[pts.size() - 1]
		var away := (at - (pts[1] if en == 0 else pts[pts.size() - 2])).normalized()
		var best := -1
		var best_en := 0
		var best_dot := 0.7
		for e: Array in ends.get(_end_key(at), []):
			var cp: PackedVector2Array = net.chains[e[0]]["pts"]
			var dir := (cp[1] - cp[0]).normalized() if int(e[1]) == 0 else (cp[cp.size() - 2] - cp[cp.size() - 1]).normalized()
			if dir.dot(away) > best_dot:
				best_dot = dir.dot(away)
				best = int(e[0])
				best_en = int(e[1])
		if best < 0:
			continue
		var c: Dictionary = net.chains[best]
		var ln := float(c["L"])
		var wt := float(c["wt"])
		for sd: float in [1.0, -1.0]:
			var line := PackedVector3Array()
			var o := PackedVector3Array()
			var u := 0.0
			while u <= minf(ln, APPROACH_MAX_M):
				var s := u if best_en == 0 else ln - u
				var p := StreetNet.point_at(c, s)
				var n := StreetNet.normal_at(c, s) * sd
				var lat := (wt + 0.3) * sd
				var y := float(StreetProfile.surface(c, s, lat)[0])
				var q := p + n * (wt + 3.0)
				if not BarrierBuilder.bank_asks(y - gr.under(q.x, q.y)):
					break
				var foot_p := p + n * (wt + 0.3)
				line.append(Vector3(foot_p.x, y, foot_p.y))
				o.append(Vector3(n.x, 0.0, n.y))
				u += 3.0
			if line.size() >= 3:
				out.append([line, o])
	return out


static func _mesh(net: StreetNet, d: Dictionary, gr: StreetGround, fin: StreetGround, near: PackedInt32Array, ends: Dictionary) -> void:
	var g := Geo.new()
	var mt := Geo.new()       # barriers and joints: not drawn far off
	var sh := Geo.new()       # what casts the shadow: a plain box, set in from every face
	var solid := Geo.new()    # collision
	var pts: PackedVector2Array = d["pts"]
	var w := float(d["w"])
	var foot := bool(d.get("foot", false))
	var seed01 := _seed(d)
	var steel := str(d["made_of"]) == STEEL
	var rail := str(d["rail"])
	var edge := 0.12 if foot else DeckProfile.PARAPET_M
	var up_h := 0.12 if foot else (0.0 if rail == BarrierBuilder.CONCRETE else UPSTAND_H)
	var inner := w - edge
	var plate := minf(PLATE_M, float(d["depth"]) * 0.5)
	var depth := float(d["depth"])
	var bw := GIRDER_W if steel else BEAM_W
	var nb := maxi(2, roundi((2.0 * w - 1.4) / BEAM_STEP) + 1)
	var beams := PackedFloat32Array()
	for k in nb:
		beams.append(lerpf(-w + 0.25 + BEAM_W * 0.5 + (0.0 if foot else 0.35), w - 0.25 - BEAM_W * 0.5 - (0.0 if foot else 0.35), float(k) / float(nb - 1)))
	# A point of the section: `lat` across, `dy` up from the surface there.
	var at := func(i: int, lat: float, dy: float) -> Vector3:
		var p: Vector2 = pts[i] + (d["n"][i] as Vector2) * lat
		return Vector3(p.x, float(d["y"][i]) + float(d["t"][i]) * lat + dy, p.y)
	# How near each point is to something the deck rests on: rust gathers at the bearings.
	var ab: Array = d.get("ab", [true, true])
	var rests := PackedFloat32Array()
	if ab[0]:
		rests.append(0.0)
	if ab[1]:
		rests.append(float(d["L"]))
	for q: Dictionary in d["piers"]:
		rests.append(float(q["s"]))
	var sup := PackedFloat32Array()
	for i in pts.size():
		var best := 0.0
		for r in rests:
			best = maxf(best, 1.0 - absf(float(d["ds"]) * i - r) / BEARING_M)
		sup.append(best)
	var c_open := tint(K_OPEN, seed01)
	var beam_kind := K_GIRDER if steel else K_UNDER
	var up := Vector3.UP
	var sw := w - SHADE_INSET
	for i in pts.size() - 1:
		var j := i + 1
		var nn := Vector3((d["n"][i] as Vector2).x, 0.0, (d["n"][i] as Vector2).y)
		# Top: the ribbon covers a street's; under it only the collision is solid.
		solid.quad(at.call(i, -w, 0.0), at.call(j, -w, 0.0), at.call(j, w, 0.0), at.call(i, w, 0.0), up)
		if foot:
			g.tint = tint(K_FLOOR, seed01)
			g.quad(at.call(i, -inner, 0.0), at.call(j, -inner, 0.0), at.call(j, inner, 0.0), at.call(i, inner, 0.0), up)
		else:   # the slab under the street, seen where the street is narrower than the deck
			g.tint = c_open
			g.quad(at.call(i, -inner, -UNDER_STREET), at.call(j, -inner, -UNDER_STREET), at.call(j, inner, -UNDER_STREET), at.call(i, inner, -UNDER_STREET), up)
		var ru := [tint(K_UNDER, seed01, 0.0, sup[i] * 0.5), tint(K_UNDER, seed01, 0.0, sup[j] * 0.5)]
		g.quad(at.call(i, -w, -plate), at.call(j, -w, -plate), at.call(j, w, -plate), at.call(i, w, -plate), -up, [ru[0], ru[1], ru[1], ru[0]])
		solid.quad(at.call(i, -w, -depth), at.call(j, -w, -depth), at.call(j, w, -depth), at.call(i, w, -depth), -up)
		sh.quad(at.call(i, -sw, -SHADE_TOP), at.call(j, -sw, -SHADE_TOP), at.call(j, sw, -SHADE_TOP), at.call(i, sw, -SHADE_TOP), up)
		sh.quad(at.call(i, -sw, -depth), at.call(j, -sw, -depth), at.call(j, sw, -depth), at.call(i, sw, -depth), -up)
		g.tint = c_open
		for k in 2:
			var sd := 1.0 if k == 0 else -1.0
			var opened: bool = d["open"][k][i] == 1
			var top := 0.0 if opened else up_h
			var o := nn * sd
			g.quad(at.call(i, w * sd, top), at.call(j, w * sd, top), at.call(j, w * sd, -plate), at.call(i, w * sd, -plate), o)
			g.quad(at.call(i, inner * sd, top), at.call(j, inner * sd, top), at.call(j, w * sd, top), at.call(i, w * sd, top), up)
			solid.quad(at.call(i, w * sd, 0.0), at.call(j, w * sd, 0.0), at.call(j, w * sd, -depth), at.call(i, w * sd, -depth), o)
			sh.quad(at.call(i, sw * sd, -SHADE_TOP), at.call(j, sw * sd, -SHADE_TOP), at.call(j, sw * sd, -depth), at.call(i, sw * sd, -depth), o)
			if opened:
				continue
			solid.quad(at.call(i, inner * sd, RAIL_H), at.call(j, inner * sd, RAIL_H), at.call(j, inner * sd, 0.0), at.call(i, inner * sd, 0.0), -o)
			if top <= 0.0:
				continue
			g.quad(at.call(i, inner * sd, top), at.call(j, inner * sd, top), at.call(j, inner * sd, 0.0), at.call(i, inner * sd, 0.0), -o)
			# The upstand's cut ends where a rail stops for a ramp.
			if i > 0 and d["open"][k][i - 1] == 1:
				g.quad(at.call(i, inner * sd, top), at.call(i, w * sd, top), at.call(i, w * sd, 0.0), at.call(i, inner * sd, 0.0), at.call(i, 0.0, 0.0) - at.call(j, 0.0, 0.0))
			if i < pts.size() - 2 and d["open"][k][i + 1] == 1:
				g.quad(at.call(j, inner * sd, top), at.call(j, w * sd, top), at.call(j, w * sd, 0.0), at.call(j, inner * sd, 0.0), at.call(j, 0.0, 0.0) - at.call(i, 0.0, 0.0))
		var rb := [tint(beam_kind, seed01, 0.0, sup[i]), tint(beam_kind, seed01, 0.0, sup[j])]
		var cols := [rb[0], rb[1], rb[1], rb[0]]
		for b in beams:
			for sd: float in [1.0, -1.0]:
				var e := b + bw * 0.5 * sd
				g.quad(at.call(i, e, -plate), at.call(j, e, -plate), at.call(j, e, -depth), at.call(i, e, -depth), nn * sd, cols)
			g.quad(at.call(i, b - bw * 0.5, -depth), at.call(j, b - bw * 0.5, -depth), at.call(j, b + bw * 0.5, -depth), at.call(i, b + bw * 0.5, -depth), -up, cols)
	# What stands along its edges, wherever no other street joins it.
	for k in 2:
		var sd := 1.0 if k == 0 else -1.0
		for run: Array in BarrierBuilder.runs(d["open"][k]):
			var line := PackedVector3Array()
			var o := PackedVector3Array()
			for i in range(int(run[0]), int(run[1]) + 1):
				line.append(at.call(i, (inner + w) * 0.5 * sd, up_h))
				o.append(Vector3((d["n"][i] as Vector2).x, 0.0, (d["n"][i] as Vector2).y) * sd)
			BarrierBuilder.emit(mt, rail, line, o, seed01)
	for r: Array in approach_rails(net, d, ends, gr):
		BarrierBuilder.emit(mt, BarrierBuilder.WBEAM, r[0], r[1], seed01)
	# Its two ends.
	for en in 2:
		var i := 0 if en == 0 else pts.size() - 1
		var i2 := 1 if en == 0 else i - 1
		var o: Vector3 = at.call(i, 0.0, 0.0) - at.call(i2, 0.0, 0.0)
		g.tint = c_open
		g.quad(at.call(i, -w, 0.0), at.call(i, w, 0.0), at.call(i, w, -depth), at.call(i, -w, -depth), o)
		solid.quad(at.call(i, -w, 0.0), at.call(i, w, 0.0), at.call(i, w, -depth), at.call(i, -w, -depth), o)
		sh.quad(at.call(i, -sw, -SHADE_TOP), at.call(i, sw, -SHADE_TOP), at.call(i, sw, -depth), at.call(i, -sw, -depth), o)
		var landed := bool(ab[en])
		if not foot and (landed or int(d.get("joint", -1)) == en):
			# The gap the deck moves in, closed with steel and rubber: a dark band across the street.
			var back: Vector3 = -o.normalized() * JOINT_M
			mt.tint = tint(K_JOINT, seed01)
			mt.quad(at.call(i, -inner, JOINT_LIFT), at.call(i, inner, JOINT_LIFT), at.call(i, inner, JOINT_LIFT) + back, at.call(i, -inner, JOINT_LIFT) + back, up)
		if not landed:
			continue
		# A wall under the end, down into the bank it lands on.
		var low := INF
		for lat: float in [-w, 0.0, w]:
			var p: Vector2 = pts[i] + (d["n"][i] as Vector2) * lat
			low = minf(low, gr.under(p.x, p.y))
		low = minf(low, float(d["y"][i]) - depth) - 1.0
		var oh := Vector3(o.x, 0.0, o.z).normalized()
		var into := -oh * 0.4
		var top := float(d["y"][i]) - plate
		var mid: Vector3 = at.call(i, 0.0, 0.0) + into
		var nn := Vector3((d["n"][i] as Vector2).x, 0.0, (d["n"][i] as Vector2).y)
		var acr := nn * (w - 0.05)
		# Water from the joint above runs down its face.
		g.beam(Vector3(mid.x, top, mid.z), Vector3(mid.x, low, mid.z), acr, into, false, tint(K_SHELTER, seed01, 1.0, 0.6), tint(K_SHELTER, seed01, 0.0, 0.0))
		solid.beam(Vector3(mid.x, top, mid.z), Vector3(mid.x, low, mid.z), acr, into)
		sh.beam(Vector3(mid.x, top, mid.z), Vector3(mid.x, low, mid.z), acr * 0.97, into * 0.8, true)
		if foot:
			continue
		if float(d["y"][i]) - low > WING_MIN_M:
			_wings(g, at.call(i, 0.0, 0.0), oh, nn, w, low, c_open)
		if fin != null:
			_paving(g, net, near, fin, at.call(i, 0.0, 0.0), -oh, nn, w, float(d["y"][i]) - depth, tint(K_PAVING, seed01))
	for q: Dictionary in d["piers"]:
		var nn := Vector3((q["n"] as Vector2).x, float(q["t"]), (q["n"] as Vector2).y).normalized()
		var dir := Vector3(-nn.z, 0.0, nn.x).normalized()
		var c := Vector3((q["p"] as Vector2).x, float(q["y"]), (q["p"] as Vector2).y)
		var hw := maxf(w - 0.45, 0.7)
		# The cap beam its columns carry: the bearings sit on it.
		g.tint = tint(K_SHELTER, seed01, 0.0, 0.75)
		g.beam(c - nn * hw - Vector3(0, 0.35, 0), c + nn * hw - Vector3(0, 0.35, 0), dir * 0.55, Vector3(0, 0.35, 0), true)
		sh.beam(c - nn * (hw - 0.1) - Vector3(0, 0.35, 0), c + nn * (hw - 0.1) - Vector3(0, 0.35, 0), dir * 0.45, Vector3(0, 0.3, 0), true)
		for p: Vector2 in q["cols"]:
			var y0 := float(q["y"]) + float(q["t"]) * (p - (q["p"] as Vector2)).dot(q["n"]) - 0.5
			_column(g, p, y0, float(q["foot"]), tint(K_SHELTER, seed01, 0.35, 0.3), tint(K_SHELTER, seed01))
			solid.beam(Vector3(p.x, y0, p.y), Vector3(p.x, float(q["foot"]), p.y), nn * PIER_R, dir * PIER_R)
			sh.beam(Vector3(p.x, y0, p.y), Vector3(p.x, float(q["foot"]), p.y), nn * PIER_R * 0.75, dir * PIER_R * 0.75, true)
	var shade := sh.arrays()
	d["arrays"] = {"concrete": g.arrays(), "metal": mt.arrays(), "shadow": [shade[0], shade[1], PackedVector2Array()]}
	d["faces"] = PackedVector3Array(solid.v)


## The walls that hold the bank beside an end wall: flared out and stepping down with it.
static func _wings(g: Geo, at: Vector3, oh: Vector3, nn: Vector3, w: float, low: float, c: Color) -> void:
	g.tint = c
	for sd: float in [1.0, -1.0]:
		var dir := (oh * 0.8 + nn * sd * 0.6).normalized()
		var a := at + nn * (w - 0.2) * sd
		var b := a + dir * WING_M
		var ya := at.y + 0.1
		var yb := maxf(at.y - WING_M * 0.5, low + 0.3)
		var h := Vector3(-dir.z, 0.0, dir.x) * 0.18
		for s2: float in [1.0, -1.0]:
			g.quad(Vector3(a.x, ya, a.z) + h * s2, Vector3(b.x, yb, b.z) + h * s2, Vector3(b.x, low, b.z) + h * s2, Vector3(a.x, low, a.z) + h * s2, h * s2)
		g.quad(Vector3(a.x, ya, a.z) + h, Vector3(b.x, yb, b.z) + h, Vector3(b.x, yb, b.z) - h, Vector3(a.x, ya, a.z) - h, Vector3.UP)
		g.quad(Vector3(b.x, yb, b.z) + h, Vector3(b.x, yb, b.z) - h, Vector3(b.x, low, b.z) - h, Vector3(b.x, low, b.z) + h, dir)


## Slabs laid on the bank under an end, from the wall down toward the span, wherever the
## finished ground falls away there and no street runs.
static func _paving(g: Geo, net: StreetNet, near: PackedInt32Array, fin: StreetGround, at: Vector3, span: Vector3, nn: Vector3, w: float, under_y: float, c: Color) -> void:
	var rows: Array = []
	for t: float in PAVING_ROWS:
		var row: Array = []
		for lat: float in [-w, 0.0, w]:
			var p := at + span * t + nn * lat
			var free := true
			for ci in near:
				var ch: Dictionary = net.chains[ci]
				var h := StreetNet.nearest(ch, Vector2(p.x, p.z))
				if absf(float(h[1])) < float(ch["wt"]) + 0.8 and not (h[2] and Vector2(p.x, p.z).distance_to(StreetNet.point_at(ch, h[0])) > float(ch["wt"]) + 0.8):
					free = false
					break
			row.append(Vector3(p.x, fin.under(p.x, p.z) + 0.04, p.z) if free else Vector3.INF)
		rows.append(row)
	g.tint = c
	for r in rows.size() - 1:
		for k in 2:
			var q: Array = [rows[r][k], rows[r][k + 1], rows[r + 1][k + 1], rows[r + 1][k]]
			if q.has(Vector3.INF):
				continue
			var hi := maxf((q[0] as Vector3).y, (q[1] as Vector3).y)
			var lo := minf((q[2] as Vector3).y, (q[3] as Vector3).y)
			if hi > under_y - 0.1 or hi - lo < PAVING_FALL_M:
				continue
			g.quad(q[0], q[1], q[2], q[3], Vector3.UP)


static func _column(g: Geo, p: Vector2, y0: float, y1: float, top: Color, bottom: Color) -> void:
	for k in 10:
		var a := Vector2.from_angle(TAU * float(k) / 10.0) * PIER_R
		var b := Vector2.from_angle(TAU * float(k + 1) / 10.0) * PIER_R
		var m := a + b
		g.quad(Vector3(p.x + a.x, y0, p.y + a.y), Vector3(p.x + b.x, y0, p.y + b.y), Vector3(p.x + b.x, y1, p.y + b.y),
			Vector3(p.x + a.x, y1, p.y + a.y), Vector3(m.x, 0.0, m.y), [top, top, bottom, bottom])
