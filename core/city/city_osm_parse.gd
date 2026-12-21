class_name CityOsmParse
extends RefCounted

## The two extra OSM packs of the city work (F-058 phase 1), pure: what is asked
## of Overpass and what is kept of the answer. The v6 vector cache
## (BuildingService) leaves these out and is never touched.
##
##   streets  over the OSM square: ramps (`highway=*_link`), street lamps, poles,
##            local power lines, crossings, stop / give way signs, signals,
##            pitches, rail.
##   grid     over the world square: transmission lines, their towers and
##            poles, substations.
##
## A pack: {v, kind, unix, <way lists>, <node tables>}.
##   way list    [{id: int, points: PackedVector2Array, tags: Dictionary}]
##   node table  {id: PackedInt64Array, xy: PackedVector2Array, tags: {index: Dictionary}}
##               (a city has tens of thousands of lamps: one dictionary each is too many)
## Local metres about the map's centre, +X east, +Z south, worked out exactly as
## BuildingService does it, so a ramp ends ON the road vertex it leaves.

const STREETS := "streets"
const GRID := "grid"
const VERSIONS := {STREETS: 1, GRID: 1}

const WAY_LISTS := {
	STREETS: ["links", "minor_lines", "pitches", "rail"],
	GRID: ["lines", "substations"],
}
const NODE_TABLES := {
	STREETS: ["lamps", "poles", "junctions"],
	GRID: ["towers"],
}
const MAX_WAYS := 20000
const MAX_NODES := 80000

const LINK_CLASSES := ["motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link"]
const JUNCTION_KINDS := ["crossing", "stop", "give_way", "traffic_signals"]
const TOWER_KINDS := ["tower", "pole", "portal", "terminal"]

## The tags kept, by list or table; everything else is dropped.
const KEEP := {
	"links": ["highway", "oneway", "lanes", "width", "maxspeed", "surface", "bridge", "tunnel", "layer",
		"access", "motor_vehicle", "ref", "name", "junction", "destination", "lit"],
	"minor_lines": ["power", "voltage", "cables", "circuits", "location"],
	"pitches": ["leisure", "sport", "surface", "name", "hoops", "lit", "fence_type", "barrier"],
	"rail": ["railway", "bridge", "tunnel", "layer", "gauge", "electrified", "service", "usage", "tracks"],
	"lines": ["power", "voltage", "cables", "circuits", "wires", "name", "ref", "operator", "frequency", "location"],
	"substations": ["power", "voltage", "substation", "name", "ref", "operator", "location"],
	"lamps": ["support", "lamp_mount", "light:count", "height", "light:direction", "power"],
	"poles": ["material", "height", "transformer", "power"],
	"junctions": ["highway", "crossing", "crossing:markings", "crossing:signals", "direction", "stop",
		"traffic_signals:direction"],
	"towers": ["power", "design", "material", "height", "structure", "line_attachment"],
}


## The Overpass request (machine text: never translated).
static func query(kind: String, bbox: Dictionary) -> String:
	var b := "(%f,%f,%f,%f)" % [float(bbox["south"]), float(bbox["west"]), float(bbox["north"]), float(bbox["east"])]
	if kind == GRID:
		return ('[out:json][timeout:90];way["power"="line"]' + b + '->.l;.l out tags geom qt;'
			+ '(node(w.l)["power"~"^(tower|pole|portal|terminal)$"];node["power"="tower"]' + b + ';);out qt;'
			+ '(way["power"="substation"]' + b + ';relation["power"="substation"]' + b + ';);out tags geom qt;')
	return ('[out:json][timeout:90];('
		+ 'way["highway"~"^(motorway|trunk|primary|secondary|tertiary)_link$"]' + b + ';'
		+ 'way["power"="minor_line"]' + b + ';'
		+ 'way["leisure"="pitch"]' + b + ';relation["leisure"="pitch"]' + b + ';'
		+ 'way["railway"="rail"]' + b + ';);out tags geom qt;'
		+ '(node["highway"~"^(street_lamp|crossing|stop|give_way|traffic_signals)$"]' + b + ';'
		+ 'node["power"="pole"]' + b + ';);out qt;')


static func empty_pack(kind: String) -> Dictionary:
	var p := {"v": int(VERSIONS.get(kind, 0)), "kind": kind, "unix": 0}
	for l: String in WAY_LISTS.get(kind, []):
		p[l] = []
	for t: String in NODE_TABLES.get(kind, []):
		p[t] = {"id": PackedInt64Array(), "xy": PackedVector2Array(), "tags": {}}
	return p


## {ok, reason, pack}. An answer that carries a `remark` is one Overpass gave up
## on half way: a failure, never a town with nothing in it.
static func parse(kind: String, doc: Variant, clat: float, clon: float) -> Dictionary:
	if not (doc is Dictionary) or not ((doc as Dictionary).get("elements") is Array) or not VERSIONS.has(kind):
		return {"ok": false, "reason": "unreadable", "pack": {}}
	if not str((doc as Dictionary).get("remark", "")).is_empty():
		return {"ok": false, "reason": "timeout", "pack": {}}
	var ways := {}
	for l: String in WAY_LISTS[kind]:
		ways[l] = []
	var nodes := {}   # table -> [ids, xy, tags]; plain Arrays while it grows
	for t: String in NODE_TABLES[kind]:
		nodes[t] = [[], [], {}]
	var seen := {}
	for el: Variant in (doc as Dictionary)["elements"]:
		if not (el is Dictionary):
			continue
		var e: Dictionary = el
		var tags: Dictionary = e["tags"] if e.get("tags") is Dictionary else {}
		var id := int(e.get("id", 0))
		match str(e.get("type", "")):
			"node":
				if tags.is_empty() or seen.has(id) or not (e.has("lat") and e.has("lon")):
					continue
				seen[id] = true
				var at := local_m(float(e["lat"]), float(e["lon"]), clat, clon)
				for t: String in _tables_of(kind, tags):
					var rec: Array = nodes[t]
					if (rec[0] as Array).size() >= MAX_NODES:
						continue
					var kept := _kept(tags, t)
					if not kept.is_empty():
						(rec[2] as Dictionary)[(rec[0] as Array).size()] = kept
					(rec[0] as Array).append(id)
					(rec[1] as Array).append(at)
			"way":
				var list := _list_of(kind, tags)
				if list.is_empty() or (ways[list] as Array).size() >= MAX_WAYS:
					continue
				var pts := _geometry(e.get("geometry"), clat, clon)
				if pts.size() >= 2:
					(ways[list] as Array).append({"id": id, "points": pts, "tags": _kept(tags, list)})
			"relation":
				var rl := _list_of(kind, tags)
				if rl.is_empty() or not (e.get("members") is Array):
					continue
				for m: Variant in e["members"]:
					if not (m is Dictionary) or not (str((m as Dictionary).get("role", "outer")) in ["outer", ""]):
						continue
					var ring := _geometry((m as Dictionary).get("geometry"), clat, clon)
					if ring.size() >= 4 and ring[0].is_equal_approx(ring[ring.size() - 1]) \
							and (ways[rl] as Array).size() < MAX_WAYS:
						(ways[rl] as Array).append({"id": id, "points": ring, "tags": _kept(tags, rl)})
	var pack := empty_pack(kind)
	for l: String in ways:
		pack[l] = ways[l]
	for t: String in nodes:
		pack[t] = {"id": PackedInt64Array(nodes[t][0]), "xy": PackedVector2Array(nodes[t][1]), "tags": nodes[t][2]}
	return {"ok": true, "reason": "", "pack": pack}


## BuildingService's own path: the coordinates pass through a Vector2 there, and
## that rounding (centimetres) must be the same here or a ramp misses its road.
static func local_m(lat: float, lon: float, clat: float, clon: float) -> Vector2:
	var ll := Vector2(lon, lat)
	return GeoMath.lonlat_to_local_m(ll.y, ll.x, clat, clon)


static func is_pack(v: Variant, kind: String) -> bool:
	if not (v is Dictionary) or str((v as Dictionary).get("kind", "")) != kind \
			or int((v as Dictionary).get("v", -1)) != int(VERSIONS.get(kind, -2)):
		return false
	for l: String in WAY_LISTS[kind]:
		if not ((v as Dictionary).get(l) is Array):
			return false
	for t: String in NODE_TABLES[kind]:
		var tb: Variant = (v as Dictionary).get(t)
		if not (tb is Dictionary) or not ((tb as Dictionary).get("xy") is PackedVector2Array) \
				or not ((tb as Dictionary).get("id") is PackedInt64Array):
			return false
	return true


static func count(pack: Dictionary, list: String) -> int:
	var v: Variant = pack.get(list)
	if v is Array:
		return (v as Array).size()
	if v is Dictionary and (v as Dictionary).get("xy") is PackedVector2Array:
		return ((v as Dictionary)["xy"] as PackedVector2Array).size()
	return 0


## "links 12, minor_lines 3, …" (for the log: counts only).
static func summary(pack: Dictionary) -> String:
	var parts := PackedStringArray()
	var kind := str(pack.get("kind", ""))
	for l: String in (WAY_LISTS.get(kind, []) as Array) + (NODE_TABLES.get(kind, []) as Array):
		parts.append("%s %d" % [l, count(pack, l)])
	return ", ".join(parts)


static func _tables_of(kind: String, tags: Dictionary) -> Array:
	var pw := str(tags.get("power", ""))
	if kind == GRID:
		return ["towers"] if TOWER_KINDS.has(pw) else []
	var out: Array = []
	var hw := str(tags.get("highway", ""))
	if hw == "street_lamp":
		out.append("lamps")
	elif JUNCTION_KINDS.has(hw):
		out.append("junctions")
	if pw == "pole":
		out.append("poles")   # one node may be a pole that carries a lamp
	return out


static func _list_of(kind: String, tags: Dictionary) -> String:
	var pw := str(tags.get("power", ""))
	if kind == GRID:
		return "lines" if pw == "line" else ("substations" if pw == "substation" else "")
	if LINK_CLASSES.has(str(tags.get("highway", ""))):
		return "links"
	if pw == "minor_line":
		return "minor_lines"
	if str(tags.get("leisure", "")) == "pitch":
		return "pitches"
	return "rail" if str(tags.get("railway", "")) == "rail" else ""


static func _kept(tags: Dictionary, list: String) -> Dictionary:
	var out := {}
	for k: String in KEEP[list]:
		if tags.has(k):
			out[k] = str(tags[k]).left(120)
	return out


static func _geometry(g: Variant, clat: float, clon: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if g is Array:
		for p: Variant in g:
			if p is Dictionary and (p as Dictionary).has("lat") and (p as Dictionary).has("lon"):
				out.append(local_m(float(p["lat"]), float(p["lon"]), clat, clon))
	return out
