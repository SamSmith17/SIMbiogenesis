class_name HouseBarrierBuilder
extends RefCounted

## Draws a house's fences and retaining walls (HouseBarriers) into a HouseMesh,
## and their solids for the player. Pure; heights in the plan frame (0 = the
## house's lower floor, its ground = -fs). Everything goes through HouseMesh's
## box / bar / prism emitters, which wind their own faces.

const WOOD := "wood"
const TRIM := "trim"
const POST_W := 0.09
const SOIL := Color(0.33, 0.26, 0.19)
const CONCRETE := Color(0.66, 0.66, 0.64)
const STONE := Color(0.56, 0.54, 0.50)
const TIMBER := Color(0.36, 0.26, 0.17)
const BACKFILL := {"grass": Color(0.21, 0.31, 0.16), "gravel": Color(0.60, 0.58, 0.54),
	"soil": Color(0.36, 0.28, 0.20), "paving": Color(0.70, 0.69, 0.66)}
const MAX_PICKETS := 2400


static func emit(m: HouseMesh, doc: Dictionary, fs: float) -> void:
	for o: Dictionary in HouseBarriers.list(doc):
		m.c0 = Color(0, 0, 0, 0)
		m.c1 = Color(0, 0, 0, 0)
		if str(o.get("kind", "")) == "fence":
			_fence(m, o, fs)
		else:
			_wall(m, o, fs)


static func _xf(a: Vector3, b: Vector3) -> Transform3D:
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if d.length() < 1e-5:
		d = Vector3.RIGHT
	d = d.normalized()
	return Transform3D(Basis(d, Vector3.UP, d.cross(Vector3.UP)), (a + b) * 0.5)


static func _v3(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x, y, p.y)


# --- fences ---------------------------------------------------------------------------

static func _fence(m: HouseMesh, o: Dictionary, fs: float) -> void:
	var parts := HouseBarriers.fence_parts(o, fs)
	var h := float(parts["h"])
	var style := str(o.get("style", "picket"))
	var col := HouseBarriers.fence_color(o)
	var metal := style == "iron" or style == "wire"
	var surf := TRIM if metal or str(o.get("color", "")) == "white" else WOOD
	var pw := 0.05 if metal else POST_W
	var post_h := h + (0.12 if style == "picket" or style == "iron" else 0.04)
	for p: Dictionary in parts["posts"]:
		var q: Vector2 = p["p"]
		var y := float(p["y"])
		m.box(surf, Vector3(q.x, y + post_h * 0.5 - 0.02, q.y), Vector3(pw, post_h + 0.04, pw), col.darkened(0.08))
		if style == "picket" or style == "privacy":
			m.box(surf, Vector3(q.x, y + post_h + 0.015, q.y), Vector3(pw + 0.03, 0.03, pw + 0.03), col)
	var budget := [MAX_PICKETS]
	for s: Dictionary in parts["spans"]:
		_panel(m, surf, style, _v3(s["a"], float(s["ya"])), _v3(s["b"], float(s["yb"])), h, col, budget, false)
	for g: Dictionary in parts["gates"]:
		_gate(m, surf, style, _v3(g["a"], float(g["ya"])), _v3(g["b"], float(g["yb"])), h, col, budget)


## One run of fence between two posts (a, b = the ground at each), racked to the slope.
static func _panel(m: HouseMesh, surf: String, style: String, a: Vector3, b: Vector3, h: float, col: Color,
		budget: Array, framed: bool) -> void:
	var flat := Vector2(b.x - a.x, b.z - a.z).length()
	if flat < 0.05:
		return
	var up := Vector3.UP
	match style:
		"privacy":
			m.bar(surf, a + up * 0.25, b + up * 0.25, 0.04, 0.09, col.darkened(0.2))
			m.bar(surf, a + up * (h - 0.25), b + up * (h - 0.25), 0.04, 0.09, col.darkened(0.2))
			var n := clampi(ceili(flat / 0.145), 1, 60)
			for i in n:
				if int(budget[0]) <= 0:
					break
				budget[0] = int(budget[0]) - 1
				var c := a.lerp(b, (float(i) + 0.5) / float(n))
				var xf := _xf(a, b)
				xf.origin = c + up * (h * 0.5 + 0.03) + xf.basis.z * 0.03
				m.obox(surf, xf, Vector3(flat / float(n) - 0.006, h - 0.04, 0.02), col.darkened(0.06 if i % 2 == 0 else 0.0))
			m.bar(surf, a + up * (h + 0.02), b + up * (h + 0.02), 0.11, 0.035, col.darkened(0.12))
		"rail":
			for f: float in [0.3, 0.62, 0.94]:
				m.bar(surf, a + up * h * f, b + up * h * f, 0.035, 0.11, col)
		"wire":
			for k in 5:
				var f2 := 0.12 + 0.2 * float(k)
				m.bar(surf, a + up * h * f2, b + up * h * f2, 0.012, 0.012, col.lightened(0.15))
			var nv := clampi(ceili(flat / 0.6), 1, 8)
			for i in range(1, nv):
				var c2 := a.lerp(b, float(i) / float(nv))
				m.box(surf, c2 + up * (h * 0.52), Vector3(0.012, h * 0.84, 0.012), col.lightened(0.15))
		"iron":
			m.bar(surf, a + up * 0.14, b + up * 0.14, 0.03, 0.03, col)
			m.bar(surf, a + up * (h - 0.1), b + up * (h - 0.1), 0.03, 0.03, col)
			var nb := clampi(ceili(flat / 0.11), 1, 48)
			for i in range(1, nb):
				if int(budget[0]) <= 0:
					break
				budget[0] = int(budget[0]) - 1
				var c3 := a.lerp(b, float(i) / float(nb))
				m.box(surf, c3 + up * (h * 0.5 + 0.05), Vector3(0.016, h - 0.05, 0.016), col)
		_:
			m.bar(surf, a + up * 0.3, b + up * 0.3, 0.035, 0.07, col.darkened(0.08))
			m.bar(surf, a + up * (h - 0.28), b + up * (h - 0.28), 0.035, 0.07, col.darkened(0.08))
			var np := clampi(ceili(flat / 0.13), 1, 40)
			for i in np:
				if int(budget[0]) <= 0:
					break
				budget[0] = int(budget[0]) - 1
				var c4 := a.lerp(b, (float(i) + 0.5) / float(np))
				var xf2 := _xf(a, b)
				xf2.origin = c4 + up * (h * 0.5 + 0.04) + xf2.basis.z * 0.028
				m.obox(surf, xf2, Vector3(0.07, h - 0.08, 0.018), col)
	if framed:
		# a gate leaf: a frame round it and a brace from the low hinge corner
		m.bar(surf, a + up * 0.1, b + up * 0.1, 0.045, 0.07, col.darkened(0.15))
		m.bar(surf, a + up * (h - 0.05), b + up * (h - 0.05), 0.045, 0.07, col.darkened(0.15))
		m.bar(surf, a + up * 0.1, b + up * (h - 0.05), 0.04, 0.06, col.darkened(0.15))


static func _gate(m: HouseMesh, surf: String, style: String, a: Vector3, b: Vector3, h: float, col: Color,
		budget: Array) -> void:
	# the leaf hangs a little short of each post and off the ground
	var d := (b - a)
	var ln := Vector2(d.x, d.z).length()
	if ln < 0.2:
		return
	var a2 := a.lerp(b, 0.035 / ln * 1.5) + Vector3(0, 0.05, 0)
	var b2 := b.lerp(a, 0.035 / ln * 1.5) + Vector3(0, 0.05, 0)
	if ln > 2.2:
		# a double gate: two leaves meeting in the middle
		var mid := a2.lerp(b2, 0.5)
		_panel(m, surf, style, a2, mid - d.normalized() * 0.01, h - 0.05, col, budget, true)
		_panel(m, surf, style, b2, mid + d.normalized() * 0.01, h - 0.05, col, budget, true)
	else:
		_panel(m, surf, style, a2, b2, h - 0.05, col, budget, true)
	# hinges and a latch
	var dark := Color(0.08, 0.08, 0.09)
	for f: float in [0.25, 0.8]:
		m.box(TRIM, a2 + Vector3(0, h * f, 0), Vector3(0.05, 0.08, 0.05), dark)
	m.box(TRIM, b2 + Vector3(0, h * 0.6, 0), Vector3(0.05, 0.05, 0.07), dark)


# --- retaining walls --------------------------------------------------------------------

static func wall_color(o: Dictionary) -> Color:
	match str(o.get("material", "stone")):
		"concrete":
			return CONCRETE
		"wood":
			return TIMBER
	return STONE


static func _unit(sd: int) -> float:
	return float(absi(hash(sd)) % 1000) / 1000.0


static func _wall(m: HouseMesh, o: Dictionary, fs: float) -> void:
	var path := HouseBarriers.path_of(o)
	if path.size() < 2:
		return
	var low := HouseBarriers.wall_low(o, fs)
	var high := HouseBarriers.wall_high(o, fs)
	var top := high + float(o.get("cap_m", 0.15))
	var th := float(o.get("thick_m", 0.3))
	var bot := low - HouseBarriers.WALL_FOOT_M
	var sg := HouseBarriers.wall_side(o)
	var mat := str(o.get("material", "stone"))
	var col := wall_color(o)
	var sd := hash(str(o.get("id", "")))
	# the ground behind the wall: level with the high side, over the slope the
	# height grid cannot hide (HouseBarriers.STEP_BACK_M)
	var fill_poly := HouseBarriers.strip(HouseBarriers._coarse(path), sg * th * 0.45, sg * (th * 0.5 + HouseBarriers.backfill_w(o)))
	if fill_poly.size() >= 3 and absf(HouseGeo.area(fill_poly)) > 0.05:
		m.prism(WOOD, fill_poly, low - 0.3, high + 0.018, SOIL, false)
		m.fill(WOOD, HouseGeo.ccw(fill_poly), [], high + 0.03, true, BACKFILL.get(str(o.get("backfill", "grass")), BACKFILL["grass"]))
	var s_acc := 0.0
	for i in range(1, path.size()):
		var a := path[i - 1]
		var b := path[i]
		var ln := a.distance_to(b)
		if ln < 1e-4:
			continue
		var dir := (b - a) / ln
		# a little over at each end, so a bend has no gap on its outside
		var over := th * 0.5 if path.size() > 2 else 0.0
		var a3 := _v3(a - dir * (over if i > 1 else 0.0), 0.0)
		var b3 := _v3(b + dir * (over if i < path.size() - 1 else 0.0), 0.0)
		match mat:
			"concrete":
				var xf := _xf(a3, b3)
				xf.origin.y = (bot + top) * 0.5
				m.obox(TRIM, xf, Vector3(a3.distance_to(b3), top - bot, th), col)
				xf.origin.y = top + 0.03
				m.obox(TRIM, xf, Vector3(a3.distance_to(b3), 0.06, th + 0.06), col.lightened(0.06))
				# pour joints
				var j0 := ceili(s_acc / 2.4)
				var j1 := floori((s_acc + ln) / 2.4)
				for j in range(j0, j1 + 1):
					var sj := float(j) * 2.4 - s_acc
					if sj < 0.05 or sj > ln - 0.05:
						continue
					var c := _v3(a + dir * sj, (low + top) * 0.5)
					var jx := _xf(a3, b3)
					jx.origin = c
					m.obox(TRIM, jx, Vector3(0.02, top - low, th + 0.012), col.darkened(0.35))
			"wood":
				var course := 0.2
				var n := maxi(ceili((top - bot) / course), 1)
				var ch := (top - bot) / float(n)
				for k in n:
					var xf2 := _xf(a3, b3)
					xf2.origin.y = bot + (float(k) + 0.5) * ch
					var tone := col.darkened(0.12 * _unit(sd + k * 31 + i * 7)).lightened(0.05 * _unit(sd + k * 13))
					m.obox(WOOD, xf2, Vector3(a3.distance_to(b3) - 0.004, ch - 0.012, th), tone)
				# posts before the wall
				var p0 := ceili(s_acc / 1.8)
				var p1 := floori((s_acc + ln) / 1.8)
				for j in range(p0, p1 + 1):
					var sp := float(j) * 1.8 - s_acc
					if sp < 0.0 or sp > ln:
						continue
					var q := a + dir * sp - HouseBarriers.left_of(dir) * sg * (th * 0.5 + 0.06)
					m.box(WOOD, Vector3(q.x, (bot + top) * 0.5 + 0.03, q.y), Vector3(0.14, top - bot + 0.06, 0.14), col.darkened(0.2))
			_:
				var course2 := 0.26
				var n2 := maxi(ceili((top - bot) / course2), 1)
				var ch2 := (top - bot) / float(n2)
				var seg_len := a3.distance_to(b3)
				var dir3 := (b3 - a3).normalized()
				for k in n2:
					var s := 0.0
					var bi := 0
					while s < seg_len - 1e-3:
						var bl := 0.34 + 0.32 * _unit(sd + k * 131 + bi * 17 + i * 977)
						if k % 2 == 1 and bi == 0:
							bl *= 0.5
						bl = minf(bl, seg_len - s)
						if seg_len - s - bl < 0.12:
							bl = seg_len - s
						var c2 := a3 + dir3 * (s + bl * 0.5)
						var xf3 := _xf(a3, b3)
						xf3.origin = Vector3(c2.x, bot + (float(k) + 0.5) * ch2, c2.z)
						var r := _unit(sd + k * 53 + bi * 29 + i * 211)
						var tone2 := col.darkened(0.16 * r).lightened(0.08 * _unit(sd + bi * 7 + k))
						m.obox(TRIM, xf3, Vector3(bl - 0.012, ch2 - 0.012, th - 0.03 + 0.05 * r), tone2)
						s += bl
						bi += 1
				# mortar behind the joints, and cap stones
				var xf4 := _xf(a3, b3)
				xf4.origin.y = (bot + top) * 0.5
				m.obox(TRIM, xf4, Vector3(seg_len, top - bot - 0.01, th - 0.08), col.darkened(0.45))
				xf4.origin.y = top + 0.035
				m.obox(TRIM, xf4, Vector3(seg_len, 0.07, th + 0.08), col.lightened(0.05))
		s_acc += ln


# --- the walk-in collision ----------------------------------------------------------------

## Fences as thin walls with their gates left open (a gate is where you walk
## through), retaining walls as solid, and the backfill strip as ground.
static func collision(m: HouseMesh, doc: Dictionary, fs: float) -> void:
	for o: Dictionary in HouseBarriers.list(doc):
		if str(o.get("kind", "")) == "fence":
			var parts := HouseBarriers.fence_parts(o, fs)
			var h := float(parts["h"])
			for s: Dictionary in parts["spans"]:
				var a := _v3(s["a"], float(s["ya"]))
				var b := _v3(s["b"], float(s["yb"]))
				var xf := _xf(a, b)
				var y0 := minf(a.y, b.y) - 0.3
				var y1 := maxf(a.y, b.y) + h
				xf.origin.y = (y0 + y1) * 0.5
				m.obox("col", xf, Vector3(Vector2(b.x - a.x, b.z - a.z).length(), y1 - y0, 0.08), Color.WHITE)
			continue
		var path := HouseBarriers.path_of(o)
		if path.size() < 2:
			continue
		var low := HouseBarriers.wall_low(o, fs)
		var high := HouseBarriers.wall_high(o, fs)
		var top := high + float(o.get("cap_m", 0.15))
		var th := float(o.get("thick_m", 0.3))
		var sg := HouseBarriers.wall_side(o)
		for i in range(1, path.size()):
			var a2 := _v3(path[i - 1], 0.0)
			var b2 := _v3(path[i], 0.0)
			var xf2 := _xf(a2, b2)
			xf2.origin.y = (low - 0.4 + top) * 0.5
			m.obox("col", xf2, Vector3(a2.distance_to(b2) + th * 0.5, top - low + 0.4, th), Color.WHITE)
		var fill_poly := HouseGeo.ccw(HouseBarriers.strip(HouseBarriers._coarse(path), sg * th * 0.45, sg * (th * 0.5 + HouseBarriers.backfill_w(o))))
		if fill_poly.size() >= 3 and absf(HouseGeo.area(fill_poly)) > 0.05:
			HouseInteriorBuilder.slab(m, fill_poly, [], high - 0.25, high + 0.03)
