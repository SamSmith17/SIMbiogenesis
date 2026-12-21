class_name RuinLayer
extends RefCounted

## The ruin records of one world (F-045): the whole-world condition, painted
## regions and single buildings (by BuildingBuilder.building_tag). One JSON
## file per world, WorldPaths kind "ruins"; no file = nothing is ruined.
## Local metres only, never a latitude or longitude.
##
## Rules and shapes are RuinModel's. `world_changed` needs no mesh work (the
## values travel as shader globals); `baked_changed(tags, everywhere)` means
## records that live in the street mesh moved.

signal world_changed
signal baked_changed(tags: PackedStringArray, everywhere: bool)
## A damage field was added or removed (phase 6).
signal fields_changed

const VERSION := 1
const MAX_REGIONS := 200
const MAX_BUILDINGS := 12000
const MIN_REGION_M2 := 4.0
const UNDO_MAX := 30

var path := ""
var world: Dictionary = RuinModel.clean_world({})
## [{poly: PackedVector2Array, rec: Dictionary}] in paint order.
var regions: Array = []
var buildings: Dictionary = {}
## Disaster stamps (phase 6): RuinDamage fields, saved.
var fields: Array = []
## Event ids looked at that left nothing worth keeping (so they are not looked at again).
var checked: Array = []
## What the fields the clock has passed did to each mapped house ({tag: rec});
## worked out by the runtime, never saved.
var field_recs: Dictionary = {}
## A change not yet on disk.
var dirty := false

var _undo: Array = []
var _baked_rev := 0
var _extra: Dictionary = {}
var _all: Dictionary = {}
var _all_ok := false


static func path_for(lat: float, lon: float) -> String:
	return WorldPaths.site_file("ruins", lat, lon)


func load_from(p: String) -> void:
	path = p
	_clear()
	dirty = false
	if p.is_empty() or not FileAccess.file_exists(p):
		return
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return
	var j := JSON.new()
	if j.parse(f.get_as_text()) == OK and j.data is Dictionary:
		_read(j.data)
	else:
		push_warning("RuinLayer: %s cannot be read; nothing is ruined" % p)


func _clear() -> void:
	world = RuinModel.clean_world({})
	regions = []
	buildings = {}
	fields = []
	checked = []
	field_recs = {}
	_all_ok = false
	_extra = {}
	_undo.clear()
	_baked_rev += 1


## Takes a whole set of records (a shared site's) in place of this one.
func replace_with(d: Dictionary) -> void:
	_clear()
	_read(d)
	world_changed.emit()
	_baked(PackedStringArray(), true)
	fields_changed.emit()


func _read(d: Dictionary) -> void:
	for k: String in d:
		if not (k in ["v", "world", "regions", "buildings", "fields", "fields_checked"]):
			_extra[k] = d[k]
	if d.get("world") is Dictionary:
		world = RuinModel.clean_world(d["world"])
	if d.get("regions") is Array:
		for r: Variant in d["regions"]:
			if regions.size() >= MAX_REGIONS:
				break
			if not (r is Dictionary and (r as Dictionary).get("poly") is Array and (r as Dictionary).get("rec") is Dictionary):
				continue
			var poly := PackedVector2Array()
			for q: Variant in r["poly"]:
				if q is Array and (q as Array).size() >= 2 and q[0] is float and q[1] is float \
						and is_finite(q[0]) and is_finite(q[1]):
					poly.append(Vector2(q[0], q[1]))
			if poly.size() >= 3:
				regions.append({"poly": poly, "rec": RuinModel.clean(r["rec"])})
	if d.get("buildings") is Dictionary:
		for tag: String in d["buildings"]:
			if buildings.size() >= MAX_BUILDINGS:
				break
			if d["buildings"][tag] is Dictionary:
				var rec := RuinModel.clean(d["buildings"][tag])
				if not RuinModel.is_blank(rec):
					buildings[tag] = rec
	if d.get("fields") is Array:
		for f: Variant in d["fields"]:
			var cf := RuinDamage.clean_field(f)
			if not cf.is_empty() and fields.size() < RuinDamage.MAX_FIELDS:
				fields.append(cf)
	if d.get("fields_checked") is Array:
		for id: Variant in d["fields_checked"]:
			if checked.size() < 400:
				checked.append(str(id))


func serialize() -> Dictionary:
	var out := _extra.duplicate(true)
	out["v"] = VERSION
	out["world"] = world.duplicate(true)
	var regs: Array = []
	for r: Dictionary in regions:
		var pts: Array = []
		for q in (r["poly"] as PackedVector2Array):
			pts.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		regs.append({"poly": pts, "rec": r["rec"]})
	out["regions"] = regs
	out["buildings"] = buildings
	out["fields"] = fields
	out["fields_checked"] = checked
	return out


func save() -> void:
	dirty = false
	if path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("RuinLayer: cannot write %s" % path)
		return
	f.store_string(JSON.stringify(serialize()))


# ---------------------------------------------------------------- edits ----

## Lays `patch` over the world record. False when nothing moved.
func set_world(patch: Dictionary) -> bool:
	var next := world.duplicate(true)
	next.merge(patch, true)
	next = RuinModel.clean_world(next)
	if next == world:
		return false
	world = next
	dirty = true
	world_changed.emit()
	return true


func set_building(tag: String, rec: Dictionary) -> bool:
	if tag.is_empty():
		return false
	var r := RuinModel.clean(rec)
	if RuinModel.is_blank(r):
		if not buildings.has(tag):
			return false
		buildings.erase(tag)
	else:
		if buildings.get(tag, {}) == r:
			return false
		if not buildings.has(tag) and buildings.size() >= MAX_BUILDINGS:
			return false
		buildings[tag] = r
	_all_ok = false
	_baked(PackedStringArray([tag]), false)
	return true


## --- disaster fields (phase 6) ---

## Adds a field (one with the same id is replaced). False when refused: at
## MAX_FIELDS with nothing automatic left to drop.
func add_field(f: Dictionary) -> bool:
	var cf := RuinDamage.clean_field(f)
	if cf.is_empty():
		return false
	var next := RuinDamage.add_to(fields, cf)
	if not next.has(cf):
		return false
	fields = next
	dirty = true
	fields_changed.emit()
	return true


func remove_field(id: String) -> bool:
	var next: Array = []
	for f: Dictionary in fields:
		if str(f["id"]) != id:
			next.append(f)
	if next.size() == fields.size():
		return false
	fields = next
	dirty = true
	fields_changed.emit()
	return true


func _has_field(id: String) -> bool:
	for f: Dictionary in fields:
		if str(f["id"]) == id:
			return true
	return false


func field_of(id: String) -> Dictionary:
	for f: Dictionary in fields:
		if str(f["id"]) == id:
			return f
	return {}


func note_checked(id: String) -> void:
	if checked.has(id):
		return
	checked.append(id)
	if checked.size() > 400:
		checked = checked.slice(checked.size() - 400)
	dirty = true


## The houses' field records now (the runtime's). Only the blocks of houses
## whose record moved are built again.
func set_field_recs(recs: Dictionary) -> void:
	var tags := PackedStringArray()
	for t: String in recs:
		if field_recs.get(t, {}) != recs[t]:
			tags.append(t)
	for t: String in field_recs:
		if not recs.has(t):
			tags.append(t)
	if tags.is_empty():
		return
	field_recs = recs
	_all_ok = false
	_baked_rev += 1
	baked_changed.emit(tags, false)


## Every house's own record with what the passed fields did laid under it
## (damage takes the worse; the house's own date wins).
func recs_all() -> Dictionary:
	if field_recs.is_empty():
		return buildings
	if not _all_ok:
		_all = field_recs.duplicate(true)
		for t: String in buildings:
			_all[t] = RuinModel.merge_own(_all.get(t, {}), buildings[t])
		_all_ok = true
	return _all


## Paints a condition over an outline; {} erases there. A later outline lies
## over an earlier one.
func paint_region(poly: PackedVector2Array, rec: Dictionary) -> bool:
	if poly.size() < 3 or absf(_area(poly)) < MIN_REGION_M2:
		return false
	var r := RuinModel.clean(rec)
	if rec.is_empty():
		if regions.is_empty():
			return false
	elif RuinModel.is_blank(r):
		return false
	_undo.append(regions.duplicate(true))
	if _undo.size() > UNDO_MAX:
		_undo.pop_front()
	regions.append({"poly": poly.duplicate(), "rec": r})
	if regions.size() > MAX_REGIONS:
		regions = regions.slice(regions.size() - MAX_REGIONS)
	while not regions.is_empty() and (regions[0]["rec"] as Dictionary).is_empty():
		regions.pop_front()   # an eraser with nothing under it
	_baked(PackedStringArray(), true)
	return true


func can_undo_region() -> bool:
	return not _undo.is_empty()


func undo_region() -> bool:
	if _undo.is_empty():
		return false
	regions = _undo.pop_back()
	_baked(PackedStringArray(), true)
	return true


func _baked(tags: PackedStringArray, everywhere: bool) -> void:
	dirty = true
	_baked_rev += 1
	baked_changed.emit(tags, everywhere)


# -------------------------------------------------------------- reading ----

## The region record at a point: the newest outline that holds it.
func region_at(p: Vector2) -> Dictionary:
	for i in range(regions.size() - 1, -1, -1):
		var r: Dictionary = regions[i]
		if not r.has("box"):
			r["box"] = _box(r["poly"])
		if (r["box"] as Rect2).has_point(p) and Geometry2D.is_point_in_polygon(p, r["poly"]):
			return r["rec"]
	return {}


## Region and building only (the world travels as shader globals).
func own_for(tag: String, centroid: Vector2) -> Dictionary:
	var region := region_at(centroid) if not regions.is_empty() else {}
	return RuinModel.merge_own(region, recs_all().get(tag, {}))


## Anything in here that has to be baked into a mesh?
func has_own() -> bool:
	return not regions.is_empty() or not buildings.is_empty() or not field_recs.is_empty()


## Is there anything to draw at this date? False = the shipped look.
func needs_look(now_y: float) -> bool:
	return has_own() or bool(RuinModel.effective(world, {}, now_y)["any"])


## Moves when what is baked into the street moves; not for the world record.
func bake_sig() -> String:
	return "%d" % _baked_rev if has_own() else "0"


static func _area(poly: PackedVector2Array) -> float:
	var a := 0.0
	var j := poly.size() - 1
	for i in poly.size():
		a += poly[j].x * poly[i].y - poly[i].x * poly[j].y
		j = i
	return a * 0.5


static func _box(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r.grow(0.001)
