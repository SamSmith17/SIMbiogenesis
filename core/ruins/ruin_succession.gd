class_name RuinSuccession
extends RefCounted

## Ruins and reclamation (F-045 Phase 4b), the PURE half: where plants and rubble
## stand on a ruined street, and when each one is born. Everything is a function
## of the records, a seed and the houses and roads handed in: the same input gives
## the same points (no randf), nothing is stored, and the years only decide how
## many of the sorted records are shown (RuinSuccessionRuntime).
##
## A record's `birth` is in the group's own time: for the WORLD group the years
## since the place was left (the shaders' growth_year is the ruin's years), for the
## OWN group (a painted region, a house with a date of its own) the calendar year
## less YEAR_REF, so a house left in 1990 has plants born from 1990 + their delay.
##
## Look only. Nothing in the simulation reads any of it.

const ROOT_NAME := "RuinSuccession"
const RUBBLE_ROOT := "RuinRubble"
const GROUP_WORLD := 0
const GROUP_OWN := 1
const KIND_GRASS := 0
const KIND_SHRUB := 1
const KIND_TREE := 2
const WHERE_RIM := 0
const WHERE_INSIDE := 1
const WHERE_ROAD_EDGE := 2
const WHERE_ROAD_MIDDLE := 3

## How much of the candidates stay, by verdancy in four steps (more verdancy
## only ADDS points: the same hash decides).
const KEEP := [0.15, 0.4, 0.7, 1.0]
## Plants inside a footprint wait for the roof to be gone (RuinModel's ROOF_A/B
## for a shingle roof put it at about 55 years).
const INSIDE_FROM_Y := 40.0
const INSIDE_ROOF_Y := 55.0
const RIM_STEP_M := 3.2
const ROAD_STEP_M := 4.0
const MIDDLE_STEP_M := 7.0
const GRASS_CHUNK_M := 96.0
const WOODY_CHUNK_M := 256.0
const RUBBLE_CHUNK_M := 256.0
## Rubble shows when roof_loss + wall_loss passes these (the first is the plan's 0.3).
const RUBBLE_LEVELS := [0.3, 0.5, 0.8, 1.1]
## A shown plant count is moved when the age moves by this much.
const BORN_STEP := 0.25   ## (the plan's step; the runtime re-counts every COUNT_STEP, 0.05)
const TUFT_GROW_YEARS := 1.4

## Trees that come first on bare ground, and shrubs; the runtime keeps the ones
## the site's climate allows (VegSpeciesRegistry.species_allowed_at).
const PIONEER_TREES := ["birch", "alder", "aspen", "black_locust", "cottonwood", "red_maple",
	"black_cherry", "white_ash", "elm", "acacia"]
const PIONEER_SHRUBS := ["blackberry", "multiflora_rose", "sumac", "buckthorn", "salal", "spicebush"]
## Years to full size when the catalogue has none for a species.
const DEFAULT_TREE_YEARS := 15.0
const DEFAULT_SHRUB_YEARS := 4.0
const TREE_LIFE_YEARS := 400.0


## A deterministic 0..1 number from three integers.
static func h01(a: int, b: int, c: int) -> float:
	var x: int = (a * 0x9E3779B1 + b * 0x85EBCA6B + c * 0xC2B2AE35 + 0x27D4EB2F) & 0xFFFFFFFF
	x = (x ^ (x >> 15)) & 0xFFFFFFFF
	x = (x * 0x2C1B3C6D) & 0xFFFFFFFF
	x = (x ^ (x >> 12)) & 0xFFFFFFFF
	x = (x * 0x297A2D39) & 0xFFFFFFFF
	x = (x ^ (x >> 15)) & 0xFFFFFFFF
	return float(x) / 4294967296.0


static func verdancy_step(v: float) -> int:
	return clampi(roundi(clampf(v, 0.0, 1.0) * 3.0), 0, 3)


static func keep_share(step: int) -> float:
	return float(KEEP[clampi(step, 0, 3)])


## What a candidate is (by where it stands and a 0..1 draw).
static func kind_for(where: int, r: float) -> int:
	match where:
		WHERE_INSIDE:
			return KIND_GRASS if r < 0.4 else (KIND_SHRUB if r < 0.75 else KIND_TREE)
		WHERE_ROAD_MIDDLE:
			return KIND_GRASS if r < 0.88 else KIND_SHRUB
		WHERE_ROAD_EDGE:
			return KIND_GRASS if r < 0.72 else (KIND_SHRUB if r < 0.94 else KIND_TREE)
	return KIND_GRASS if r < 0.7 else (KIND_SHRUB if r < 0.92 else KIND_TREE)


## Years after the place was left when a plant of this kind is born (it then
## grows from a seedling). Grass 1-4, shrubs 4-12, pioneer trees 8-25; inside a
## footprint all wait for the roof (40+); a road's middle is slower.
static func delay_for(kind: int, where: int, r: float) -> float:
	var d := 0.0
	match kind:
		KIND_GRASS:
			d = 1.0 + 3.0 * r
		KIND_SHRUB:
			d = 4.0 + 8.0 * r
		_:
			d = 8.0 + 17.0 * r
	if where == WHERE_ROAD_MIDDLE:
		d += 4.0 + 10.0 * r
	elif where == WHERE_INSIDE:
		d = maxf(d, INSIDE_ROOF_Y - 15.0 + 20.0 * r) + (0.0 if kind == KIND_GRASS else 6.0 * r)
		d = maxf(d, INSIDE_FROM_Y + 3.0 * r)
	return d


## How many of the births (ascending) are at or before `age`: the records to show.
static func born_count(births: PackedFloat32Array, age: float) -> int:
	var lo := 0
	var hi := births.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if births[mid] <= age:
			lo = mid + 1
		else:
			hi = mid
	return lo


static func is_ascending(births: PackedFloat32Array) -> bool:
	for i in range(1, births.size()):
		if births[i] < births[i - 1]:
			return false
	return true


## The year a ruin's roof and walls have lost `level` (RuinModel's rules, for a
## house of this material), by bisection. -1 when it never does.
static func rubble_year(level: float, mat: int) -> float:
	var lo := 0.0
	var hi := RuinModel.YEARS_MAX
	if _loss(hi, mat) < level:
		return -1.0
	for i in 28:
		var mid := (lo + hi) * 0.5
		if _loss(mid, mat) >= level:
			hi = mid
		else:
			lo = mid
	return hi


static func _loss(years: float, mat: int) -> float:
	var c := RuinModel.channels(years, 0.5, 1.0, 0.5, mat, 0.5, {}, RuinModel.RoofClass.SHINGLE)
	return float(c["roof_loss"]) + float(c["wall_loss"])


## One house's place in time: {skip, group, base, verd, pace}. `base` is added to
## its births (0 for the world group). `own` = the region's record under the
## building's own (RuinModel.merge_own).
static func house_info(world: Dictionary, own: Dictionary, now_y: float) -> Dictionary:
	if RuinModel.is_blank(own) or not (own.has("years") or own.has("abandoned_y")):
		var world_on := bool(world.get("on", false))
		var v := float(own.get("verdancy", world.get("verdancy", 0.5)))
		# (The world's pace is in the age the group follows, age_for.)
		return {"skip": not world_on, "group": GROUP_WORLD, "base": 0.0,
			"verd": float(world.get("verdancy", 0.5)) if RuinModel.is_blank(own) else v, "pace": 1.0}
	if bool(own.get("keep", false)):
		return {"skip": true, "group": GROUP_OWN, "base": 0.0, "verd": 0.0, "pace": 1.0}
	var mode := str(own.get("mode", "years" if own.has("years") else "date"))
	var left := 0.0
	if mode == "date" and own.has("abandoned_y"):
		left = float(own["abandoned_y"])
	else:
		left = now_y - float(own.get("years", 0.0))
	return {"skip": false, "group": GROUP_OWN, "base": left - RuinModel.YEAR_REF,
		"verd": float(own.get("verdancy", world.get("verdancy", 0.5))),
		"pace": clampf(float(own.get("pace", world.get("pace", 1.0))), RuinModel.PACE_MIN, RuinModel.PACE_MAX)}


static func _own_at(regions: Array, recs: Dictionary, tag: String, p: Vector2) -> Dictionary:
	var region := {}
	for i in range(regions.size() - 1, -1, -1):
		var poly: PackedVector2Array = regions[i]["poly"]
		if Geometry2D.is_point_in_polygon(p, poly):
			region = regions[i]["rec"]
			break
	return RuinModel.merge_own(region, recs.get(tag, {}))


## Everything that stands: input
##   houses, roads (the loader's OSM arrays), regions [{poly, rec}], recs {tag: rec},
##   world (the world record), now_y, centre (Vector2), radius, seed,
##   caps {woody, grass, rubble}, trees / shrubs (species lists), excl (an
##   VegExclusionBuilder.ExclusionIndex or null: no plant on a building, none in water)
## Output {woody, grass, rubble: Arrays of records sorted by birth, n_houses}.
## A record: {x, z, birth, r, kind, group, sp?, size?}.
static func generate(inp: Dictionary) -> Dictionary:
	var centre: Vector2 = inp["centre"]
	var radius := float(inp["radius"])
	var world: Dictionary = inp["world"]
	var now_y := float(inp["now_y"])
	var regions: Array = inp.get("regions", [])
	var recs: Dictionary = inp.get("recs", {})
	var seed_i := int(inp.get("seed", 0))
	var excl: Variant = inp.get("excl")
	var trees: PackedStringArray = inp.get("trees", PackedStringArray())
	var shrubs: PackedStringArray = inp.get("shrubs", PackedStringArray())
	var overgrowth := bool(world.get("overgrowth", true))
	var rubble_on := bool(world.get("rubble", true))
	var woody: Array = []
	var grass: Array = []
	var rubble: Array = []
	var n_houses := 0
	var rr := radius * radius
	for b: Variant in inp.get("houses", []):
		if not (b is Dictionary):
			continue
		var pts: PackedVector2Array = (b as Dictionary).get("points", PackedVector2Array())
		if pts.size() < 3:
			continue
		var bb := Rect2(pts[0], Vector2.ZERO)
		for q in pts:
			bb = bb.expand(q)
		var c := bb.get_center()
		if c.distance_squared_to(centre) > rr:
			continue
		var tag := BuildingBuilder.building_tag(pts)
		var own := _own_at(regions, recs, tag, BuildingBuilder.poly_centroid(pts))
		var info := house_info(world, own, now_y)
		if bool(info["skip"]):
			continue
		n_houses += 1
		var hi := int(roundf(c.x * 4.0))
		var hj := int(roundf(c.y * 4.0))
		var grp := int(info["group"])
		var base := float(info["base"])
		var pace := float(info["pace"])
		var keep := keep_share(verdancy_step(float(info["verd"])))
		var area := absf(_area(pts))
		if overgrowth:
			_house_plants(pts, bb, area, hi, hj, seed_i, keep, grp, base, pace, centre, excl, trees, shrubs, woody, grass)
		if rubble_on:
			_house_rubble(pts, bb, area, hi, hj, seed_i, grp, base, pace, centre, excl, rubble)
	if overgrowth:
		_roads(inp, regions, recs, now_y, world, centre, rr, seed_i, excl, trees, shrubs, woody, grass)
	var caps: Dictionary = inp.get("caps", {})
	woody = _cap(woody, int(caps.get("woody", 6000)))
	grass = _cap(grass, int(caps.get("grass", 20000)))
	rubble = _cap(rubble, int(caps.get("rubble", 4000)))
	for arr: Array in [woody, grass, rubble]:
		arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["birth"]) < float(b["birth"]))
	return {"woody": woody, "grass": grass, "rubble": rubble, "n_houses": n_houses}


static func _area(pts: PackedVector2Array) -> float:
	var a := 0.0
	var j := pts.size() - 1
	for i in pts.size():
		a += (pts[j].x + pts[i].x) * (pts[j].y - pts[i].y)
		j = i
	return a * 0.5


## The nearest `cap` of the records to the site centre (rank is the distance with
## a little hash noise so the edge of the set is not a circle).
static func _cap(arr: Array, cap: int) -> Array:
	if cap <= 0:
		return []
	if arr.size() <= cap:
		return arr
	arr.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["rank"]) < float(b["rank"]))
	return arr.slice(0, cap)


static func _free(excl: Variant, p: Vector2) -> bool:
	return excl == null or not (excl as RefCounted).call("is_excluded", p)


static func _plant(p: Vector2, where: int, hi: int, hj: int, k: int, keep: float, grp: int,
		base: float, pace: float, centre: Vector2, excl: Variant, trees: PackedStringArray,
		shrubs: PackedStringArray, seed_i: int, woody: Array, grass: Array) -> void:
	if h01(hi + seed_i, hj, k * 7 + 1) >= keep:
		return
	if where != WHERE_INSIDE and not _free(excl, p):
		return
	var r := h01(hi, hj + seed_i, k * 7 + 2)
	var kind := kind_for(where, r)
	var rd := h01(hi + 3, hj, k * 7 + 3)
	var birth := base + delay_for(kind, where, rd) / maxf(pace, 0.01)
	var rec := {"x": p.x, "z": p.y, "birth": birth, "r": h01(hi, hj, k * 7 + 4), "kind": kind,
		"group": grp, "rank": p.distance_to(centre) + 30.0 * h01(hi, hj, k * 7 + 5)}
	if kind == KIND_GRASS:
		grass.append(rec)
		return
	var list := trees if kind == KIND_TREE else shrubs
	rec["sp"] = str(list[int(float(list.size()) * h01(hi, hj, k * 7 + 6)) % list.size()]) if list.size() > 0 \
		else ("deciduous" if kind == KIND_TREE else "shrub")
	woody.append(rec)


static func _house_plants(pts: PackedVector2Array, bb: Rect2, area: float, hi: int, hj: int,
		seed_i: int, keep: float, grp: int, base: float, pace: float, centre: Vector2, excl: Variant,
		trees: PackedStringArray, shrubs: PackedStringArray, woody: Array, grass: Array) -> void:
	var k := 0
	var n := pts.size()
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		var len := a.distance_to(b)
		if len < 0.5:
			continue
		var d := (b - a) / len
		var nrm := Vector2(-d.y, d.x)
		var mid := (a + b) * 0.5
		if Geometry2D.is_point_in_polygon(mid + nrm * 0.4, pts):
			nrm = -nrm
		var cnt := maxi(1, roundi(len / RIM_STEP_M))
		for s in cnt:
			k += 1
			var t := (float(s) + h01(hi, hj, k * 3)) / float(cnt)
			var off := 0.3 + 2.4 * h01(hi, hj, k * 3 + 1)
			_plant(a + d * len * t + nrm * off, WHERE_RIM, hi + k, hj, k, keep, grp, base, pace,
				centre, excl, trees, shrubs, seed_i, woody, grass)
	var m := clampi(int(area / 30.0), 2, 16)
	for s in m:
		k += 1
		var p := Vector2(bb.position.x + bb.size.x * h01(hi, hj + 11, k), bb.position.y + bb.size.y * h01(hi + 11, hj, k))
		if Geometry2D.is_point_in_polygon(p, pts):
			_plant(p, WHERE_INSIDE, hi + k, hj, k, keep, grp, base, pace, centre, excl, trees, shrubs,
				seed_i, woody, grass)


static func _house_rubble(pts: PackedVector2Array, bb: Rect2, area: float, hi: int, hj: int,
		seed_i: int, grp: int, base: float, pace: float, centre: Vector2, excl: Variant, out: Array) -> void:
	var mat := int(h01(hi, hj, 91) * 4.0) % 4
	var years: Array = []
	for lv in RUBBLE_LEVELS:
		years.append(rubble_year(float(lv), mat))
	if float(years[0]) < 0.0:
		return
	var n := clampi(roundi(sqrt(area) * 0.9), 4, 22)
	var m := pts.size()
	for k in n:
		var p := Vector2.ZERO
		if h01(hi, hj, 100 + k) < 0.8:
			# Round the foot of a wall.
			var e := int(h01(hi, hj, 200 + k) * float(m)) % m
			var a := pts[e]
			var b := pts[(e + 1) % m]
			var len := maxf(a.distance_to(b), 0.01)
			var d := (b - a) / len
			var nrm := Vector2(-d.y, d.x)
			if Geometry2D.is_point_in_polygon((a + b) * 0.5 + nrm * 0.4, pts):
				nrm = -nrm
			p = a + d * len * h01(hi, hj, 300 + k) + nrm * (0.4 + 3.6 * h01(hi, hj, 400 + k))
			if not _free(excl, p):
				continue
		else:
			p = Vector2(bb.position.x + bb.size.x * h01(hi, hj + 5, 500 + k), bb.position.y + bb.size.y * h01(hi + 5, hj, 500 + k))
			if not Geometry2D.is_point_in_polygon(p, pts):
				continue
		# The chunk's level: lower levels are born first and there are more of them.
		var lv := mini(int(pow(h01(hi, hj, 600 + k), 1.3) * 4.0), 3)
		var y := float(years[lv])
		if y < 0.0:
			continue
		out.append({"x": p.x, "z": p.y, "birth": base + y / maxf(pace, 0.01), "r": h01(hi, hj, 700 + k),
			"group": grp, "mat": mat, "variant": int(h01(hi, hj, 800 + k) * 2.0) % 2,
			"rank": p.distance_to(centre) + 20.0 * h01(hi, hj, 900 + k)})


static func _roads(inp: Dictionary, regions: Array, recs: Dictionary, now_y: float, world: Dictionary,
		centre: Vector2, rr: float, seed_i: int, excl: Variant, trees: PackedStringArray,
		shrubs: PackedStringArray, woody: Array, grass: Array) -> void:
	var radius := sqrt(rr)
	var world_info := house_info(world, {}, now_y)
	var world_on := bool(world.get("on", false))
	var keep_w := keep_share(verdancy_step(float(world.get("verdancy", 0.5))))
	for road: Variant in inp.get("roads", []):
		if not (road is Dictionary):
			continue
		var pts: PackedVector2Array = (road as Dictionary).get("points", PackedVector2Array())
		if pts.size() < 2:
			continue
		var hw := float((road as Dictionary).get("half_width_m", 4.0))
		var bb := Rect2(pts[0], Vector2.ZERO)
		for q in pts:
			bb = bb.expand(q)
		if not bb.grow(radius).has_point(centre):
			continue
		var rid := int(roundf(pts[0].x * 2.0))
		var rjd := int(roundf(pts[0].y * 2.0))
		var k := 0
		for j in pts.size() - 1:
			var a := pts[j]
			var b := pts[j + 1]
			var len := a.distance_to(b)
			if len < 0.5:
				continue
			var d := (b - a) / len
			var nrm := Vector2(-d.y, d.x)
			if (a + b).distance_squared_to(centre * 2.0) > (radius + len) * (radius + len) * 4.0:
				continue
			var cnt := maxi(1, roundi(len / ROAD_STEP_M))
			for s in cnt:
				for side in 2:
					k += 1
					var t := (float(s) + h01(rid, rjd, k)) / float(cnt)
					var off := (hw + 0.4 + 1.8 * h01(rid, rjd, k + 7000)) * (1.0 if side == 0 else -1.0)
					_road_point(a + d * len * t + nrm * off, WHERE_ROAD_EDGE, rid + k, rjd, k, centre, radius,
						regions, recs, now_y, world, world_info, world_on, keep_w, seed_i, excl, trees, shrubs, woody, grass)
			var mc := maxi(0, roundi(len / MIDDLE_STEP_M))
			for s in mc:
				k += 1
				var t2 := (float(s) + h01(rid, rjd, k + 9000)) / float(mc)
				var lat := (h01(rid, rjd, k + 9500) - 0.5) * hw * 1.2
				_road_point(a + d * len * t2 + nrm * lat, WHERE_ROAD_MIDDLE, rid + k, rjd, k, centre, radius,
					regions, recs, now_y, world, world_info, world_on, keep_w, seed_i, excl, trees, shrubs, woody, grass)


static func _road_point(p: Vector2, where: int, hi: int, hj: int, k: int, centre: Vector2, radius: float,
		regions: Array, recs: Dictionary, now_y: float, world: Dictionary, world_info: Dictionary,
		world_on: bool, keep_w: float, seed_i: int, excl: Variant, trees: PackedStringArray,
		shrubs: PackedStringArray, woody: Array, grass: Array) -> void:
	if p.distance_to(centre) > radius:
		return
	var info := world_info
	var keep := keep_w
	if not regions.is_empty():
		var own := _own_at(regions, recs, "", p)
		if not own.is_empty():
			info = house_info(world, own, now_y)
			keep = keep_share(verdancy_step(float(info["verd"])))
	if bool(info["skip"]) or (int(info["group"]) == GROUP_WORLD and not world_on):
		return
	_plant(p, where, hi, hj, k, keep, int(info["group"]), float(info["base"]), float(info["pace"]),
		centre, excl, trees, shrubs, seed_i, woody, grass)


## Splits sorted records by chunk (an Array per chunk, order kept).
static func by_chunk(records: Array, size_m: float) -> Dictionary:
	var out := {}
	for rec in records:
		var key := Vector2i(floori(float(rec["x"]) / size_m), floori(float(rec["z"]) / size_m))
		if not out.has(key):
			out[key] = []
		(out[key] as Array).append(rec)
	return out


## Species the site's climate allows, from a candidate list; falls back to the
## whole list so a cold site still has something.
static func allowed(list: Array, lat: float) -> PackedStringArray:
	var out := PackedStringArray()
	for s: String in list:
		if VegSpeciesRegistry.species_allowed_at(s, lat, NAN):
			out.append(s)
	if out.is_empty():
		for s: String in list:
			out.append(s)
	return out


## Settings a pioneer species is built with: its own years to full size and a
## lifespan well past any ruin's age, and a private key so its meshes and
## materials are not the generated forest's.
## A few species a site (the street reads as one stand of them, and each costs a mesh to build).
static func pick_species(list: PackedStringArray, seed: int, n: int) -> PackedStringArray:
	var out := PackedStringArray()
	if list.is_empty():
		return out
	for i in mini(n, list.size()):
		out.append(list[(seed + i * 5) % list.size()])
	return out


static func settings_for(base: Dictionary, species: String, group: int, shrub: bool) -> Dictionary:
	var s := base.duplicate()
	var gy := VegSpeciesRegistry.growth_years(species, 0.0)
	if gy <= 0.0:
		gy = DEFAULT_SHRUB_YEARS if shrub else DEFAULT_TREE_YEARS
	s["%s_growth_years" % species] = gy
	if not shrub:
		s["%s_lifespan_years" % species] = TREE_LIFE_YEARS
	s[VegetationRuntime.KEY_TREE_VARIANTS] = 1   # one mesh a species: this is a few plants, not a forest
	s["ruin_group"] = "world" if group == GROUP_WORLD else "own"
	s.erase(VegetationGrowth.KEY_NOW)
	s.erase(VegetationGrowth.KEY_FROZEN)
	return s


## The age the shaders and the shown-count follow, for a group.
static func age_for(group: int, world: Dictionary, now_y: float) -> float:
	if group == GROUP_OWN:
		return now_y - RuinModel.YEAR_REF
	if not bool(world.get("on", false)):
		return 0.0
	return RuinModel.years_at(world, now_y) * clampf(float(world.get("pace", 1.0)), RuinModel.PACE_MIN, RuinModel.PACE_MAX)


## The rubble clump: a lumpy low-poly stone, flat shaded, 1 m wide. Two shapes.
static func rubble_mesh(variant: int) -> ArrayMesh:
	var corners: Array[Vector3] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 7001 + variant * 131
	var sx := 0.5 + 0.1 * variant
	for i in 8:
		var sgn := Vector3(1.0 if (i & 1) == 0 else -1.0, 1.0 if (i & 2) == 0 else -1.0, 1.0 if (i & 4) == 0 else -1.0)
		var v := Vector3(sgn.x * sx, sgn.y * 0.3, sgn.z * (0.42 - 0.08 * variant))
		v += Vector3(rng.randf_range(-0.14, 0.14), rng.randf_range(-0.06, 0.12), rng.randf_range(-0.14, 0.14))
		v.y = maxf(v.y, -0.08) if sgn.y < 0.0 else v.y
		corners.append(v)
	# Faces as quads of corner indices, wound clockwise from outside.
	var faces := [[0, 1, 3, 2], [4, 6, 7, 5], [0, 2, 6, 4], [1, 5, 7, 3], [2, 3, 7, 6], [0, 4, 5, 1]]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for f: Array in faces:
		var a := corners[f[0]]
		var b := corners[f[1]]
		var c := corners[f[2]]
		var d := corners[f[3]]
		var n := (b - a).cross(c - a).normalized()
		var mid := (a + b + c + d) * 0.25
		if n.dot(mid) < 0.0:
			n = -n
		var tone := 0.78 + 0.22 * rng.randf()
		var base := verts.size()
		for p: Vector3 in [a, b, c, d]:
			verts.append(p)
			norms.append(n)
			cols.append(Color(tone, tone, tone, 1.0))
		# Godot's front face is clockwise: wind so that cross(b - a, c - a) . n < 0.
		if (verts[base + 1] - verts[base]).cross(verts[base + 2] - verts[base]).dot(n) > 0.0:
			idx.append_array([base, base + 2, base + 1, base, base + 3, base + 2])
		else:
			idx.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## Re-register the plants' materials after a vegetation rebuild wiped the
## registrations (both vegetation rebuilds call _clear_shader_registrations).
static func reregister_existing(terrain: Node3D) -> void:
	if terrain == null:
		return
	var root := terrain.get_node_or_null(ROOT_NAME) as Node3D
	if root == null:
		return
	var tree := Engine.get_main_loop()
	if not (tree is SceneTree):
		return
	var env := (tree as SceneTree).root.get_node_or_null("VegetationEnvironmentSync")
	if env == null or not env.has_method("register_multimesh_instance"):
		return
	for group in root.get_children():
		var thr := float(group.get_meta(&"age", 0.0))
		for child in group.get_children():
			if not (child is MultiMeshInstance3D):
				continue
			var mi := child as MultiMeshInstance3D
			env.call("register_multimesh_instance", mi, VegetationRuntime.species_from_bulk_name(mi.name))
			for mat: Material in materials_of(mi):
				env.call("set_growth_override", mat, thr)


static func materials_of(mi: MultiMeshInstance3D) -> Array[Material]:
	var out: Array[Material] = []
	if mi.material_override != null:
		out.append(mi.material_override)
	var mesh := mi.multimesh.mesh if mi.multimesh != null else null
	if mesh != null:
		for i in mesh.get_surface_count():
			var m := mesh.surface_get_material(i)
			if m != null:
				out.append(m)
	return out
