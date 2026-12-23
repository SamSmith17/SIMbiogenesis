class_name PoleLayout
extends RefCounted
## Where the power poles, wires, house drops and street lights stand (F-058 slice 4a).
## Pure: no node, no terrain height, safe on a worker.
##
## Works on the map's own road RECORDS, so a pole's slot is counted from its road's
## start and its id stays the same whatever else changes: `<road id>:<L|R>:<slot>`.
## Mapped things keep their OSM ids (`n<id>`, `w<id>:<vertex>`). `src` says where a
## record comes from: mapped | derived | yours. Everything derived is an ESTIMATE.
##
## `feeder` = which connected run of lines a thing hangs on, 1..N; 0 = none known.

const VERSION := 1
const SPACING_TOWN := 40.0
const SPACING_OPEN := 80.0
## A pole stands this far behind the road's edge, or behind its sidewalk.
const BEHIND_M := 0.6
## A slot may slide this far along the road to miss something.
const SLIDE_M := 6.0
const SLIDE_STEP_M := 1.5
const HOUSE_NEAR_M := 40.0
## A street with fewer houses than one per this many metres gets no poles.
const HOUSE_EVERY_M := 150.0
const TOWN_HOUSE_EVERY_M := 75.0
## Over this building cover the lines are taken to be underground.
const COVER_BURIED := 0.15
const MAPPED_CLEAR_M := 60.0
const LINK_MAX_M := 70.0
const DROP_MAX_M := 35.0
const DROP_FAR_M := 65.0
const DROP_MIN_M2 := 40.0
const HOUSES_PER_CAN := 6
const LIGHT_SPACING := 45.0
const LIGHT_WIDE_M := 12.0
const LIGHT_SHARE_M := 8.0
const LIGHT_GAP_M := 25.0
## More mapped lamps than one per this many metres of town street = surveyed.
const SURVEYED_M := 200.0
const LAMP_H := 8.5
const POST_H := 4.5
const CELL := 50.0
const POLE_CLASSES := ["residential", "living_street", "unclassified", "tertiary", "secondary", "primary"]
const THREE_CLASSES := ["tertiary", "secondary", "primary"]
const FOOT := ["footway", "path", "pedestrian", "steps", "cycleway", "bridleway", "corridor"]
const NO_DROP := ["roof", "shed", "garage", "garages", "carport", "greenhouse", "hut", "ruins",
	"construction", "tent", "static_tank", "storage_tank", "silo"]

# Roads in reach: {pts, half, kerb_l, kerb_r, cls, id, name, tags, len, houses, side}.
var roads: Array = []
var _seg: Dictionary = {}       # cell -> [road, segment, ...]
var _bld: Dictionary = {}       # cell -> [index into blds]
var blds: Array = []            # {poly, c, area, rect, idx, tags}
var _solid: Array = []          # {poly, rect}
var _cover: Dictionary = {}
var _centre := Vector2.ZERO
var _reach := 0.0

var poles: Array = []
var spans: Array = []
var drops: Array = []
var lights: Array = []
var stats: Dictionary = {}


## `inp`: roads, buildings, poles, lamps, minor_lines, offset, centre, reach, lat, lon,
## water, solids, derived_poles, derived_lights, overrides, own.
static func plan(inp: Dictionary) -> Dictionary:
	var me := PoleLayout.new()
	me._run(inp)
	return {"poles": me.poles, "spans": me.spans, "drops": me.drops, "lights": me.lights, "stats": me.stats}


func _run(inp: Dictionary) -> void:
	var t0 := Time.get_ticks_msec()
	_centre = inp.get("centre", Vector2.ZERO)
	_reach = float(inp.get("reach", 1500.0))
	var ov: Dictionary = inp.get("overrides", {})
	var off: Vector2 = inp.get("offset", Vector2.ZERO)
	_index_buildings(inp.get("buildings", []))
	for k in ["water", "solids"]:
		for poly: Variant in inp.get(k, []):
			if poly is PackedVector2Array and (poly as PackedVector2Array).size() >= 3:
				_solid.append({"poly": poly, "rect": _rect(poly)})
	_index_roads(inp.get("roads", []))
	_mapped_poles(inp.get("poles", {}), inp.get("minor_lines", []), off)
	for o: Variant in inp.get("own", []):
		if o is Dictionary and str((o as Dictionary).get("kind", "")) == "pole":
			_add_pole(str(o["id"]), "yours", "single", o["pos"], Vector2.RIGHT, -1)
	var n_mapped := poles.size()
	var derive: bool = inp.get("derived_poles", true)
	var overhead := CityRules.overhead(float(inp.get("lat", 0.0)), float(inp.get("lon", 0.0)))
	if derive and overhead:
		_derive_poles(n_mapped)
	_override(poles, ov)
	_spans_along()
	_links()
	_drop_lonely()
	_face_lines()
	if derive and overhead:
		_derive_drops(ov)
	_cans()
	_feeders()
	_mapped_lamps(inp.get("lamps", {}), off)
	for o: Variant in inp.get("own", []):
		if o is Dictionary and str((o as Dictionary).get("kind", "")) == "lamp":
			_add_light(str(o["id"]), "yours", o["pos"], _toward_road(o["pos"]), LAMP_H, -1, "arm")
	stats["surveyed"] = _surveyed()
	if bool(inp.get("derived_lights", true)) and not bool(stats["surveyed"]):
		_derive_lights()
	_override(lights, ov)
	_light_feeders()
	var by := {"poles_mapped": 0, "poles_derived": 0, "lights_mapped": 0, "lights_derived": 0}
	for p: Dictionary in poles:
		if p["src"] != "yours":
			by["poles_" + str(p["src"])] += 1
	for l: Dictionary in lights:
		if l["src"] != "yours":
			by["lights_" + str(l["src"])] += 1
	stats.merge(by)
	stats["spans"] = spans.size()
	stats["drops"] = drops.size()
	stats["roads"] = roads.size()
	stats["ms"] = Time.get_ticks_msec() - t0


# ---- what stands where ----------------------------------------------------------

static func _rect(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


static func _key(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.y / CELL))


func _inside(p: Vector2, extra: float = 0.0) -> bool:
	return absf(p.x - _centre.x) <= _reach + extra and absf(p.y - _centre.y) <= _reach + extra


func _put(index: Dictionary, r: Rect2, v: int) -> void:
	var a := _key(r.position)
	var b := _key(r.end)
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			var k := Vector2i(x, y)
			if not index.has(k):
				index[k] = []
			(index[k] as Array).append(v)


func _index_buildings(list: Array) -> void:
	_cover = StreetRules.cover_grid(list)
	for i in list.size():
		var b: Variant = list[i]
		if not (b is Dictionary) or not ((b as Dictionary).get("points") is PackedVector2Array):
			continue
		var poly: PackedVector2Array = b["points"]
		if poly.size() < 3:
			continue
		var r := _rect(poly)
		if not _inside(r.get_center(), 80.0):
			continue
		var area := 0.0
		for j in poly.size():
			area += poly[j].cross(poly[(j + 1) % poly.size()])
		_put(_bld, r, blds.size())
		blds.append({"poly": poly, "c": r.get_center(), "area": absf(area) * 0.5, "rect": r, "idx": i,
			"tags": (b as Dictionary).get("tags", {})})


## Building cover round a spot: the mean of the nine 100 m cells.
func cover_near(p: Vector2) -> float:
	var s := 0.0
	for x in [-100.0, 0.0, 100.0]:
		for y in [-100.0, 0.0, 100.0]:
			s += StreetRules.cover_at(_cover, p + Vector2(x, y))
	return s / 9.0


func _index_roads(list: Array) -> void:
	for r: Variant in list:
		if not (r is Dictionary) or not ((r as Dictionary).get("points") is PackedVector2Array):
			continue
		var pts: PackedVector2Array = r["points"]
		if pts.size() < 2:
			continue
		var bb := _rect(pts)
		if bb.end.x < _centre.x - _reach - 60.0 or bb.position.x > _centre.x + _reach + 60.0 \
				or bb.end.y < _centre.y - _reach - 60.0 or bb.position.y > _centre.y + _reach + 60.0:
			continue
		var tags: Dictionary = r["tags"] if (r as Dictionary).get("tags") is Dictionary else {}
		var cls := str(r.get("highway_type", tags.get("highway", "")))
		var foot := FOOT.has(cls)
		if RoadRules.is_tunnel(tags) or (not foot and not StreetRules.drawn(tags)):
			continue
		var e := {"kerb_l": false, "kerb_r": false}
		if not foot:
			e = StreetRules.edge(tags, cls, StreetRules.cover_at(_cover, pts[pts.size() / 2]))
		var ln := 0.0
		for i in pts.size() - 1:
			ln += pts[i].distance_to(pts[i + 1])
		var ri := roads.size()
		roads.append({"pts": pts, "half": 0.9 if foot else StreetRules.half_width(tags, cls),
			"kerb_l": e["kerb_l"], "kerb_r": e["kerb_r"], "cls": cls, "foot": foot,
			"id": CityRules.road_id(r), "name": str(tags.get("name", "")), "tags": tags, "len": ln,
			"bridge": str(tags.get("bridge", "no")) != "no", "houses": 0, "side": 1})
		for i in pts.size() - 1:
			var sr := Rect2(pts[i], Vector2.ZERO).expand(pts[i + 1]).grow(1.0)
			if _inside(sr.get_center(), sr.size.length() + 80.0):
				_put_seg(sr, ri, i)


func _put_seg(r: Rect2, road: int, seg: int) -> void:
	var a := _key(r.position)
	var b := _key(r.end)
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			var k := Vector2i(x, y)
			if not _seg.has(k):
				_seg[k] = []
			(_seg[k] as Array).append_array([road, seg])


## The nearest road to a spot within `max_m`: {road, d, p (on it), dir} or {}.
func near_road(p: Vector2, max_m: float, cars_only: bool = true) -> Dictionary:
	var out := {}
	var best := max_m
	var a := _key(p - Vector2(max_m, max_m))
	var b := _key(p + Vector2(max_m, max_m))
	for x in range(a.x, b.x + 1):
		for y in range(a.y, b.y + 1):
			var l: Array = _seg.get(Vector2i(x, y), [])
			for i in range(0, l.size(), 2):
				var r: Dictionary = roads[l[i]]
				if cars_only and bool(r["foot"]):
					continue
				var pts: PackedVector2Array = r["pts"]
				var q := Geometry2D.get_closest_point_to_segment(p, pts[l[i + 1]], pts[int(l[i + 1]) + 1])
				var d := p.distance_to(q)
				if d < best:
					best = d
					out = {"road": l[i], "d": d, "p": q, "dir": (pts[int(l[i + 1]) + 1] - pts[l[i + 1]]).normalized()}
	return out


## Nothing stands here: no road, driveway, house, water or placed thing.
func clear(p: Vector2) -> bool:
	if not _inside(p):
		return false
	var k0 := _key(p - Vector2(9, 9))
	var k1 := _key(p + Vector2(9, 9))
	for x in range(k0.x, k1.x + 1):
		for y in range(k0.y, k1.y + 1):
			var l: Array = _seg.get(Vector2i(x, y), [])
			for i in range(0, l.size(), 2):
				var r: Dictionary = roads[l[i]]
				var pts: PackedVector2Array = r["pts"]
				var q := Geometry2D.get_closest_point_to_segment(p, pts[l[i + 1]], pts[int(l[i + 1]) + 1])
				var m := float(r["half"]) + (0.2 if bool(r["foot"]) else (1.0 if r["cls"] == "service" else 0.4))
				if p.distance_squared_to(q) < m * m:
					return false
	for bi: int in _bld.get(_key(p), []):
		var b: Dictionary = blds[bi]
		if (b["rect"] as Rect2).grow(1.0).has_point(p) and _poly_dist(b["poly"], p) < 1.0:
			return false
	for s: Dictionary in _solid:
		if (s["rect"] as Rect2).grow(0.8).has_point(p) and _poly_dist(s["poly"], p) < 0.8:
			return false
	return true


## Distance to a polygon, 0 inside.
static func _poly_dist(poly: PackedVector2Array, p: Vector2) -> float:
	if Geometry2D.is_point_in_polygon(p, poly):
		return 0.0
	return p.distance_to(_poly_near(poly, p))


static func _poly_near(poly: PackedVector2Array, p: Vector2) -> Vector2:
	var best := INF
	var out := poly[0]
	for i in poly.size():
		var q := Geometry2D.get_closest_point_to_segment(p, poly[i], poly[(i + 1) % poly.size()])
		var d := p.distance_squared_to(q)
		if d < best:
			best = d
			out = q
	return out


## Whether a wire from a to b would run over a house (other than `skip`).
func over_house(a: Vector2, b: Vector2, skip: int = -1) -> bool:
	var r := Rect2(a, Vector2.ZERO).expand(b)
	var k0 := _key(r.position)
	var k1 := _key(r.end)
	for x in range(k0.x, k1.x + 1):
		for y in range(k0.y, k1.y + 1):
			for bi: int in _bld.get(Vector2i(x, y), []):
				if bi == skip or not (blds[bi]["rect"] as Rect2).intersects(r.grow(0.1)):
					continue
				var poly: PackedVector2Array = blds[bi]["poly"]
				for i in poly.size():
					if Geometry2D.segment_intersects_segment(a, b, poly[i], poly[(i + 1) % poly.size()]) != null:
						return true
	return false


## A road's point and direction `s` metres from its start.
static func along(r: Dictionary, s: float) -> Array:
	var pts: PackedVector2Array = r["pts"]
	var left := s
	for i in pts.size() - 1:
		var d := pts[i].distance_to(pts[i + 1])
		if left <= d or i == pts.size() - 2:
			var dir := (pts[i + 1] - pts[i]).normalized()
			return [pts[i] + dir * minf(left, d), dir]
		left -= d
	return [pts[0], Vector2.RIGHT]


# ---- poles ----------------------------------------------------------------------

func _add_pole(id: String, src: String, kind: String, pos: Vector2, dir: Vector2, road: int, slot: int = -1) -> int:
	poles.append({"id": id, "src": src, "kind": kind, "pos": pos, "dir": dir, "road": road, "slot": slot,
		"feeder": 0, "can": false, "n": 0})
	return poles.size() - 1


func _mapped_poles(table: Dictionary, lines: Array, off: Vector2) -> void:
	var ids: PackedInt64Array = table.get("id", PackedInt64Array())
	var xy: PackedVector2Array = table.get("xy", PackedVector2Array())
	var tags: Dictionary = table.get("tags", {})
	var at := {}
	for i in ids.size():
		var p := xy[i] + off
		if not _inside(p):
			continue
		var t: Dictionary = tags.get(i, {})
		if str(t.get("power", "pole")) != "pole":
			continue
		var nr := near_road(p, 40.0)
		at[Vector2i((xy[i] * 10.0).round())] = _add_pole("n%d" % ids[i], "mapped", "single", p,
			nr.get("dir", Vector2.RIGHT), int(nr.get("road", -1)) if float(nr.get("d", 99.0)) < 20.0 else -1)
		if t.has("transformer") and str(t["transformer"]) != "no":
			poles[poles.size() - 1]["can"] = true
	for w: Variant in lines:
		if not (w is Dictionary) or not ((w as Dictionary).get("points") is PackedVector2Array):
			continue
		var t: Dictionary = w.get("tags", {})
		if str(t.get("location", "")) in ["underground", "underwater"] or str(t.get("power", "minor_line")) == "cable":
			continue
		var three := int(str(t.get("cables", "3")).to_int()) >= 3
		var pts: PackedVector2Array = w["points"]
		var prev := -1
		for i in pts.size():
			var p := pts[i] + off
			if not _inside(p):
				prev = -1
				continue
			var k := Vector2i((pts[i] * 10.0).round())
			if not at.has(k):
				var nr := near_road(p, 20.0)
				at[k] = _add_pole("w%d:%d" % [int(w.get("id", 0)), i], "mapped", "single", p,
					Vector2.RIGHT, int(nr.get("road", -1)))
			var me: int = at[k]
			if three:
				poles[me]["kind"] = "three"
			if prev >= 0 and prev != me:
				_add_span(prev, me, "three" if three else "single", "mapped")
			prev = me


func _add_span(a: int, b: int, kind: String, src: String) -> void:
	spans.append({"a": a, "b": b, "kind": kind, "src": src, "feeder": 0})
	poles[a]["n"] = int(poles[a]["n"]) + 1
	poles[b]["n"] = int(poles[b]["n"]) + 1


## Which side the houses are on, and how many the street has.
func _count_houses() -> void:
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		if bool(r["foot"]) or not StreetRules.TOWN.has(r["cls"]):
			continue
		var seen := {}
		var sides := [0, 0]
		var pts: PackedVector2Array = r["pts"]
		for i in pts.size() - 1:
			var bb := Rect2(pts[i], Vector2.ZERO).expand(pts[i + 1]).grow(HOUSE_NEAR_M)
			if not _inside(bb.get_center(), bb.size.length()):
				continue
			var k0 := _key(bb.position)
			var k1 := _key(bb.end)
			for x in range(k0.x, k1.x + 1):
				for y in range(k0.y, k1.y + 1):
					for bi: int in _bld.get(Vector2i(x, y), []):
						if seen.has(bi) or float(blds[bi]["area"]) < DROP_MIN_M2:
							continue
						var c: Vector2 = blds[bi]["c"]
						var q := Geometry2D.get_closest_point_to_segment(c, pts[i], pts[i + 1])
						if c.distance_to(q) > HOUSE_NEAR_M:
							continue
						seen[bi] = true
						# y is south, so a positive cross is the right of travel.
						sides[1 if (pts[i + 1] - pts[i]).cross(c - pts[i]) >= 0.0 else 0] += 1
		r["houses"] = seen.size()
		r["side"] = 1 if int(sides[1]) >= int(sides[0]) else 0


## How far the parked cars reach past the road's edge on one side.
static func parking_band(tags: Dictionary, side: int) -> float:
	var rule := StreetParking.side_rule(RoadRules.parking_tags(tags), "right" if side == 1 else "left")
	if rule["state"] != "ok":
		return 0.0
	match str(rule["orient"]):
		"perpendicular":
			return 5.4
		"diagonal":
			return 4.8
	return 2.5 if str(rule["kind"]) in ["street_side", "shoulder", "on_kerb"] else 0.0


## How far from the road's middle its poles stand.
static func offset_of(r: Dictionary, side: int) -> float:
	var kerb: bool = r["kerb_r"] if side == 1 else r["kerb_l"]
	var o := float(r["half"]) + (StreetRules.SIDEWALK_M + 0.2 if kerb else 0.0) + BEHIND_M
	return maxf(o, float(r["half"]) + parking_band(r["tags"], side) + BEHIND_M)


## A free spot by the road near `s`, sliding both ways: [pos, dir] or [].
func _spot(r: Dictionary, s: float, side: int, ln: float) -> Array:
	var o := offset_of(r, side) * (1.0 if side == 1 else -1.0)
	var d := 0.0
	while d <= SLIDE_M + 0.01:
		for sg: float in ([1.0] if d == 0.0 else [1.0, -1.0]):
			var at := s + d * sg
			if at < 1.0 or at > ln - 1.0:
				continue
			var pd := along(r, at)
			var p: Vector2 = pd[0] + (pd[1] as Vector2).orthogonal() * -o
			if clear(p):
				return [p, pd[1]]
		d += SLIDE_STEP_M
	return []


func _derive_poles(n_mapped: int) -> void:
	_count_houses()
	var no_road := 0
	var by_road := {}
	for i in n_mapped:
		var ri: int = poles[i]["road"]
		if ri >= 0:
			if not by_road.has(ri):
				by_road[ri] = []
			(by_road[ri] as Array).append(poles[i]["pos"])
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		var ln: float = r["len"]
		if bool(r["foot"]) or bool(r["bridge"]) or not POLE_CLASSES.has(r["cls"]) \
				or int(r["houses"]) == 0 or ln / float(r["houses"]) > HOUSE_EVERY_M:
			continue
		var gap := SPACING_TOWN if ln / float(r["houses"]) <= TOWN_HOUSE_EVERY_M else SPACING_OPEN
		r["gap"] = gap
		var kind := "three" if THREE_CLASSES.has(r["cls"]) else "single"
		var slot := 0
		while (float(slot) + 0.5) * gap < ln - 3.0:
			var s := (float(slot) + 0.5) * gap
			slot += 1
			var mid: Vector2 = along(r, s)[0]
			if not _inside(mid) or cover_near(mid) >= COVER_BURIED:
				continue
			var taken := false
			for mp: Vector2 in by_road.get(ri, []):
				taken = taken or mp.distance_to(mid) < MAPPED_CLEAR_M
			if taken:
				continue
			var sp := _spot(r, s, int(r["side"]), ln)
			if sp.is_empty():
				no_road += 1
				continue
			_add_pole("%s:%s:%d" % [r["id"], "R" if int(r["side"]) == 1 else "L", slot - 1], "derived", kind,
				sp[0], sp[1], ri, slot - 1)
	stats["slots_blocked"] = no_road


func _override(list: Array, ov: Dictionary) -> void:
	if ov.is_empty():
		return
	for i in range(list.size() - 1, -1, -1):
		var o: Variant = ov.get(list[i]["id"])
		if not (o is Dictionary):
			continue
		if bool((o as Dictionary).get("hide", false)):
			_remove(list, i)
		elif (o as Dictionary).get("pos") is Vector2:
			list[i]["pos"] = o["pos"]


func _remove(list: Array, i: int) -> void:
	list.remove_at(i)
	if list != poles:
		return
	for j in range(spans.size() - 1, -1, -1):
		var s: Dictionary = spans[j]
		if s["a"] == i or s["b"] == i:
			var o: int = s["b"] if s["a"] == i else s["a"]
			var other: Dictionary = poles[o if o < i else o - 1]
			other["n"] = int(other["n"]) - 1
			spans.remove_at(j)
			continue
		for k in ["a", "b"]:
			if int(s[k]) > i:
				s[k] = int(s[k]) - 1


## Neighbouring slots of one road.
func _spans_along() -> void:
	var last := {}
	for i in poles.size():
		var p: Dictionary = poles[i]
		if p["src"] != "derived":
			continue
		var ri: int = p["road"]
		if last.has(ri):
			var q: int = last[ri]
			if (poles[q]["pos"] as Vector2).distance_to(p["pos"]) <= float(roads[ri]["gap"]) * 1.65 \
					and not over_house(poles[q]["pos"], p["pos"]):
				_add_span(q, i, p["kind"], "derived")
		last[ri] = i


## Joins the runs across junctions, shortest first and never closing a loop, so a
## town's lines branch like a tree (radial feeders).
func _links() -> void:
	var up := _sets()
	var grid := {}
	for i in poles.size():
		var k := _cell(poles[i]["pos"])
		if not grid.has(k):
			grid[k] = []
		(grid[k] as Array).append(i)
	var cand := []
	for i in poles.size():
		var k := _cell(poles[i]["pos"])
		for x in range(-1, 2):
			for y in range(-1, 2):
				for j: int in grid.get(k + Vector2i(x, y), []):
					if j <= i or _root(up, i) == _root(up, j):
						continue
					if poles[i]["src"] == "mapped" and poles[j]["src"] == "mapped":
						continue
					var d := (poles[i]["pos"] as Vector2).distance_to(poles[j]["pos"])
					if d > LINK_MAX_M:
						continue
					var cost := d
					var ra: int = poles[i]["road"]
					var rb: int = poles[j]["road"]
					if ra >= 0 and rb >= 0 and ra != rb and roads[ra]["name"] != "" and roads[ra]["name"] == roads[rb]["name"]:
						cost *= 0.5
					if int(poles[i]["n"]) > 1 and int(poles[j]["n"]) > 1:
						cost *= 1.4
					cand.append([cost, i, j])
	cand.sort_custom(func(a: Array, b: Array) -> bool:
		return a[0] < b[0] or (a[0] == b[0] and (a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]))))
	var made := 0
	for c: Array in cand:
		var i: int = c[1]
		var j: int = c[2]
		if _root(up, i) == _root(up, j) or int(poles[i]["n"]) >= 4 or int(poles[j]["n"]) >= 4 \
				or over_house(poles[i]["pos"], poles[j]["pos"]):
			continue
		_add_span(i, j, "three" if poles[i]["kind"] == "three" and poles[j]["kind"] == "three" else "single", "derived")
		up[_root(up, i)] = _root(up, j)
		made += 1
	stats["links"] = made


static func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / LINK_MAX_M), floori(p.y / LINK_MAX_M))


func _sets() -> PackedInt32Array:
	var up := PackedInt32Array()
	up.resize(poles.size())
	for i in up.size():
		up[i] = i
	for s: Dictionary in spans:
		var a := _root(up, s["a"])
		var b := _root(up, s["b"])
		if a != b:
			up[maxi(a, b)] = mini(a, b)
	return up


static func _root(up: PackedInt32Array, i: int) -> int:
	while up[i] != i:
		i = up[i]
	return i


## A guessed pole with no wire to it is no pole.
func _drop_lonely() -> void:
	for i in range(poles.size() - 1, -1, -1):
		if poles[i]["src"] == "derived" and int(poles[i]["n"]) == 0:
			_remove(poles, i)


## A mapped pole's crossarm stands square to the line through it.
func _face_lines() -> void:
	var sum := {}
	for s: Dictionary in spans:
		var v := ((poles[s["b"]]["pos"] as Vector2) - (poles[s["a"]]["pos"] as Vector2)).normalized()
		for i: int in [s["a"], s["b"]]:
			var w: Vector2 = sum.get(i, Vector2.ZERO)
			sum[i] = w + (v if w.dot(v) >= 0.0 else -v)
	for i: int in sum:
		if poles[i]["src"] != "derived" and (sum[i] as Vector2).length() > 0.01:
			poles[i]["dir"] = (sum[i] as Vector2).normalized()


## A line from the nearest pole to each house, by way of a short pole when it is far.
func _derive_drops(ov: Dictionary) -> void:
	var grid := {}
	for i in poles.size():
		var k := _cell(poles[i]["pos"])
		if not grid.has(k):
			grid[k] = []
		(grid[k] as Array).append(i)
	for bi in blds.size():
		var b: Dictionary = blds[bi]
		if float(b["area"]) < DROP_MIN_M2 or not _inside(b["c"]) or NO_DROP.has(str((b["tags"] as Dictionary).get("building", "yes"))):
			continue
		var best := DROP_FAR_M
		var bp := -1
		var to := Vector2.ZERO
		var k := _cell(b["c"])
		for x in range(-1, 2):
			for y in range(-1, 2):
				for i: int in grid.get(k + Vector2i(x, y), []):
					var q := _poly_near(b["poly"], poles[i]["pos"])
					var d := q.distance_to(poles[i]["pos"])
					if d < best and not over_house(poles[i]["pos"], q.lerp(poles[i]["pos"], 0.02), bi):
						best = d
						bp = i
						to = q
		if bp < 0:
			continue
		var bid := BuildingBuilder.building_tag(b["poly"])
		var from := bp
		if best > DROP_MAX_M:
			var a: Vector2 = poles[bp]["pos"]
			var spot := a.lerp(to, 1.0 - (DROP_MAX_M * 0.7) / best)
			if not clear(spot):
				continue
			from = _add_pole("%s>%s:p" % [poles[bp]["id"], bid], "derived", "drop", spot, (to - a).normalized(), poles[bp]["road"])
			_add_span(bp, from, "drop", "derived")
		var id := "%s>%s" % [poles[from]["id"], bid]
		if ov.get(id) is Dictionary and bool((ov[id] as Dictionary).get("hide", false)):
			continue
		drops.append({"id": id, "src": "derived", "pole": from, "to": to, "bld": b["idx"], "feeder": 0})
		poles[bp]["served"] = int(poles[bp].get("served", 0)) + 1


## A transformer can for about every six houses, along each road.
func _cans() -> void:
	var acc := {}
	var last := {}
	for i in poles.size():
		var p: Dictionary = poles[i]
		var n := int(p.get("served", 0))
		if n == 0:
			continue
		var ri: int = p["road"]
		acc[ri] = int(acc.get(ri, 0)) + n
		last[ri] = i
		if int(acc[ri]) >= HOUSES_PER_CAN:
			p["can"] = true
			acc[ri] = 0
	for ri: int in acc:
		if int(acc[ri]) >= 2:
			poles[last[ri]]["can"] = true


func _feeders() -> void:
	var up := _sets()
	var no := {}
	for i in poles.size():
		var r := _root(up, i)
		if not no.has(r):
			no[r] = no.size() + 1
		poles[i]["feeder"] = no[r]
	for s: Dictionary in spans:
		s["feeder"] = poles[s["a"]]["feeder"]
	for d: Dictionary in drops:
		d["feeder"] = poles[d["pole"]]["feeder"]
	stats["feeders"] = no.size()


# ---- lights ---------------------------------------------------------------------

func _add_light(id: String, src: String, pos: Vector2, dir: Vector2, h: float, pole: int, kind: String) -> void:
	lights.append({"id": id, "src": src, "pos": pos, "dir": dir, "h": h, "pole": pole, "kind": kind, "feeder": 0})


func _toward_road(p: Vector2) -> Vector2:
	var nr := near_road(p, 25.0)
	if nr.is_empty() or float(nr["d"]) < 0.05:
		return Vector2.from_angle(float(hash(Vector2i(p * 10.0)) % 628) * 0.01)
	return ((nr["p"] as Vector2) - p).normalized()


func _mapped_lamps(table: Dictionary, off: Vector2) -> void:
	var ids: PackedInt64Array = table.get("id", PackedInt64Array())
	var xy: PackedVector2Array = table.get("xy", PackedVector2Array())
	var tags: Dictionary = table.get("tags", {})
	for i in ids.size():
		var p := xy[i] + off
		if not _inside(p):
			continue
		var t: Dictionary = tags.get(i, {})
		var sup := str(t.get("support", t.get("lamp_mount", ""))).to_lower()
		var kind := "arm"
		var h := LAMP_H
		var nr := near_road(p, 25.0)
		if sup in ["wall", "wall_mounted", "catenary", "suspended", "suspension", "ceiling", "wire"]:
			kind = "head"
			h = 6.0
		elif sup in ["ground", "bollard"]:
			kind = "post"
			h = 1.0
		elif nr.is_empty() or float(nr["d"]) > float(roads[nr["road"]]["half"]) + 6.0 \
				or roads[nr["road"]]["cls"] in ["service", "track"]:
			kind = "post"
			h = POST_H
		if t.has("height"):
			var v := str(t["height"]).to_float()
			if v >= 1.0 and v <= 40.0:
				h = v
		_add_light("n%d" % ids[i], "mapped", p, _toward_road(p), h, -1, kind)


## Enough lamps are mapped that the missing ones are not there.
func _surveyed() -> bool:
	var town := 0.0
	for r: Dictionary in roads:
		if not bool(r["foot"]) and StreetRules.TOWN.has(r["cls"]):
			town += _len_inside(r)
	stats["town_m"] = roundi(town)
	return not lights.is_empty() and town / float(lights.size()) < SURVEYED_M


func _len_inside(r: Dictionary) -> float:
	var pts: PackedVector2Array = r["pts"]
	var s := 0.0
	for i in pts.size() - 1:
		if _inside((pts[i] + pts[i + 1]) * 0.5):
			s += pts[i].distance_to(pts[i + 1])
	return s


func _light_near(p: Vector2, d: float) -> bool:
	for l: Dictionary in lights:
		if (l["pos"] as Vector2).distance_squared_to(p) < d * d:
			return true
	return false


func _pole_near(p: Vector2, d: float) -> int:
	var best := d
	var out := -1
	for i in poles.size():
		if poles[i]["kind"] == "drop":
			continue
		var e := (poles[i]["pos"] as Vector2).distance_to(p)
		if e < best:
			best = e
			out = i
	return out


## A road's own light rule: "full" | "corner" | "none".
static func light_rule(tags: Dictionary, cls: String, town: bool) -> String:
	if not StreetRules.TOWN.has(cls):
		return "none"
	var lit := str(tags.get("lit", "")).to_lower()
	if lit == "no" or lit == "disused":
		return "none"
	if lit != "":
		return "full"
	return "corner" if town else "none"


func _derive_lights() -> void:
	if not stats.has("slots_blocked"):
		_count_houses()
	var mapped := lights.duplicate()
	var arms := {}
	for ri in roads.size():
		var r: Dictionary = roads[ri]
		if bool(r["foot"]) or bool(r["bridge"]):
			continue
		var ln: float = r["len"]
		var town := int(r["houses"]) > 0 and ln / float(r["houses"]) <= TOWN_HOUSE_EVERY_M
		var rule := light_rule(r["tags"], r["cls"], town)
		if StreetRules.TOWN.has(r["cls"]):
			var pts: PackedVector2Array = r["pts"]
			for i in pts.size():
				if not _inside(pts[i]):
					continue
				var k := Vector2i((pts[i] * 100.0).round())
				if not arms.has(k):
					arms[k] = {"n": 0, "town": false, "p": pts[i], "id": "%s:J%d" % [r["id"], i], "full": false}
				arms[k]["n"] += 1 if i == 0 or i == pts.size() - 1 else 2
				arms[k]["town"] = bool(arms[k]["town"]) or rule == "corner"
				arms[k]["full"] = bool(arms[k]["full"]) or rule != "corner"
		if rule != "full":
			continue
		var wide := float(r["half"]) * 2.0 > LIGHT_WIDE_M
		var slot := 0
		while (float(slot) + 0.5) * LIGHT_SPACING < ln - 3.0:
			var s := (float(slot) + 0.5) * LIGHT_SPACING
			var side := int(r["side"]) if not wide or slot % 2 == 0 else 1 - int(r["side"])
			slot += 1
			var mid: Vector2 = along(r, s)[0]
			if not _inside(mid) or _mapped_close(mapped, mid):
				continue
			var id := "%s:%s:L%d" % [r["id"], "R" if side == 1 else "L", slot - 1]
			var sp := _spot(r, s, side, ln)
			if sp.is_empty() or _light_near(sp[0], LIGHT_GAP_M):
				continue
			var on := _pole_near(sp[0], LIGHT_SHARE_M)
			var at: Vector2 = poles[on]["pos"] if on >= 0 else sp[0]
			_add_light(id, "derived", at, _toward_road(at), LAMP_H, on, "arm")
	# One light at each plain town junction.
	var done: Array[Vector2] = []
	for k: Vector2i in arms:
		var a: Dictionary = arms[k]
		var p: Vector2 = a["p"]
		if int(a["n"]) < 3 or not bool(a["town"]) or _mapped_close(mapped, p) or _light_near(p, LIGHT_GAP_M):
			continue
		var close := false
		for q in done:
			close = close or q.distance_squared_to(p) < 625.0
		if close:
			continue
		var on := _pole_near(p, 16.0)
		if on >= 0:
			done.append(p)
			_add_light(a["id"], "derived", poles[on]["pos"], (p - (poles[on]["pos"] as Vector2)).normalized(), LAMP_H, on, "arm")
			continue
		var spot := _corner(p)
		if spot != Vector2.INF:
			done.append(p)
			_add_light(a["id"], "derived", spot, (p - spot).normalized(), LAMP_H, -1, "arm")


func _mapped_close(mapped: Array, p: Vector2) -> bool:
	for l: Dictionary in mapped:
		if (l["pos"] as Vector2).distance_squared_to(p) < MAPPED_CLEAR_M * MAPPED_CLEAR_M:
			return true
	return false


## The nearest free corner of a junction.
func _corner(p: Vector2) -> Vector2:
	for d: float in [4.5, 5.5, 6.5, 7.5, 9.0, 10.5, 12.0]:
		for i in 16:
			var q := p + Vector2.from_angle(TAU * (float(i) + 0.5) / 16.0) * d
			if clear(q):
				return q
	return Vector2.INF


func _light_feeders() -> void:
	for l: Dictionary in lights:
		var i := int(l["pole"])
		if i < 0:
			i = _pole_near(l["pos"], 60.0) if poles.size() * lights.size() < 4000000 else -1
		l["feeder"] = int(poles[i]["feeder"]) if i >= 0 else 0
