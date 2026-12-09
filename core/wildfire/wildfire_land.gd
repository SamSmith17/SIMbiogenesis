class_name WildfireLand
extends RefCounted
## The land under a wildfire (F-048 slice 8a): a 301 x 301 raster of 20 m cells of height, fuel
## (0 none, 1 grass, 2 shrub, 3 broadleaf forest, 4 conifer forest) and cover (continuity, 0..1).
## Built in slices on the main thread (`step`), from a plain `src` Dictionary, so it is testable
## without a world: WildfireLand.gather(loader, ...) makes `src` from a TerrainLoader.
##
## src: {height_fn: Callable(x, z) -> float | null, veg: [{points: PackedVector2Array, kind, tags}],
##       trees: PackedFloat32Array (x, z, 1 conifer / 0 broadleaf, ...), roads: [{points, half_width_m,
##       highway_type}], water: [PackedVector2Array], buildings: [PackedVector2Array],
##       sea_level: float (NAN = no sea), annual_rain_mm: float (< 0 = unknown)}
## Polygons are rasterised by scanline: no per-cell point tests.

const HALF_M := 3000.0
const CELL_M := 20.0
## Both the ignition and the site stay this far inside the raster's edge.
const MARGIN_M := 600.0

var n := 301
var half := HALF_M
var cell := CELL_M
var centre := Vector2.ZERO
var ign := Vector2.ZERO
var pulled := false

var _src: Dictionary
var _x0 := 0.0
var _z0 := 0.0
var _fuel := PackedByteArray()
var _cover := PackedFloat32Array()
var _height := PackedFloat32Array()
var _treec := PackedInt32Array()
var _treek := PackedInt32Array()
var _phase := 0
var _idx := 0
var _grass_cover := 1.0
var _done := false


func _init(src: Dictionary, ign_at: Vector2, site: Vector2, opts: Dictionary = {}) -> void:
	_src = src
	cell = float(opts.get("cell", CELL_M))
	half = float(opts.get("half", HALF_M))
	n = int(roundf(2.0 * half / cell)) + 1
	var room := half - float(opts.get("margin", MARGIN_M))
	centre = (ign_at + site) * 0.5
	# A far ignition is pulled in along the line to the site until both fit.
	var d := ign_at - centre
	if absf(d.x) > room or absf(d.y) > room:
		var k := minf(room / maxf(absf(d.x), 1.0e-6), room / maxf(absf(d.y), 1.0e-6))
		ign = centre + d * k
		pulled = true
	else:
		ign = ign_at
	_x0 = centre.x - half
	_z0 = centre.y - half
	var nn := n * n
	_fuel.resize(nn)
	_cover.resize(nn)
	_height.resize(nn)
	_treec.resize(nn)
	_treek.resize(nn)
	var rain := float(src.get("annual_rain_mm", -1.0))
	_grass_cover = grass_cover_for_rain(rain)


## Grass continuity from how wet the climate is: under 100 mm 0.1, 250 mm 0.5, 400 mm and over 1
## (ESTIMATE). Unknown (< 0) = 1.
static func grass_cover_for_rain(mm: float) -> float:
	if mm < 0.0:
		return 1.0
	if mm <= 100.0:
		return 0.1
	if mm <= 250.0:
		return lerpf(0.1, 0.5, (mm - 100.0) / 150.0)
	if mm <= 400.0:
		return lerpf(0.5, 1.0, (mm - 250.0) / 150.0)
	return 1.0


## The signature of what the raster was made from (a change of land re-solves).
func signature() -> int:
	return hash([centre, ign, n, cell, _grass_cover])


func is_done() -> bool:
	return _done


func fuel_at(x: float, z: float) -> int:
	var i := int(roundf((x - _x0) / cell))
	var j := int(roundf((z - _z0) / cell))
	if i < 0 or i >= n or j < 0 or j >= n:
		return 0
	return int(_fuel[j * n + i])


func cover_at(x: float, z: float) -> float:
	var i := int(roundf((x - _x0) / cell))
	var j := int(roundf((z - _z0) / cell))
	if i < 0 or i >= n or j < 0 or j >= n:
		return 0.0
	return float(_cover[j * n + i])


## The land as WildfireSpread wants it (only once done).
func result() -> Dictionary:
	return {"n": n, "half": half, "cell": cell, "centre": centre, "ign": ign,
		"fuel": _fuel, "cover": _cover, "height": _height, "pulled": pulled}


## Works for up to `budget_us` microseconds. True when the raster is finished.
func step(budget_us: int) -> bool:
	if _done:
		return true
	var deadline := Time.get_ticks_usec() + budget_us
	while true:
		var finished := false
		match _phase:
			0:
				finished = _p_heights(deadline)
			1:
				finished = _p_base()
			2:
				finished = _p_veg(deadline)
			3:
				finished = _p_trees(deadline)
			4:
				finished = _p_forest(deadline)
			5:
				finished = _p_polys(deadline, "water")
			6:
				finished = _p_polys(deadline, "buildings")
			7:
				finished = _p_roads(deadline)
			8:
				finished = _p_sea(deadline)
			_:
				_done = true
				return true
		if finished:
			_phase += 1
			_idx = 0
		if Time.get_ticks_usec() >= deadline:
			return _done
	return _done


func _p_heights(deadline: int) -> bool:
	var fn: Variant = _src.get("height_fn")
	while _idx < n:
		var z := _z0 + float(_idx) * cell
		for i in n:
			var h := 0.0
			if fn is Callable and (fn as Callable).is_valid():
				h = float((fn as Callable).call(_x0 + float(i) * cell, z))
			_height[_idx * n + i] = h if is_finite(h) else 0.0
		_idx += 1
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


func _p_base() -> bool:
	_fuel.fill(WildfireSpread.GRASS)
	_cover.fill(_grass_cover)
	return true


## What a vegetation area is: [fuel, cover factor]. Forest 0.9, shrub 0.7 of the climate's
## continuity (ESTIMATE); a wetland or park is grass. `conifer`: what a wood with no leaf type is.
static func veg_class(kind: String, tags: Dictionary = {}, conifer: bool = false) -> Array:
	var k := kind.to_lower()
	if k.contains("wood") or k.contains("forest"):
		var lt := str(tags.get("leaf_type", "")).to_lower()
		var needle := lt.begins_with("needle") or (conifer and not lt.begins_with("broad"))
		return [WildfireSpread.CONIFER if needle else WildfireSpread.BROAD, 0.9]
	if k.contains("scrub") or k.contains("heath") or k.contains("vineyard") or k.contains("orchard"):
		return [WildfireSpread.SHRUB, 0.7]
	return [WildfireSpread.GRASS, 1.0]


func _p_veg(deadline: int) -> bool:
	var polys: Array = _src.get("veg", [])
	while _idx < polys.size():
		var d: Variant = polys[_idx]
		_idx += 1
		if d is Dictionary:
			var pts: Variant = (d as Dictionary).get("points", PackedVector2Array())
			if pts is PackedVector2Array:
				var tg: Variant = (d as Dictionary).get("tags", {})
				var vc := veg_class(str((d as Dictionary).get("kind", "")), tg as Dictionary if tg is Dictionary else {},
					bool(_src.get("untagged_conifer", false)))
				var climate := 0.4 + 0.6 * _grass_cover
				_fill(pts as PackedVector2Array, 0, int(vc[0]), clampf(float(vc[1]) * climate, 0.0, 1.0))
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


func _p_trees(deadline: int) -> bool:
	var trees: PackedFloat32Array = _src.get("trees", PackedFloat32Array())
	var total := trees.size() / 3
	while _idx < total:
		var end := mini(_idx + 4000, total)
		for q in range(_idx, end):
			var i := int(roundf((float(trees[q * 3]) - _x0) / cell))
			var j := int(roundf((float(trees[q * 3 + 1]) - _z0) / cell))
			if i >= 0 and i < n and j >= 0 and j < n:
				_treec[j * n + i] += 1
				if float(trees[q * 3 + 2]) > 0.5:
					_treek[j * n + i] += 1
		_idx = end
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


## Trees in the 3 x 3 cells round a cell (60 m: about 30 m round it): three or more make it forest
## (conifer when most are), one or two on grass make it shrubs.
func _p_forest(deadline: int) -> bool:
	var base_cover := 0.4 + 0.6 * _grass_cover
	while _idx < n:
		var j := _idx
		for i in n:
			var c := 0
			var k := 0
			for dj in range(maxi(j - 1, 0), mini(j + 1, n - 1) + 1):
				for di in range(maxi(i - 1, 0), mini(i + 1, n - 1) + 1):
					c += _treec[dj * n + di]
					k += _treek[dj * n + di]
			if c >= 3:
				_fuel[j * n + i] = WildfireSpread.CONIFER if k * 2 > c else WildfireSpread.BROAD
				_cover[j * n + i] = clampf(0.9 * base_cover, 0.0, 1.0)
			elif c >= 1 and _fuel[j * n + i] == WildfireSpread.GRASS:
				_fuel[j * n + i] = WildfireSpread.SHRUB
				_cover[j * n + i] = clampf(0.7 * base_cover, 0.0, 1.0)
		_idx += 1
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


func _p_polys(deadline: int, key: String) -> bool:
	var polys: Array = _src.get(key, [])
	while _idx < polys.size():
		var d: Variant = polys[_idx]
		_idx += 1
		var pts: Variant = d
		if d is Dictionary:
			pts = (d as Dictionary).get("points", PackedVector2Array())
		if pts is PackedVector2Array:
			_fill(pts as PackedVector2Array, 1, 0, 0.0)
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


## A road wider than 7 m makes no fuel along it; a narrower one halves the continuity.
static func road_half_width(r: Dictionary) -> float:
	var hw := float(r.get("half_width_m", 0.0))
	if hw > 0.0:
		return hw
	match str(r.get("highway_type", "residential")):
		"motorway", "trunk":
			return 10.0
		"primary":
			return 7.5
		"secondary":
			return 6.0
		"tertiary":
			return 4.5
	return 3.0


func _p_roads(deadline: int) -> bool:
	var roads: Array = _src.get("roads", [])
	while _idx < roads.size():
		var r: Variant = roads[_idx]
		_idx += 1
		if r is Dictionary:
			var pts: Variant = (r as Dictionary).get("points", PackedVector2Array())
			if pts is PackedVector2Array:
				var wide := road_half_width(r as Dictionary) * 2.0 > 7.0
				_mark_line(pts as PackedVector2Array, wide)
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


func _mark_line(pts: PackedVector2Array, wide: bool) -> void:
	for s in range(pts.size() - 1):
		var a := pts[s]
		var b := pts[s + 1]
		var len_m := a.distance_to(b)
		if absf(a.x - centre.x) > half + len_m and absf(b.x - centre.x) > half + len_m:
			continue
		var steps := maxi(int(len_m / (cell * 0.5)), 1)
		var last := -1
		for q in steps + 1:
			var p := a.lerp(b, float(q) / float(steps))
			var i := int(roundf((p.x - _x0) / cell))
			var j := int(roundf((p.y - _z0) / cell))
			if i < 0 or i >= n or j < 0 or j >= n:
				continue
			var idx := j * n + i
			if idx == last:
				continue
			last = idx
			if wide:
				_fuel[idx] = 0
				_cover[idx] = 0.0
			else:
				_cover[idx] = _cover[idx] * 0.5


func _p_sea(deadline: int) -> bool:
	var level := float(_src.get("sea_level", NAN))
	if not is_finite(level):
		return _finish_rows(deadline)
	while _idx < n:
		for i in n:
			var idx := _idx * n + i
			if _height[idx] <= level:
				_fuel[idx] = 0
				_cover[idx] = 0.0
		_idx += 1
		if Time.get_ticks_usec() >= deadline:
			return false
	return true


func _finish_rows(_deadline: int) -> bool:
	return true


## Scanline fill of a polygon (world metres): mode 0 sets fuel + cover, mode 1 removes fuel.
func _fill(pts: PackedVector2Array, mode: int, fuel_v: int, cover_v: float) -> void:
	var m := pts.size()
	if m < 3:
		return
	var g := PackedVector2Array()
	g.resize(m)
	var min_j := 1.0e18
	var max_j := -1.0e18
	var min_i := 1.0e18
	var max_i := -1.0e18
	for k in m:
		var p := Vector2((pts[k].x - _x0) / cell, (pts[k].y - _z0) / cell)
		g[k] = p
		min_j = minf(min_j, p.y)
		max_j = maxf(max_j, p.y)
		min_i = minf(min_i, p.x)
		max_i = maxf(max_i, p.x)
	if max_j < 0.0 or min_j > float(n - 1) or max_i < 0.0 or min_i > float(n - 1):
		return
	var j0 := maxi(int(ceilf(min_j)), 0)
	var j1 := mini(int(floorf(max_j)), n - 1)
	var xs := PackedFloat32Array()
	for j in range(j0, j1 + 1):
		xs.clear()
		var yj := float(j)
		for k in m:
			var a := g[k]
			var b := g[(k + 1) % m]
			if (a.y <= yj and b.y > yj) or (b.y <= yj and a.y > yj):
				xs.append(a.x + (yj - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		var q := 0
		while q + 1 < xs.size():
			var i0 := maxi(int(ceilf(xs[q])), 0)
			var i1 := mini(int(floorf(xs[q + 1])), n - 1)
			for i in range(i0, i1 + 1):
				var idx := j * n + i
				if mode == 0:
					_fuel[idx] = fuel_v
					_cover[idx] = cover_v
				else:
					_fuel[idx] = 0
					_cover[idx] = 0.0
			q += 2


## --- from a world -------------------------------------------------------------

## The `src` for a TerrainLoader (main thread; one pass over the tree records).
static func gather(loader: Object, annual_rain_mm: float) -> Dictionary:
	var src := {"annual_rain_mm": annual_rain_mm, "sea_level": NAN}
	src["height_fn"] = Callable(loader, "ground_height_at")
	var veg: Array = []
	var vd: Variant = loader.get("_auto_veg_data")
	if vd is Dictionary:
		veg = ((vd as Dictionary).get("polygons", []) as Array).duplicate()
	src["veg"] = veg
	var roads: Array = []
	for r: Variant in loader.call("get_osm_roads") as Array:
		if r is Dictionary:
			roads.append(r)
	src["roads"] = roads
	var b: Array = []
	for d: Variant in loader.call("get_osm_buildings") as Array:
		if d is Dictionary and (d as Dictionary).get("points") is PackedVector2Array:
			b.append((d as Dictionary)["points"])
	src["buildings"] = b
	var w: Array = []
	for p: Variant in loader.call("get_still_water_polygons") as Array:
		w.append(p)
	var wd: Variant = loader.get("_water_data")
	if wd is Array:
		for it: Variant in wd as Array:
			if it is Dictionary and str((it as Dictionary).get("kind", "")).contains("riverbank") \
					and (it as Dictionary).get("points") is PackedVector2Array:
				w.append((it as Dictionary)["points"])
	src["water"] = w
	var trees := PackedFloat32Array()
	var bulks: Array = []
	var vl: Variant = loader.get("_vegetation_layer")
	if vl != null:
		bulks.append(vl.get("bulk"))
	var al: Variant = loader.get("_auto_veg_layer")
	if al != null:
		bulks.append(al.get("bulk"))
	for bk: Variant in bulks:
		if not (bk is Dictionary):
			continue
		for species: Variant in bk as Dictionary:
			var fam := VegSpeciesCatalog.mesh_family(str(species))
			if fam != "pine" and fam != "deciduous":
				continue
			var recs: Variant = (bk as Dictionary)[species]
			if not (recs is Array):
				continue
			var kind := 1.0 if fam == "pine" else 0.0
			for rec: Variant in recs as Array:
				if rec is Dictionary:
					trees.append(float((rec as Dictionary).get("x", 0.0)))
					trees.append(float((rec as Dictionary).get("z", 0.0)))
					trees.append(kind)
	src["trees"] = trees
	# A wood the map gives no leaf type: what most of the trees standing here are, or with too few
	# to say, conifers from 42 degrees of latitude up (ESTIMATE).
	var needles := 0
	for q in range(2, trees.size(), 3):
		needles += 1 if trees[q] > 0.5 else 0
	var count := trees.size() / 3
	var lat: Variant = loader.get("_lat")
	src["untagged_conifer"] = needles * 2 > count if count >= 20 else (lat is float and absf(lat as float) >= 42.0)
	# The sea, when this world has one: ground at or under its level is not fuel.
	var coast_on: Variant = loader.call("coast_is_coastal") if loader.has_method("coast_is_coastal") else null
	var coast: Variant = loader.get("_coast")
	if coast_on == true and coast is Object and is_instance_valid(coast) and (coast as Object).has_method("level_now"):
		# The level is in the height map's own datum; the ground here is centred on the map's mean.
		src["sea_level"] = float((coast as Object).call("level_now")) - float(loader.get("_built_center_elev"))
	return src
