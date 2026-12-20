class_name GroundCoverLayer
extends RefCounted

## Ground the player painted: gravel, asphalt, concrete, pavers, sand, bare
## dirt, woodchips, pebbles. One JSON file per world (WorldPaths kind
## "ground_cover"): outlines in paint order, a later one lying over an earlier
## one; kind "none" is the eraser. Whole-layer undo.
##
## Nothing is drawn from here: SwardRuntime rasters the outlines into its masks
## and the terrain shader draws them (core/terrain/ground_cover.gdshaderinc,
## whose GCV_* ids are the indices of KINDS).

const VERSION := 1
const UNDO_MAX := 30
const MAX_AREAS := 800
const MIN_AREA_M2 := 0.2

## The index is the id the shader reads. Append only.
const KINDS: Array[String] = ["none", "gravel", "asphalt", "concrete", "pavers", "sand", "dirt", "woodchips", "pebbles"]
const LABELS := {
	"none": "Erase", "gravel": "Gravel", "asphalt": "Asphalt", "concrete": "Concrete",
	"pavers": "Brick pavers", "sand": "Sand", "dirt": "Bare dirt", "woodchips": "Woodchips",
	"pebbles": "River pebbles",
}

## [{id: int, kind: String, poly: PackedVector2Array}]
var areas: Array = []
var path := ""
## Moves on every change (what the loader's grass signature reads).
var rev := 0
var _undo: Array = []
var _next := 1


static func path_for(lat: float, lon: float) -> String:
	return WorldPaths.site_file("ground_cover", lat, lon)


static func kind_id(kind: String) -> int:
	return maxi(KINDS.find(kind), 0)


static func label(kind: String) -> String:
	return str(LABELS.get(kind, kind.capitalize()))


func load_from(p: String) -> void:
	path = p
	areas = []
	_next = 1
	_undo.clear()
	rev += 1
	if p.is_empty() or not FileAccess.file_exists(p):
		return
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if not (data is Dictionary):
		return
	for r in (data as Dictionary).get("areas", []):
		if not (r is Dictionary):
			continue
		var kind := str((r as Dictionary).get("kind", ""))
		if not KINDS.has(kind):
			continue
		var poly := PackedVector2Array()
		for q in ((r as Dictionary).get("poly", []) as Array):
			if q is Array and (q as Array).size() >= 2:
				poly.append(Vector2(float(q[0]), float(q[1])))
		if poly.size() >= 3:
			areas.append({"id": _next, "kind": kind, "poly": poly})
			_next += 1


func save() -> void:
	if path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var out: Array = []
	for a in areas:
		var pts: Array = []
		for q in (a["poly"] as PackedVector2Array):
			pts.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		out.append({"kind": a["kind"], "poly": pts})
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("GroundCoverLayer: cannot write %s" % path)
		return
	f.store_string(JSON.stringify({"version": VERSION, "areas": out}))


func _snapshot() -> Array:
	var out: Array = []
	for a in areas:
		out.append({"id": a["id"], "kind": a["kind"], "poly": (a["poly"] as PackedVector2Array).duplicate()})
	return out


func can_undo() -> bool:
	return not _undo.is_empty()


func undo() -> bool:
	if _undo.is_empty():
		return false
	areas = _undo.pop_back()
	rev += 1
	save()
	return true


## Lays `kind` over the outline ("none" takes covers away there). One undo
## step. False when the outline is too small or nothing would change.
func paint(poly: PackedVector2Array, kind: String) -> bool:
	if poly.size() < 3 or not KINDS.has(kind):
		return false
	if absf(_signed_area(poly)) < MIN_AREA_M2:
		return false
	var before := _snapshot()
	# What the new outline wholly covers is gone for good.
	var kept: Array = []
	for a in areas:
		if not _inside(a["poly"], poly):
			kept.append(a)
	if kind == "none":
		# An eraser over nothing is nothing.
		var touches := false
		var box := _box(poly)
		for a in kept:
			if int(KINDS.find(a["kind"])) > 0 and _box(a["poly"]).intersects(box):
				touches = true
				break
		if not touches:
			if kept.size() == areas.size():
				return false
			_push_undo(before)
			areas = _trim(kept)
			rev += 1
			save()
			return true
	_push_undo(before)
	kept.append({"id": _next, "kind": kind, "poly": poly.duplicate()})
	_next += 1
	areas = _trim(kept)
	if areas.size() > MAX_AREAS:
		areas = areas.slice(areas.size() - MAX_AREAS)
	rev += 1
	save()
	return true


func clear_all() -> bool:
	if areas.is_empty():
		return false
	_push_undo(_snapshot())
	areas = []
	rev += 1
	save()
	return true


func _push_undo(snap: Array) -> void:
	_undo.append(snap)
	if _undo.size() > UNDO_MAX:
		_undo.pop_front()


## Erasers with nothing under them do nothing: drop them from the front.
static func _trim(list: Array) -> Array:
	var i := 0
	while i < list.size() and str(list[i]["kind"]) == "none":
		i += 1
	return list.slice(i)


## The cover at a point ("" = none): the newest outline that holds it.
func kind_at(p: Vector2) -> String:
	for i in range(areas.size() - 1, -1, -1):
		var a: Dictionary = areas[i]
		if Geometry2D.is_point_in_polygon(p, a["poly"]):
			return "" if str(a["kind"]) == "none" else str(a["kind"])
	return ""


## For SwardRuntime: [{kind: int, poly}] in paint order.
func sources() -> Array:
	var out: Array = []
	for a in areas:
		out.append({"kind": kind_id(str(a["kind"])), "poly": a["poly"]})
	return out


## Square metres per kind, counting what a later outline covers only once
## roughly (outline areas, later ones not subtracted): a readout, not a bill.
func summary() -> Dictionary:
	var out: Dictionary = {}
	for a in areas:
		var k := str(a["kind"])
		if k == "none":
			continue
		out[k] = float(out.get(k, 0.0)) + absf(_signed_area(a["poly"]))
	return out


static func _signed_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	var j := poly.size() - 1
	for i in poly.size():
		s += (poly[j].x * poly[i].y) - (poly[i].x * poly[j].y)
		j = i
	return s * 0.5


static func _box(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


## Is every corner of `inner` inside `outer`? (Enough for pruning: outlines
## drawn with these tools are simple.)
static func _inside(inner: PackedVector2Array, outer: PackedVector2Array) -> bool:
	if not _box(outer).encloses(_box(inner)):
		return false
	for p in inner:
		if not Geometry2D.is_point_in_polygon(p, outer):
			return false
	return true
