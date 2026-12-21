class_name RuinGround
extends RefCounted

## Ruins and reclamation (F-045 Phase 4a): the ground mask. Where the street's
## roads and the ground round its houses are, and which condition record rules
## there, as two small textures the terrain shader reads (ruin_ground.gdshaderinc):
##
##   tex   RGBA8, px x px, rows from the rect's north-west corner (min z first):
##           R  paved   0..255  anti-aliased coverage of the roads
##           G  apron   0..255  1 inside a footprint, fading to 0 over APRON_M outside
##           B  id      0 = the world's own condition, else a column of the table
##           A  255
##   table RGBAF 256 x 2: row 0 column i = the same four CUSTOM1 floats RuinModel.pack
##         gives a building (the region or house record of everything with id i);
##         row 1 is spare.
##
## Pure and thread-safe: it takes plain data only (no node, no autoload) and runs
## on a WorkerThreadPool task. The years themselves are never in it, they are
## the shader's globals, so a slider needs no rebuild.

const TABLE_W := 256
const APRON_M := 4.0
## Nested outlines grown from a footprint, outermost first: [metres, value 0..1].
const APRON_RINGS := [[4.0, 0.12], [3.0, 0.3], [2.0, 0.5], [1.0, 0.75]]
const SUB := 4
const TEXEL_M_MIN := 2.0
const MAX_PX_LOW := 1024
const MAX_PX := 2048
const MIN_PX := 64


## The mask's size in texels for a graphics quality tier and a square's side.
static func px_for(side_m: float, tier: int) -> int:
	var cap := MAX_PX_LOW if tier <= 0 else MAX_PX
	var want := ceili(side_m / TEXEL_M_MIN)
	return clampi(want, MIN_PX, cap)


## roads: [{points: PackedVector2Array, half_width_m}], buildings: [{points}],
## regions: [{poly, rec}] in paint order, bldg_recs: {tag: rec}.
## `rect_min` = the north-west (min x, min z) corner, `size_m` the side.
## Returns {px, rect_min, size_m, tex: PackedByteArray, table: PackedFloat32Array,
## rows: int (table columns used), segments, houses}.
static func build(roads: Array, buildings: Array, regions: Array, bldg_recs: Dictionary,
		rect_min: Vector2, size_m: float, px: int) -> Dictionary:
	var tex := PackedByteArray()
	tex.resize(px * px * 4)
	tex.fill(0)
	for i in px * px:
		tex[i * 4 + 3] = 255
	var k := float(px) / size_m
	var colors := {}   # Color -> row
	var table := PackedFloat32Array()
	table.resize(TABLE_W * 2 * 4)
	table.fill(0.0)
	var rows := 1
	# Regions give the ground its record, newest over oldest.
	var boxes: Array = []
	for r: Dictionary in regions:
		boxes.append(_box(r["poly"]))
	for i in regions.size():
		var rec: Dictionary = regions[i]["rec"]
		var col := RuinModel.pack(rec)
		var id := _row_of(col, colors, table, rows)
		rows = maxi(rows, id + 1)
		var tpoly := _to_texel(regions[i]["poly"], rect_min, k)
		_fill_ids(tex, px, tpoly, id)
	# Roads: every segment as a quad, clipped to the square first.
	var segs := 0
	var rect := Rect2(rect_min, Vector2(size_m, size_m))
	for road: Dictionary in roads:
		var pts: PackedVector2Array = road.get("points", PackedVector2Array())
		if pts.size() < 2:
			continue
		var hw := float(road.get("half_width_m", 4.0))
		if not rect.grow(hw).intersects(_box(pts)):
			continue
		for j in pts.size() - 1:
			var a := pts[j]
			var b := pts[j + 1]
			if not _seg_hits(rect.grow(hw), a, b):
				continue
			var d := b - a
			var seg_len := d.length()
			if seg_len < 0.01:
				continue
			var n := Vector2(-d.y, d.x) / seg_len * hw
			var quad := PackedVector2Array([a + n, b + n, b - n, a - n])
			_fill_aa(tex, px, 0, _to_texel(quad, rect_min, k), 255)
			segs += 1
	# Houses: their inside and a ring of rubble ground round them.
	var houses := 0
	for h: Dictionary in buildings:
		var poly: PackedVector2Array = h.get("points", PackedVector2Array())
		if poly.size() < 3 or not rect.grow(APRON_M).intersects(_box(poly)):
			continue
		houses += 1
		var rings: Array = []
		for ring: Array in APRON_RINGS:
			var grown := Geometry2D.offset_polygon(poly, float(ring[0]), Geometry2D.JOIN_ROUND)
			rings.append([grown, int(float(ring[1]) * 255.0)])
		for ring: Array in rings:
			for g: PackedVector2Array in ring[0]:
				if Geometry2D.is_polygon_clockwise(g):
					continue
				_fill_aa(tex, px, 1, _to_texel(g, rect_min, k), int(ring[1]))
		_fill_aa(tex, px, 1, _to_texel(poly, rect_min, k), 255)
		# The house's own record, over the region it stands in.
		var c := BuildingBuilder.poly_centroid(poly)
		var tag := BuildingBuilder.tag_at(c)
		if bldg_recs.has(tag) or not regions.is_empty():
			var region := _region_at(regions, boxes, c)
			var own := RuinModel.merge_own(region, bldg_recs.get(tag, {}))
			if not RuinModel.is_blank(own):
				var id := _row_of(RuinModel.pack(own), colors, table, rows)
				rows = maxi(rows, id + 1)
				var outer: Array = Geometry2D.offset_polygon(poly, APRON_M, Geometry2D.JOIN_ROUND)
				for g: PackedVector2Array in outer:
					if not Geometry2D.is_polygon_clockwise(g):
						_fill_ids(tex, px, _to_texel(g, rect_min, k), id)
	return {"px": px, "rect_min": rect_min, "size_m": size_m, "tex": tex, "table": table,
		"rows": rows, "segments": segs, "houses": houses}


## What a built mask says at a world point: {paved, apron, id, own: Color}.
static func sample(res: Dictionary, at: Vector2) -> Dictionary:
	var px: int = res["px"]
	var k := float(px) / float(res["size_m"])
	var p: Vector2 = (at - (res["rect_min"] as Vector2)) * k
	var x := clampi(floori(p.x), 0, px - 1)
	var y := clampi(floori(p.y), 0, px - 1)
	var o := (y * px + x) * 4
	var tex: PackedByteArray = res["tex"]
	var id := int(tex[o + 2])
	var t: PackedFloat32Array = res["table"]
	return {"paved": float(tex[o]) / 255.0, "apron": float(tex[o + 1]) / 255.0, "id": id,
		"own": Color(t[id * 4], t[id * 4 + 1], t[id * 4 + 2], t[id * 4 + 3])}


# ------------------------------------------------------------- helpers ----

static func _row_of(col: Color, colors: Dictionary, table: PackedFloat32Array, rows: int) -> int:
	if col == Color(0.0, 0.0, 0.0, 0.0):
		return 0
	if colors.has(col):
		return colors[col]
	var id := rows
	if id >= TABLE_W:
		return 0   # more distinct records than columns: the world's own look
	colors[col] = id
	table[id * 4] = col.r
	table[id * 4 + 1] = col.g
	table[id * 4 + 2] = col.b
	table[id * 4 + 3] = col.a
	return id


static func _region_at(regions: Array, boxes: Array, p: Vector2) -> Dictionary:
	for i in range(regions.size() - 1, -1, -1):
		if (boxes[i] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, regions[i]["poly"]):
			return regions[i]["rec"]
	return {}


static func _box(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r.grow(0.001)


## Liang-Barsky: does the segment touch the box?
static func _seg_hits(box: Rect2, a: Vector2, b: Vector2) -> bool:
	var t0 := 0.0
	var t1 := 1.0
	var d := b - a
	var p := [-d.x, d.x, -d.y, d.y]
	var q := [a.x - box.position.x, box.end.x - a.x, a.y - box.position.y, box.end.y - a.y]
	for i in 4:
		if is_zero_approx(p[i]):
			if q[i] < 0.0:
				return false
		else:
			var t: float = q[i] / p[i]
			if p[i] < 0.0:
				if t > t1:
					return false
				t0 = maxf(t0, t)
			else:
				if t < t0:
					return false
				t1 = minf(t1, t)
	return true


static func _to_texel(poly: PackedVector2Array, rect_min: Vector2, k: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = (poly[i] - rect_min) * k
	return out


## Even-odd fill with exact horizontal and SUB vertical samples; the texel gets
## the larger of what it had and value x coverage.
static func _fill_aa(tex: PackedByteArray, px: int, ch: int, poly: PackedVector2Array, value: int) -> void:
	var n := poly.size()
	if n < 3:
		return
	var ymin := poly[0].y
	var ymax := poly[0].y
	var xmin := poly[0].x
	var xmax := poly[0].x
	for p in poly:
		ymin = minf(ymin, p.y)
		ymax = maxf(ymax, p.y)
		xmin = minf(xmin, p.x)
		xmax = maxf(xmax, p.x)
	var row0 := maxi(0, floori(ymin))
	var row1 := mini(px - 1, floori(ymax))
	var c0 := maxi(0, floori(xmin))
	var c1 := mini(px - 1, floori(xmax))
	if row1 < row0 or c1 < c0:
		return
	var nrows := row1 - row0 + 1
	var w := c1 - c0 + 1
	var subs := nrows * SUB
	var lists: Array = []
	lists.resize(subs)
	for i in subs:
		lists[i] = []
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		if a.y == b.y:
			continue
		var lo := a if a.y < b.y else b
		var hi := b if a.y < b.y else a
		var k0 := maxi(0, ceili((lo.y - float(row0)) * SUB - 0.5))
		var k1 := mini(subs - 1, ceili((hi.y - float(row0)) * SUB - 0.5) - 1)
		var slope := (hi.x - lo.x) / (hi.y - lo.y)
		for k in range(k0, k1 + 1):
			var yc := float(row0) + (float(k) + 0.5) / SUB
			(lists[k] as Array).append(lo.x + (yc - lo.y) * slope)
	var cover := PackedFloat32Array()
	cover.resize(nrows * w)
	cover.fill(0.0)
	var inv := 1.0 / SUB
	for k in subs:
		var xs: Array = lists[k]
		if xs.size() < 2:
			continue
		xs.sort()
		var row := floori(float(k) / SUB) * w
		for j in range(0, xs.size() - 1, 2):
			var x0 := clampf(float(xs[j]), float(c0), float(c1 + 1))
			var x1 := clampf(float(xs[j + 1]), float(c0), float(c1 + 1))
			if x1 <= x0:
				continue
			var ca := floori(x0)
			var cb := mini(floori(x1), c1)
			for c in range(ca, cb + 1):
				var o := minf(x1, float(c + 1)) - maxf(x0, float(c))
				if o > 0.0:
					cover[row + c - c0] += o * inv
	for r in nrows:
		for c in w:
			var cv := cover[r * w + c]
			if cv <= 0.002:
				continue
			var v := int(roundf(minf(cv, 1.0) * float(value)))
			var idx := ((row0 + r) * px + c0 + c) * 4 + ch
			if v > tex[idx]:
				tex[idx] = v


## Even-odd fill of whole texels whose centre is inside; writes `id` to B.
static func _fill_ids(tex: PackedByteArray, px: int, poly: PackedVector2Array, id: int) -> void:
	var n := poly.size()
	if n < 3:
		return
	var ymin := poly[0].y
	var ymax := poly[0].y
	for p in poly:
		ymin = minf(ymin, p.y)
		ymax = maxf(ymax, p.y)
	var row0 := maxi(0, ceili(ymin - 0.5))
	var row1 := mini(px - 1, ceili(ymax - 0.5) - 1)
	for r in range(row0, row1 + 1):
		var yc := float(r) + 0.5
		var xs: Array = []
		for i in n:
			var a := poly[i]
			var b := poly[(i + 1) % n]
			if (a.y <= yc) != (b.y <= yc):
				xs.append(a.x + (yc - a.y) / (b.y - a.y) * (b.x - a.x))
		if xs.size() < 2:
			continue
		xs.sort()
		for j in range(0, xs.size() - 1, 2):
			var c0 := maxi(0, ceili(float(xs[j]) - 0.5))
			var c1 := mini(px - 1, ceili(float(xs[j + 1]) - 0.5) - 1)
			var o := (r * px + c0) * 4 + 2
			for c in range(c0, c1 + 1):
				tex[o] = id
				o += 4
