class_name SiteBlueprint
extends RefCounted

## A whole working site as a preset any world can add (F-041 P15): a design
## file (core/simkit/designs/<name>.json, the same file a year run assesses)
## with its world block (twins, PV racks, props, spaces, chores). Pure: what a
## blueprint is, what goes in which part of the build order, how big it is and
## the record a world keeps of it. Putting one INTO a world is
## SiteBlueprintApplier.add_blueprint.
##
## A blueprint added to a world brings its graph (every id prefixed, so
## nothing clashes with the world's), its kits and its people, never vehicles,
## a gate, a cargo container or an arrive schedule: those are the opening's.

const Site := preload("res://core/simkit/simkit_site.gd")

const CAT_POWER := "power"
const CAT_SHELTER := "shelter"
const CAT_WATER := "water"
const CAT_FOOD := "food"
const CAT_OTHER := "other"

const MODE_CREW := "crew"        # every kit packed where it stands, queued for the crew
const MODE_INSTANT := "instant"  # everything stands at once

## Shipped blueprints. `design` names a file under core/simkit/designs/.
const PRESETS := [
	{"id": "closed_loop_v12", "design": "bombay_ten_v12", "label": "Closed Loop Ten (v12)",
		"blurb": "Ten people living off what the site makes: twelve greenhouse domes, two 8 kW arrays, rain to a cistern, biogas, biochar and plastic recycling. Proven for a year in the desert.",
		"people": 10},
]

## The world file a site's added blueprints are listed in (WorldPaths kind).
const WORLD_KIND := "site_blueprints"
## Record keys of a blueprint add (see `record`).
const RECORD_KEYS := ["id", "preset", "origin", "yaw", "layout", "item_ids", "prop_ids", "mode",
	"prefix", "added_h"]

## Keys of a design's world block the opening owns, not a blueprint.
const OPENING_KEYS := ["vehicles", "gate", "container", "player", "time_scale", "start_hour"]


static func presets() -> Array:
	return PRESETS.duplicate(true)


static func preset(id: String) -> Dictionary:
	for p: Dictionary in PRESETS:
		if str(p["id"]) == id:
			return p.duplicate(true)
	return {}


## The preset's design file, parsed ({} when missing).
static func load_preset_design(id: String) -> Dictionary:
	var p := preset(id)
	if p.is_empty():
		return {}
	return Site.load_design(str(p["design"]))


## The design made ready to add to a world: the opening's parts dropped, the
## world's date, environment and labour rule kept, every graph id prefixed,
## people living at `origin` (world xz). opts (P16):
##   layout    a BlueprintLayout record: the greenhouses on a ring / rows / a
##             cluster instead of where the design drew them
##   turn_deg  the whole blueprint turned about its origin (like a prop's yaw)
##   blocked   Callable(offset: Vector2, reach: float) -> bool in the design's
##             own frame: where the world is in the way of a layout spot
static func design_for_add(design: Dictionary, prefix: String, origin: Vector2, opts: Dictionary = {}) -> Dictionary:
	var d: Dictionary = design.duplicate(true)
	if opts.has("layout"):
		d = BlueprintLayout.apply(d, opts["layout"], opts.get("blocked", Callable()))["design"]
	var world: Dictionary = d.get("world", {})
	for k in OPENING_KEYS:
		world.erase(k)
	# With no vehicles to sleep in, the people's sleep and kitchen areas are
	# tagged after all.
	world.erase("skip_area_spaces")
	d["world"] = world
	d["_id_prefix"] = prefix
	d["_keep_environment"] = true
	d["_keep_date"] = true
	d["_keep_ledger"] = true
	d["_origin"] = origin
	d["_turn_deg"] = float(opts.get("turn_deg", 0.0))
	return d


## The prefix of the n-th blueprint added to a world ("bp1_", "bp2_", ...).
static func prefix_for(records: Array) -> String:
	var used := {}
	for r in records:
		used[str((r as Dictionary).get("prefix", ""))] = true
	var n := 1
	while used.has("bp%d_" % n):
		n += 1
	return "bp%d_" % n


## Which part of the build a twin is: its own `category`, a dome over it is
## food, else the queue's word rule over its model and name.
static func twin_category(tw: Dictionary, item_type: String, specs: Dictionary) -> String:
	var explicit := str(tw.get("category", ""))
	if SiteBuildQueue.CATEGORIES.has(explicit):
		return explicit
	if tw.has("with_dome"):
		return CAT_FOOD
	if item_type in ["panel", "battery", "controller", "wind", "hydro"]:
		return CAT_POWER
	return SiteBuildQueue.category_of({"model_id": str(tw.get("model", specs.get("model_id", ""))),
		"label": str(specs.get("name", tw.get("node", "")))})


## Which part of the build a plain prop is.
static func prop_category(pr: Dictionary) -> String:
	var explicit := str(pr.get("category", ""))
	if SiteBuildQueue.CATEGORIES.has(explicit):
		return explicit
	if pr.has("space"):
		var sp := str(pr["space"])
		if sp in ["kitchen", "dining"]:
			return CAT_FOOD
		if sp in ["sleep", "quiet"]:
			return CAT_SHELTER
		if sp in ["restroom", "shower", "water_point"]:
			return CAT_WATER
	return SiteBuildQueue.category_of({"model_id": str(pr.get("model", "")), "label": str(pr.get("label", ""))})


## Kits in build order: power, shelter, water, food, other; placing order
## kept inside a part.
static func order(kits: Array) -> Array:
	var tagged: Array = []
	for i in kits.size():
		var k: Dictionary = kits[i]
		var r := SiteBuildQueue.CATEGORIES.find(str(k.get("cat", CAT_OTHER)))
		if r < 0:
			r = SiteBuildQueue.CATEGORIES.size() - 1
		tagged.append([r, i, k])
	tagged.sort_custom(func(a, b) -> bool:
		if int(a[0]) != int(b[0]):
			return int(a[0]) < int(b[0])
		return int(a[1]) < int(b[1]))
	var out: Array = []
	for t in tagged:
		out.append(t[2])
	return out


## Where everything of the world block stands, metres east / south of the
## origin, grown by each thing's reach: a Rect2 (size 0 when there is nothing).
static func footprint(design: Dictionary) -> Rect2:
	var pts: Array = []   # [Vector2, reach]
	var world: Dictionary = design.get("world", {})
	var counts := _node_counts(design)
	for tw: Dictionary in (world.get("twins", []) as Array):
		var n := int(counts.get(str(tw.get("node", "")), 0))
		var reach := 10.5 if tw.has("with_dome") else 4.0
		for i in n:
			var o: Array = SiteBlueprintApplier.twin_offset(tw, i)
			pts.append([Vector2(float(o[0]), float(o[1])), reach])
	for pv: Dictionary in (world.get("pv", []) as Array):
		var a: Array = pv.get("at", [0, 0])
		var cols := int(pv.get("cols", 9))
		pts.append([Vector2(float(a[0]), float(a[1])), maxf(6.0, float(cols) * 0.55 + 1.0)])
	for pr: Dictionary in (world.get("props", []) as Array):
		var a2: Array = pr.get("at", [0, 0])
		pts.append([Vector2(float(a2[0]), float(a2[1])), 4.0])
	for s: Dictionary in (design.get("spaces", []) as Array):
		var a3: Array = s.get("at", [0, 0])
		var sz: Array = s.get("size", [4, 4])
		pts.append([Vector2(float(a3[0]), float(a3[1])), maxf(float(sz[0]), float(sz[1])) * 0.5])
	if pts.is_empty():
		return Rect2()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in pts:
		var v: Vector2 = p[0]
		var r := float(p[1])
		lo = Vector2(minf(lo.x, v.x - r), minf(lo.y, v.y - r))
		hi = Vector2(maxf(hi.x, v.x + r), maxf(hi.y, v.y + r))
	return Rect2(lo, hi - lo)


## How many kits a design places (twins, a dome over each domed twin, racks,
## props).
static func kit_count(design: Dictionary) -> int:
	var world: Dictionary = design.get("world", {})
	var counts := _node_counts(design)
	var n := 0
	for tw: Dictionary in (world.get("twins", []) as Array):
		var c := int(counts.get(str(tw.get("node", "")), 0))   # a twin of no node places nothing
		n += c * (2 if tw.has("with_dome") else 1)
	n += (world.get("pv", []) as Array).size()
	n += (world.get("props", []) as Array).size()
	return n


static func _node_counts(design: Dictionary) -> Dictionary:
	var out := {}
	for nd: Dictionary in (design.get("nodes", []) as Array):
		out[str(nd.get("id", ""))] = maxi(int(nd.get("count", 1)), 1)
	return out


## One line of a world's blueprint list.
static func record(id: String, preset_id: String, origin: Vector2, mode: String, prefix: String,
		item_ids: Array, prop_ids: Array, added_h: float, yaw: float = 0.0, layout: Variant = {}) -> Dictionary:
	return {"id": id, "preset": preset_id, "origin": [origin.x, origin.y], "yaw": yaw,
		"layout": BlueprintLayout.resolve(layout), "item_ids": item_ids.duplicate(), "prop_ids": prop_ids.duplicate(),
		"mode": mode, "prefix": prefix, "added_h": added_h}


## A world's blueprint list from its file's parsed JSON (bad entries dropped).
static func normalize_records(parsed: Variant) -> Array:
	var out: Array = []
	var list: Array = []
	if parsed is Dictionary:
		list = (parsed as Dictionary).get("blueprints", [])
	elif parsed is Array:
		list = parsed
	for r in list:
		if not (r is Dictionary):
			continue
		var d: Dictionary = r
		if str(d.get("id", "")).is_empty() or preset(str(d.get("preset", ""))).is_empty():
			continue
		var o: Array = d.get("origin", [0, 0]) if d.get("origin") is Array else [0, 0]
		var mode := str(d.get("mode", MODE_CREW))
		if not (mode in [MODE_CREW, MODE_INSTANT]):
			mode = MODE_CREW
		out.append({"id": str(d["id"]), "preset": str(d["preset"]),
			"origin": [float(o[0]) if o.size() > 0 else 0.0, float(o[1]) if o.size() > 1 else 0.0],
			"yaw": float(d.get("yaw", 0.0)), "layout": BlueprintLayout.resolve(d.get("layout")),
			"item_ids": (d.get("item_ids", []) as Array).duplicate() if d.get("item_ids") is Array else [],
			"prop_ids": (d.get("prop_ids", []) as Array).duplicate() if d.get("prop_ids") is Array else [],
			"mode": mode, "prefix": str(d.get("prefix", "")), "added_h": float(d.get("added_h", 0.0))})
	return out


static func path_for(lat: float, lon: float) -> String:
	return WorldPaths.site_file(WORLD_KIND, lat, lon, "json")


static func load_records(file_path: String) -> Array:
	if not FileAccess.file_exists(file_path):
		return []
	return normalize_records(JSON.parse_string(FileAccess.get_file_as_string(file_path)))


static func save_records(file_path: String, records: Array) -> bool:
	DirAccess.make_dir_recursive_absolute(file_path.get_base_dir())
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"v": 1, "blueprints": records}, "\t"))
	return true
