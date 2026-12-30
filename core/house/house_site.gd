class_name HouseSite
extends RefCounted

## What a house asks of the ground it stands on (pure, autoload-free):
##   * a BASEMENT (BasementBuilder), as before;
##   * a HILLSIDE lot (`building_spec.hillside`): the house is cut into a
##     slope, so its lower storey opens at ground level on the downhill side
##     and the storey above it is at ground level on the uphill side;
##   * swimming POOLS (HouseOutdoor kind "pool"): the basin dug out and the
##     ground round it made level with its rim.
## `earthworks_for(spec)` is the one StructureEarthworks spec for all three,
## and what StructureEarthworks.spec_for_record returns for a house.
##
## hillside = {uphill: "" | "-z" | "+z" | "-x" | "+x" (the side the ground is
##   higher on; "" = not on a slope), sink_m (how far the lower floor is under
##   the ground at the house's middle), cut_w (the level strip dug out along
##   the downhill wall), pad_w (the level strip at the upper floor along the
##   uphill wall; 0 = none), run (how many metres the banks take per metre)}

const KEY := "hillside"
const SIDES := ["-z", "+z", "-x", "+x"]
const OPPOSITE := {"-z": "+z", "+z": "-z", "-x": "+x", "+x": "-x"}
const SIDE_WORDS := {"": "Not on a slope", "-z": "Uphill at the back", "+z": "Uphill at the front",
	"-x": "Uphill on the left", "+x": "Uphill on the right"}
const DEFAULT_CUT_W := 3.5
const DEFAULT_PAD_W := 3.0
const DEFAULT_RUN := 1.6
const FLOOR_CLEAR_M := 0.05        ## the ground stops this far under a floor at a door
const POOL_PAD_UNDER_M := 0.08     ## the ground under a pool's paving, below its rim
const POOL_RUN := 1.2
const GARAGE_APRON_M := 1.2        ## level ground round a garage that has its own floor height
const GARAGE_RUN := 1.6            ## how gently the bank falls or rises away from it
const CACHE_MAX := 24

static var _cache: Dictionary = {}
static var _cache_order: Array = []


static func defaults() -> Dictionary:
	return {"uphill": "", "sink_m": 0.0, "cut_w": DEFAULT_CUT_W, "pad_w": DEFAULT_PAD_W, "run": DEFAULT_RUN}


static func resolve(v: Variant) -> Dictionary:
	var h := defaults()
	if v is Dictionary:
		for k: Variant in (v as Dictionary):
			h[str(k)] = (v as Dictionary)[k]
	h["uphill"] = str(h["uphill"]) if SIDES.has(str(h["uphill"])) else ""
	h["sink_m"] = clampf(float(h["sink_m"]), -3.0, 12.0)
	h["cut_w"] = clampf(float(h["cut_w"]), 0.5, 20.0)
	h["pad_w"] = clampf(float(h["pad_w"]), 0.0, 20.0)
	h["run"] = clampf(float(h["run"]), 0.3, 12.0)
	return h


static func has_hillside(spec: Dictionary) -> bool:
	return spec.get(KEY) is Dictionary and SIDES.has(str((spec[KEY] as Dictionary).get("uphill", "")))


## The strip `w` metres out from one side of a rect [x0, z0, x1, z1].
static func side_strip(r: Array, side: String, w: float) -> Array:
	var x0 := float(r[0])
	var z0 := float(r[1])
	var x1 := float(r[2])
	var z1 := float(r[3])
	match side:
		"+z":
			return [[x0, z1], [x1, z1], [x1, z1 + w], [x0, z1 + w]]
		"-z":
			return [[x0, z0 - w], [x1, z0 - w], [x1, z0], [x0, z0]]
		"+x":
			return [[x1, z0], [x1 + w, z0], [x1 + w, z1], [x1, z1]]
	return [[x0 - w, z0], [x0, z0], [x0, z1], [x0 - w, z1]]


## The middle of one side of a rect, `out` metres outside it.
static func side_point(r: Array, side: String, out: float) -> Vector2:
	var c := Vector2((float(r[0]) + float(r[2])) * 0.5, (float(r[1]) + float(r[3])) * 0.5)
	match side:
		"+z":
			return Vector2(c.x, float(r[3]) + out)
		"-z":
			return Vector2(c.x, float(r[1]) - out)
		"+x":
			return Vector2(float(r[2]) + out, c.y)
	return Vector2(float(r[0]) - out, c.y)


static func _rect_of(poly: PackedVector2Array) -> Array:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return [r.position.x, r.position.y, r.end.x, r.end.y]


static func _pairs(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for p in poly:
		out.append([p.x, p.y])
	return out


## Height of the floor the uphill door is on, over the lower floor.
static func upper_floor_m(spec: Dictionary) -> float:
	var doc: Variant = spec.get("plan")
	if doc is Dictionary and HouseDoc.count(doc) > 1:
		return HouseDoc.storey_y(doc, 1)
	return 0.0


## The earthworks of a hillside house: the opening over its footprint with the
## lower floor in it, the downhill side dug level with that floor, and the
## uphill side made level with the floor above.
static func hillside_works(spec: Dictionary) -> Dictionary:
	var h := resolve(spec.get(KEY))
	if str(h["uphill"]) == "":
		return {}
	var poly := BuildingFeatures.footprint_of(spec)
	if poly.size() < 3:
		return {}
	var lift := HouseInteriorBuilder.house_lift_m(spec)
	var r := _rect_of(poly)
	var down := str(OPPOSITE[str(h["uphill"])])
	var ew := {"on": true, "sink_m": float(h["sink_m"]), "rect": r, "poly": _pairs(poly), "hole": true,
		"floor_y": lift, "roof_y": lift + maxf(float(spec.get("height_m", 4.0)), 2.5),
		"slab": false, "walls": false, "lights": false, "berm": {}, "ramps": [],
		"cuts": [{"poly": side_strip(r, down, float(h["cut_w"])), "floor_y": lift - FLOOR_CLEAR_M, "run": float(h["run"])}],
		"pads": [], "pits": []}
	var up := upper_floor_m(spec)
	if up > 0.5 and float(h["pad_w"]) > 0.2:
		(ew["pads"] as Array).append({"poly": side_strip(r, str(h["uphill"]), float(h["pad_w"])),
			"y": lift + up - FLOOR_CLEAR_M, "run": float(h["run"])})
	return ew


## What the pools ask: {pads, pits} in the house's frame.
static func pool_works(spec: Dictionary) -> Dictionary:
	var out := {"pads": [], "pits": []}
	var doc: Variant = spec.get("plan")
	if not doc is Dictionary:
		return out
	var lift := HouseInteriorBuilder.house_lift_m(spec)
	for o: Dictionary in HouseOutdoor.list(doc):
		if not HouseOutdoor.is_pool(o):
			continue
		var top := lift + float(o.get("top_m", 0.0))
		var rim := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o) - 0.04)
		var paved := HouseOutdoor.pool_ring(o, HouseOutdoor.pool_coping(o) + HouseOutdoor.pool_apron(o))
		(out["pits"] as Array).append({"poly": _pairs(rim), "floor_y": top - HouseOutdoor.pool_depth(o) - 0.1,
			"roof_y": top})
		(out["pads"] as Array).append({"poly": _pairs(paved), "y": top - POOL_PAD_UNDER_M, "run": POOL_RUN})
	# a detached garage with a floor height of its own: the ground is made level under
	# it and a little way round it (an apron before the door, a bank falling away)
	for o: Dictionary in HouseGarage.garages(doc):
		if not HouseGarage.has_own_floor(o):
			continue
		var gp := HouseGeo.ccw(HouseOutdoor.poly_of(o))
		var grown: Array = Geometry2D.offset_polygon(gp, GARAGE_APRON_M, Geometry2D.JOIN_MITER)
		if grown.is_empty():
			continue
		(out["pads"] as Array).append({"poly": _pairs(grown[0]),
			"y": lift + HouseGarage.floor_y(o, 0.0) - HouseGarage.DETACHED_RISE, "run": GARAGE_RUN})
	# retaining walls: the ground level before them and behind them
	for pd: Dictionary in HouseBarriers.works(doc, HouseOutdoor.floor_step(spec)):
		(out["pads"] as Array).append({"poly": _pairs(pd["poly"]), "y": lift + float(pd["y"]), "run": float(pd["run"])})
	# a crawlspace under part of the house: the ground opened over it
	var crawl := HouseCrawlspace.pit(spec)
	if not crawl.is_empty():
		(out["pits"] as Array).append(crawl)
	return out


## The StructureEarthworks spec a house's design asks for; {} = none.
static func earthworks_for(spec: Dictionary) -> Dictionary:
	var doc: Variant = spec.get("plan")
	var key := hash([spec.get(KEY), spec.get(BasementBuilder.KEY), spec.get(HouseCrawlspace.KEY), spec.get("footprint"), spec.get("height_m"),
		spec.get("base_y_offset_m"), spec.get("width_m"), spec.get("depth_m"), spec.get("wing"),
		(doc as Dictionary).get("outdoor") if doc is Dictionary else null,
		(doc as Dictionary).get("barriers") if doc is Dictionary else null,
		HouseDoc.count(doc) if doc is Dictionary else 0, upper_floor_m(spec)])
	if _cache.has(key):
		return _cache[key]
	var out := _earthworks(spec)
	_cache[key] = out
	_cache_order.append(key)
	while _cache_order.size() > CACHE_MAX:
		_cache.erase(_cache_order.pop_front())
	return out


static func _earthworks(spec: Dictionary) -> Dictionary:
	var base := {}
	if BasementBuilder.has_basement(spec):
		base = BasementBuilder.earthworks_for_building(spec).duplicate(true)
	elif has_hillside(spec):
		base = hillside_works(spec)
	var pools := pool_works(spec)
	if base.is_empty() and (pools["pits"] as Array).is_empty() and (pools["pads"] as Array).is_empty():
		return {}
	if base.is_empty():
		var poly := BuildingFeatures.footprint_of(spec)
		base = {"on": true, "sink_m": 0.0, "rect": _rect_of(poly) if poly.size() >= 3 else [-4.0, -4.0, 4.0, 4.0],
			"hole": false, "floor_y": 0.0, "roof_y": 3.0, "lights": false}
	var pads: Array = (base.get("pads", []) as Array).duplicate()
	pads.append_array(pools["pads"])
	var pits: Array = (base.get("pits", []) as Array).duplicate()
	pits.append_array(pools["pits"])
	base["pads"] = pads
	base["pits"] = pits
	return StructureEarthworks.resolve(base)


## Reads a slope off the ground: `ground` is Callable(Vector2 house-local) ->
## the ground's height over where the lower floor stands with NO sink (NAN =
## unknown). Returns {ok, uphill, sink_m, rise_m, note}: which side is
## uphill, how far the house should sink so its lower floor meets the ground
## on the downhill side, and how far the ground climbs across it.
static func fit(spec: Dictionary, ground: Callable) -> Dictionary:
	var poly := BuildingFeatures.footprint_of(spec)
	if poly.size() < 3 or not ground.is_valid():
		return {"ok": false}
	var r := _rect_of(poly)
	var best := ""
	var hi := -INF
	var heights := {}
	for side: String in SIDES:
		var sum := 0.0
		var n := 0
		for t: float in [0.25, 0.5, 0.75]:
			var a := side_point(r, side, 1.5)
			# along the side
			if side.ends_with("z"):
				a.x = lerpf(float(r[0]), float(r[2]), t)
			else:
				a.y = lerpf(float(r[1]), float(r[3]), t)
			var g := float(ground.call(a))
			if not is_nan(g):
				sum += g
				n += 1
		if n == 0:
			return {"ok": false}
		heights[side] = sum / float(n)
		if float(heights[side]) > hi:
			hi = float(heights[side])
			best = side
	var lo := float(heights[OPPOSITE[best]])
	var rise := hi - lo
	if rise < 0.6:
		return {"ok": true, "uphill": "", "sink_m": 0.0, "rise_m": rise,
			"note": "The ground is nearly level here (%.1f m across the house)." % rise}
	var up := upper_floor_m(spec)
	var note := "The ground climbs %.1f m across the house." % rise
	if up > 0.5:
		note += " The upper floor is %.1f m up, so the uphill ground is %s it." % [up,
			"level with" if absf(rise - up) < 0.4 else ("%.1f m above" % (rise - up) if rise > up else "%.1f m below" % (up - rise))]
	# lo = the downhill ground over the unsunk floor (negative: it lies lower)
	return {"ok": true, "uphill": best, "sink_m": -lo + FLOOR_CLEAR_M, "rise_m": rise, "note": note}
