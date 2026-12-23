class_name StreetRibbon
extends RefCounted

## The drawn streets (F-058 phase 3a), pure and worker-safe: per chain a strip of
## quads between stations (bends and changes of grade only), kerbs and sidewalks
## where StreetRules says, a soft edge elsewhere, junction plates on their planes
## with a short skirt, all gathered into one mesh per 400 m block. Also the strip
## and plate list (`quads`, `polys`) StreetGrader grades the ground to.
## Phase 3b: every corner carries what the street shader paints from (StreetLook:
## UV = metres along and across, UV2 = half width and the nearest mark's place,
## COLOR = four bytes of flags, the same on every corner of a stretch).

const BLOCK_M := 400.0
## How far a junction plate's skirt and a soft edge drop (m).
const PLATE_SKIRT := 0.35
## How far a plate's skirt's normal leans out from straight up.
const SKIRT_LEAN := 0.5
const SOFT_EDGE_W := 0.45
const SOFT_EDGE_DROP := 0.16
## A run between stations may bend this little in height (m) or tilt (rise per m).
const STATION_TOL_H := 0.01
const STATION_TOL_T := 0.002
## The plain (phase 3a) colours; the shader's `street_plain` switch draws them.
const ASPHALT := Color(0.27, 0.27, 0.28)
const CONCRETE := Color(0.56, 0.55, 0.53)
const DIRT := Color(0.43, 0.37, 0.29)
## A bridge stays drawn on the ground where the ground under it stays this close.
const BRIDGE_FLAT_M := 1.2

## [a, b, ra, rb, ha, hb, wt, poly_a_end, poly_b_end, ta, tb, chain, s, surface, paint, paved half width]
var quads: Array = []
## [poly, plane]
var polys: Array = []
## {Vector2i block: arrays}
var blocks := {}
var stats := {}


## `marks` = StreetLook.marks_for's stop lines and crossings ({chain: [[s, bits]]}).
static func build(net: StreetNet, marks: Dictionary = {}) -> StreetRibbon:
	var r := StreetRibbon.new()
	r._build(net, marks)
	return r


func _build(net: StreetNet, marks: Dictionary) -> void:
	var t0 := Time.get_ticks_usec()
	var bl := {}
	var street_m := 0.0
	var moved := 0.0
	var worst := 0.0
	var tris := 0
	for ci in net.chains.size():
		var c: Dictionary = net.chains[ci]
		if c["dead"]:
			continue
		if c["bridge"] and not c.has("hs"):
			if c.has("dk"):
				tris += _on_deck(net, bl, c)
			else:
				stats["bridge_left_m"] = float(stats.get("bridge_left_m", 0.0)) + float(c["L"])
			continue
		if not c.has("hs"):
			continue
		var hs: PackedFloat32Array = c["hs"]
		var gs: PackedFloat32Array = c["gs"]
		for i in hs.size():
			street_m += float(c["ds"])
			worst = maxf(worst, absf(hs[i] - gs[i]))
			if absf(hs[i] - gs[i]) > 2.0:
				moved += float(c["ds"])
		var cm: Array = marks.get(ci, [])
		var look := chain_look(net, c)
		c["fwd"] = look["fwd"]
		var st := stations(c)
		var cuts := StreetLook.mark_cuts(cm)
		for i in st.size() - 1:
			var a: Array = st[i]
			var b: Array = st[i + 1]
			quads.append([a[0], b[0], a[1], b[1], a[2], b[2], c["wt"], i == 0 and c["poly_a"],
				i == st.size() - 2 and c["poly_b"], a[3], b[3], ci, a[4],
				int(look["surface"]), int(look["paint"]), float(c["w"])])
			var mid: Vector2 = (a[0] + b[0]) * 0.5
			# The strip is cut where the nearest mark changes. A cut lies on the same
			# surface as the uncut strip, so the graded ground does not know of it.
			var subs: Array = [a]
			for s in cuts:
				if s > float(a[4]) + 0.3 and s < float(b[4]) - 0.3:
					subs.append(between(a, b, s))
			subs.append(b)
			for j in subs.size() - 1:
				var sa: Array = subs[j]
				var sb: Array = subs[j + 1]
				var mk: Array = StreetLook.mark_near(cm, (float(sa[4]) + float(sb[4])) * 0.5)
				tris += _strip(_block(bl, mid), sa, sb, c, look, mk)
	for cl: Dictionary in net.clusters:
		if not cl.has("plane"):
			continue
		var poly: PackedVector2Array = cl["poly"]
		var b := _block(bl, cl["c"])
		var pl: Array = cl["plane"]
		var nn := Vector3(-float(pl[1]), 1.0, -float(pl[2])).normalized()
		var tri: PackedInt32Array = cl["tri"]
		# A plate is made of what its arms are made of; its skirt is the same stuff falling away.
		var psurf := plate_surface(net, cl)
		var plate := StreetLook.pack_flags(StreetLook.PART_PLATE, psurf, 0, 0, 0, 0)
		var skirt := StreetLook.pack_flags(StreetLook.PART_SOFT, psurf, 0, 0, 0, 0)
		for k in range(0, tri.size(), 3):
			var v: Array = []
			for q in 3:
				var p := poly[tri[k + q]]
				v.append(Vector3(p.x, StreetProfile.plane_h(pl, p), p.y))
			_tri(b, v[0], v[1], v[2], nn, plate, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
			tris += 1
		for k in poly.size():
			var p := poly[k]
			var q := poly[(k + 1) % poly.size()]
			var a3 := Vector3(p.x, StreetProfile.plane_h(pl, p), p.y)
			var b3 := Vector3(q.x, StreetProfile.plane_h(pl, q), q.y)
			var o := (q - p).orthogonal()
			# Lit like the ground it falls into: as a wall it was a dark band from low down.
			var out := (Vector3(o.x, 0, o.y).normalized() * SKIRT_LEAN + Vector3.UP).normalized()
			_quad(b, a3, b3, b3 - Vector3(0, PLATE_SKIRT, 0), a3 - Vector3(0, PLATE_SKIRT, 0), out, skirt,
				Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO)
			tris += 2
		polys.append([poly, pl])
	for key: Vector2i in bl:
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = PackedVector3Array(bl[key][0])
		arr[Mesh.ARRAY_NORMAL] = PackedVector3Array(bl[key][1])
		arr[Mesh.ARRAY_COLOR] = PackedColorArray(bl[key][2])
		arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array(bl[key][3])
		arr[Mesh.ARRAY_TEX_UV2] = PackedVector2Array(bl[key][4])
		blocks[key] = arr
	stats["mesh_ms"] = StreetNet._ms(t0)
	stats["street_m"] = street_m
	stats["moved_over_2m_pct"] = 100.0 * moved / maxf(street_m, 1.0)
	stats["worst_move_m"] = worst
	stats["tris"] = tris
	stats["quads"] = quads.size()


## The street carried on across its bridge: drawn, but never in `quads`, so the ground
## below is not graded to it.
func _on_deck(net: StreetNet, bl: Dictionary, c: Dictionary) -> int:
	var v := c.duplicate()
	v.merge(c["dk"], true)
	v["on_deck"] = true
	var look := chain_look(net, v)
	look["paint"] = StreetLook.deck_paint(int(look["paint"]), int(look["surface"]), float(v["w"]))
	v["fwd"] = look["fwd"]
	var st := stations(v)
	var n := 0
	for i in st.size() - 1:
		n += _strip(_block(bl, ((st[i][0] as Vector2) + st[i + 1][0]) * 0.5), st[i], st[i + 1], v, look, StreetLook.mark_near([], 0.0))
	stats["deck_ribbon_m"] = float(stats.get("deck_ribbon_m", 0.0)) + float(c["L"])
	return n


static func _block(bl: Dictionary, p: Vector2) -> Array:
	var key := Vector2i(floori(p.x / BLOCK_M), floori(p.y / BLOCK_M))
	if not bl.has(key):
		bl[key] = [[], [], [], [], []]   # plain Arrays: a packed array kept in an Array is copied on every append
	return bl[key]


## What a junction's plate is made of (StreetLook.plate_surface over its arms).
static func plate_surface(net: StreetNet, cl: Dictionary) -> int:
	var arms: Array = []
	for a: Array in cl.get("arms", []):
		var ci := int(a[0])
		if ci < 0 or ci >= net.chains.size():
			continue
		var c: Dictionary = net.chains[ci]
		if bool(c.get("dead", false)):
			continue
		arms.append([StreetLook.surface_code(c.get("tags", {}), str(c.get("cls", "")), bool(c.get("dirt", false))),
			float(c.get("w", 2.0))])
	return StreetLook.plate_surface(arms)


## What the shader needs to know of a chain: {surface, oneway, lanes, paint, fwd}.
## `fwd` = the chain's points run the way the mapped way's do (its left is the way's left).
static func chain_look(net: StreetNet, c: Dictionary) -> Dictionary:
	var tags: Dictionary = c.get("tags", {})
	var cls := str(c.get("cls", ""))
	var surf := StreetLook.surface_code(tags, cls, bool(c.get("dirt", false)))
	var ow := StreetLook.oneway_of(net, c)
	var lanes := StreetLook.lanes_of(tags, cls, ow)
	return {"surface": surf, "oneway": ow, "lanes": lanes, "fwd": StreetLook.runs_with_way(net, c),
		"paint": StreetLook.paint_code(cls, surf, ow, lanes, float(c["w"]))}


## [[centre, across vector (mitred, per metre; to the LEFT of the points' direction), height, tilt, s]]:
## bends and grade changes only.
static func stations(c: Dictionary) -> Array:
	var hs: PackedFloat32Array = c["hs"]
	var ts: PackedFloat32Array = c["ts"]
	var ds := float(c["ds"])
	var s0 := float(c["s0"])
	var s1 := s0 + ds * (hs.size() - 1)
	var at := PackedFloat32Array([s0])
	var i := 0
	while i < hs.size() - 1:   # the longest straight step within the tolerance, at most 4 samples
		var j := i + 1
		while j < hs.size() - 1 and (j - i) < 4:
			var good := true
			for k in range(i + 1, j + 1):
				var f := float(k - i) / float(j + 1 - i)
				if absf(lerpf(hs[i], hs[j + 1], f) - hs[k]) > STATION_TOL_H \
						or absf(lerpf(ts[i], ts[j + 1], f) - ts[k]) > STATION_TOL_T:
					good = false
					break
			if not good:
				break
			j += 1
		at.append(s0 + ds * j)
		i = j
	var cum: PackedFloat32Array = c["cum"]
	for k in range(1, cum.size() - 1):
		if cum[k] > s0 + 0.3 and cum[k] < s1 - 0.3:
			at.append(cum[k])
	at.sort()
	var pts: PackedVector2Array = c["pts"]
	var out: Array = []
	var prev := -INF
	for s in at:
		if s - prev < 0.05 and s < s1 - 0.01:
			continue
		prev = s
		var k := cum.bsearch(s - 0.02)
		var nn := StreetNet.normal_at(c, s)
		if k > 0 and k < cum.size() - 1 and absf(cum[k] - s) < 0.03:
			var n0 := (pts[k] - pts[k - 1]).normalized().orthogonal()
			var n1 := (pts[k + 1] - pts[k]).normalized().orthogonal()
			var m := (n0 + n1).normalized()
			nn = m / maxf(m.dot(n1), 0.5)
		var h := StreetProfile.surface(c, s, 0.0)
		out.append([StreetNet.point_at(c, s), nn, h[0], h[1], s])
	return out


## The cross-section, from the points' right to their left: [lateral, lift, part]
## (the part of the piece that ENDS at this point, a StreetLook.PART_ value).
## + lateral is the LEFT of the way the chain's points run; the mapped way's own
## left is that side only when the chain runs with the way (`fwd`).
static func cross_section(c: Dictionary) -> Array:
	var w := float(c["w"])
	var wt := float(c["wt"])
	var kh := StreetRules.KERB_H
	var fwd := bool(c.get("fwd", true))
	var kerb_neg := bool(c.get("kerb_r" if fwd else "kerb_l", false))
	var kerb_pos := bool(c.get("kerb_l" if fwd else "kerb_r", false))
	var road := StreetLook.PART_ROAD
	var walk := StreetLook.PART_WALK
	var neg: Array
	var pos: Array
	if kerb_neg:
		neg = [[-wt, -PLATE_SKIRT, walk], [-wt, kh - 0.01, StreetLook.PART_SKIRT], [-w - 0.15, kh, walk],
			[-w, kh - 0.02, walk], [-w, 0.0, walk]]
	else:
		neg = [[-w - SOFT_EDGE_W, -SOFT_EDGE_DROP, road], [-w, 0.0, StreetLook.PART_SOFT]]
	if kerb_pos:
		pos = [[w, 0.0, road], [w, kh - 0.02, walk], [w + 0.15, kh, walk], [wt, kh - 0.01, walk],
			[wt, -PLATE_SKIRT, StreetLook.PART_SKIRT]]
	else:
		pos = [[w, 0.0, road], [w + SOFT_EDGE_W, -SOFT_EDGE_DROP, StreetLook.PART_SOFT]]
	if bool(c.get("on_deck", false)):   # the bridge's own edge takes over from here
		neg = neg.slice(1)
		pos = pos.slice(0, -1)
	return neg + [[0.0, 0.0, road]] + pos


static func _strip(bl: Array, a: Array, b: Array, c: Dictionary, look: Dictionary, mark: Array) -> int:
	var prof := cross_section(c)
	var nt := 0
	var w := float(c["w"])
	var u2 := Vector2(w, float(mark[0]))
	for k in prof.size() - 1:
		var l0: Array = prof[k]
		var l1: Array = prof[k + 1]
		var a0 := at(a, l0)
		var a1 := at(a, l1)
		var b0 := at(b, l0)
		var b1 := at(b, l1)
		var n := (b0 - a0).cross(a1 - a0)
		if n.length_squared() < 1e-10:
			continue
		var part := int(l1[2])
		var col := StreetLook.pack_flags(part, int(look["surface"]), int(look["paint"]) if part == StreetLook.PART_ROAD else 0,
			int(look["lanes"]), int(look["oneway"]), int(mark[1]) if part == StreetLook.PART_ROAD else 0)
		_quad(bl, a0, b0, b1, a1, n.normalized(), col, Vector2(float(a[4]), float(l0[0])), Vector2(float(b[4]), float(l0[0])),
			Vector2(float(b[4]), float(l1[0])), Vector2(float(a[4]), float(l1[0])), u2)
		nt += 2
	return nt


## The station at `s` on the straight strip between stations a and b.
static func between(a: Array, b: Array, s: float) -> Array:
	var t := clampf((s - float(a[4])) / maxf(float(b[4]) - float(a[4]), 1e-4), 0.0, 1.0)
	return [(a[0] as Vector2).lerp(b[0], t), (a[1] as Vector2).lerp(b[1], t), lerpf(float(a[2]), float(b[2]), t),
		lerpf(float(a[3]), float(b[3]), t), s]


static func at(s: Array, l: Array) -> Vector3:
	var p: Vector2 = s[0] + (s[1] as Vector2) * float(l[0])
	return Vector3(p.x, float(s[2]) + float(s[3]) * float(l[0]) + float(l[1]), p.y)


static func _quad(bl: Array, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color,
		ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2, u2: Vector2) -> void:
	_tri(bl, a, b, c, n, col, ua, ub, uc, u2)
	_tri(bl, a, c, d, n, col, ua, uc, ud, u2)


## Clockwise seen from the normal's side, as Godot wants it.
static func _tri(bl: Array, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color,
		ua: Vector2, ub: Vector2, uc: Vector2, u2: Vector2) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		(bl[0] as Array).append_array([a, c, b])
		(bl[3] as Array).append_array([ua, uc, ub])
	else:
		(bl[0] as Array).append_array([a, b, c])
		(bl[3] as Array).append_array([ua, ub, uc])
	(bl[1] as Array).append_array([n, n, n])
	(bl[2] as Array).append_array([col, col, col])
	(bl[4] as Array).append_array([u2, u2, u2])
