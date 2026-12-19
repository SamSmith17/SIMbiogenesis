extends RefCounted

## Reference match pass 2 (F-057): the player's hillside house against its pictures. It
## patches ONE prop record (PROP_ID) with the designer's own tools, and the mapped solar
## array on its roof. Position and turn of the house stay as they are.
##
##   dry run (sandbox):  tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/fixes/house_match_hillside.gd -Label house_hillside_dry -Timeout 900
##   keep it:            the same with -Persist (only with the game closed)
##
## What it does, each step safe to run again (a second run leaves the same record):
##   - a HILLSIDE lot: the slope is read from the ground, the lower storey meets the ground
##     on the downhill side and the upper storey on the uphill side (HouseSite.fit);
##     openings of the lower storey that would be under the ground go, the front door
##     moves to the upper storey's uphill wall;
##   - one low main roof the whole length of the house, its ridge toward the uphill side,
##     so the long slope faces the lawn;
##   - the upper-floor window box keeps the main roof: a following shed piece carries the
##     slope down over it (no gable);
##   - a clerestory high on the long slope, the top row of solar panels on its roof;
##   - a deck round the downhill corner of the upper storey and a balcony at the other end;
##   - a swimming pool beside the house, set on the ground;
##   - cream board-and-batten siding, a chimney;
##   - the solar array: 43 modules of 360 W, laid on the roof.
## `patched(rec, ground)` is the pure part (record in, record out; `ground` = the ground's
## height over the unsunk lower floor at a house-local point); `apply` writes it.

const PROP_ID := "prop_1797585446_344624"
const SIDING := "(0.88, 0.83, 0.70, 1.0)"
const PITCH_LONG := 18.0            # the long slope (4 in 12)
const RIDGE_Z := -1.7               # the ridge, toward the uphill wall
const EAVE := 0.6
const SOLAR_COUNT := 43
const SOLAR_WATTS := 360.0
const POOL_RECT := [15.5, 0.2, 20.0, 9.0]         # x0, z0, x1, z1 (house-local)


func run(main: Node, _harness: Node) -> Dictionary:
	var res: Dictionary = await apply(main, true)
	print("house_match_hillside: %s (%s)" % ["PASS" if bool(res.get("ok", false)) else "FAIL", str(res.get("note", ""))])
	return res


## The ground over the house's lower floor with no sink and no y offset, at a house-local point.
static func ground_fn(main: Node, rec: Dictionary) -> Callable:
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null:
		return Callable()
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var yaw := float(rec.get("yaw", 0.0))
	var lift := HouseInteriorBuilder.house_lift_m(rec.get("building_spec", {}))
	var floor_y := float(loader.call("ground_without_structures", o.x, o.y)) + lift
	return func(p: Vector2) -> float:
		var w := StructureEarthworks.to_world(p, o, yaw)
		return float(loader.call("ground_without_structures", w.x, w.y)) - floor_y


func apply(main: Node, save: bool) -> Dictionary:
	var live: Variant = PlacedPropService.get_prop_record(main, PROP_ID)
	if not live is Dictionary or (live as Dictionary).is_empty():
		return {"ok": false, "note": "the house is not in this world"}
	var rec: Dictionary = (live as Dictionary).duplicate(true)
	var out := patched(rec, ground_fn(main, rec))
	if out.is_empty():
		return {"ok": false, "note": "the house has no floor plan to patch"}
	var same := JSON.stringify(out) == JSON.stringify(rec)
	var tree := main.get_tree()
	if not same:
		PlacedPropService.update_prop_record(main, PROP_ID, {"building_spec": (out["building_spec"] as Dictionary).duplicate(true),
			"y_offset": float(out["y_offset"])}, true)
		HouseSpaces.sync(main, PROP_ID, (out["building_spec"] as Dictionary)["plan"])
	for _i in 6:
		await tree.process_frame
	var solar := await _solar(main, out)
	if save:
		WorldSession.save_now(main)
	return {"ok": true, "note": ("already matched" if same else "house patched") + ", " + solar, "changed": not same}


## The mapped array over this house: its real module count and rating.
func _solar(main: Node, rec: Dictionary) -> String:
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null or not loader.has_method("set_solar_array_override"):
		return "no solar"
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var arrays: Array = loader.get("_solar_arrays")
	var best := -1
	var best_d := 25.0
	for i in arrays.size():
		var d := SolarArrayBuilder.centroid((arrays[i] as Dictionary)["poly"]).distance_to(o)
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return "no mapped solar array on the house"
	var info: Dictionary = loader.call("get_solar_array_info", best)
	if int(info.get("panel_count", 0)) != SOLAR_COUNT or not is_equal_approx(float(info.get("watts", 0.0)), SOLAR_WATTS):
		loader.call("set_solar_array_override", best, SOLAR_COUNT, SOLAR_WATTS)
	for _i in 4:
		await main.get_tree().process_frame
	info = loader.call("get_solar_array_info", best)
	return "solar %d x %.0f W, %d drawn, tilt %.0f, facing %.0f" % [int(info.get("panel_count", 0)), float(info.get("watts", 0.0)),
		int(info.get("drawn_count", 0)), float(info.get("tilt", 0.0)), float(info.get("azimuth", 0.0))]


## The record with the match applied. {} when it has no plan.
func patched(rec_in: Dictionary, ground: Callable) -> Dictionary:
	var rec := rec_in.duplicate(true)
	if not rec.get("building_spec") is Dictionary:
		return {}
	var spec: Dictionary = rec["building_spec"]
	if not HouseSync.has_plan(spec) or HouseDoc.count(spec["plan"]) < 2:
		return {}
	var doc: Dictionary = (spec["plan"] as Dictionary).duplicate(true)
	_look(spec)
	_hillside(rec, spec, doc, ground)
	_openings(doc)
	_decks(doc)
	_pool(doc, spec, ground)
	spec["roof_pieces"] = _roof(doc)
	rec["building_spec"] = HouseSync.apply_plan(spec, doc)
	return rec


# --- the slope ---------------------------------------------------------------------------

func _hillside(rec: Dictionary, spec: Dictionary, doc: Dictionary, ground: Callable) -> void:
	rec["y_offset"] = 0.0
	spec["skirt_m"] = 0.3
	if not ground.is_valid():
		return
	var tmp := spec.duplicate()
	tmp["plan"] = doc
	var fit := HouseSite.fit(tmp, ground)
	if not bool(fit.get("ok", false)) or str(fit.get("uphill", "")) == "":
		return
	var hs := HouseSite.defaults()
	hs["uphill"] = str(fit["uphill"])
	hs["sink_m"] = snappedf(float(fit["sink_m"]), 0.05)
	hs["cut_w"] = 4.0
	hs["pad_w"] = 4.0
	spec[HouseSite.KEY] = hs


# --- doors and windows ---------------------------------------------------------------------

func _wall_on(plan: Dictionary, axis: String, v: float) -> String:
	var best := ""
	var best_len := 0.0
	for wid: String in (plan["walls"] as Dictionary):
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var on := (absf(a.x - v) < 0.3 and absf(b.x - v) < 0.3) if axis == "x" else (absf(a.y - v) < 0.3 and absf(b.y - v) < 0.3)
		if on and a.distance_to(b) > best_len:
			best_len = a.distance_to(b)
			best = wid
	return best


func _bounds(plan: Dictionary) -> Rect2:
	var r := Rect2()
	var first := true
	for nid: String in (plan["nodes"] as Dictionary):
		var p := HousePlan.pos(plan, nid)
		if first:
			r = Rect2(p, Vector2.ZERO)
			first = false
		else:
			r = r.expand(p)
	return r


## Swaps the window nearest `at` on a wall for a door (once: a door there already stays).
func _door_at(plan: Dictionary, wid: String, at: float, style: String, w: float) -> void:
	if wid == "":
		return
	var near := ""
	var near_d := 1.6
	for oid: Variant in HousePlan.openings_on(plan, wid):
		var o: Dictionary = plan["openings"][str(oid)]
		var d := absf(float(o["at"]) - at)
		if d < near_d:
			near_d = d
			near = str(oid)
	if near != "":
		if str((plan["openings"][near] as Dictionary)["type"]) == "door":
			return
		at = float((plan["openings"][near] as Dictionary)["at"])
		HousePlan.remove_opening(plan, near)
	HousePlan.add_opening(plan, wid, at, w, {"type": "door", "style": style, "h": 2.1, "swing": "l" if style == "single" else ""})


func _openings(doc: Dictionary) -> void:
	var lower: Dictionary = (doc["storeys"] as Array)[0]
	var upper: Dictionary = (doc["storeys"] as Array)[1]
	var lb := _bounds(lower)
	var ub := _bounds(upper)
	# the lower storey's uphill wall is in the ground: nothing opens in it; the side walls
	# keep only what is near the downhill end
	var back := _wall_on(lower, "z", lb.position.y)
	for wid: String in (lower["walls"] as Dictionary).keys():
		var w: Dictionary = lower["walls"][wid]
		var a := HousePlan.pos(lower, str(w["a"]))
		var b := HousePlan.pos(lower, str(w["b"]))
		for oid: Variant in HousePlan.openings_on(lower, wid).duplicate():
			var o: Dictionary = lower["openings"][str(oid)]
			var p := a.lerp(b, clampf(float(o["at"]) / maxf(a.distance_to(b), 0.01), 0.0, 1.0))
			if wid == back or p.y < lb.position.y + lb.size.y * 0.62 and wid != _wall_on(lower, "z", lb.end.y):
				if absf(a.y - b.y) > 0.5 or wid == back:        # a side wall, or the back
					HousePlan.remove_opening(lower, str(oid))
	# the way in: a door in the upper storey's uphill wall
	var up_back := _wall_on(upper, "z", ub.position.y)
	_door_at(upper, up_back, HousePlan.wall_len(upper, up_back) * 0.5, "single", 0.95)
	# out onto the deck and the balcony
	var east := _wall_on(upper, "x", ub.end.x)
	_door_at(upper, east, HousePlan.wall_len(upper, east) * 0.62, "sliding", 1.8)
	var west := _wall_on(upper, "x", ub.position.x)
	_door_at(upper, west, 2.1, "sliding", 1.8)
	# the window box: one wide window across its front
	var box := _wall_on(upper, "z", ub.end.y)
	if box != "" and HousePlan.wall_len(upper, box) < 8.0:
		var ln := HousePlan.wall_len(upper, box)
		for oid: Variant in HousePlan.openings_on(upper, box):
			HousePlanEdit.set_opening(upper, str(oid), {"style": "triple", "w": ln - 0.7, "at": ln * 0.5, "h": 1.5, "sill": 0.6})
			break


# --- the decks and the pool -----------------------------------------------------------------

func _has(doc: Dictionary, tag: String) -> bool:
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o.get("match", "")) == tag:
			return true
	return false


func _decks(doc: Dictionary) -> void:
	var ub := _bounds((doc["storeys"] as Array)[1])
	var lb := _bounds((doc["storeys"] as Array)[0])
	if not _has(doc, "wrap"):
		# the ground-level deck the map gave it goes: the deck is up at the living floor
		for o: Dictionary in HouseOutdoor.list(doc).duplicate():
			if str(o.get("kind", "")) == "deck" and not o.has("storey") and not o.has("match"):
				HouseOutdoor.remove(doc, str(o["id"]))
		var x0 := 5.73
		var x1 := lb.end.x + 2.5
		var z1 := lb.end.y + 3.1
		var poly := PackedVector2Array([Vector2(x0, z1), Vector2(x1, z1), Vector2(x1, -3.0),
			Vector2(lb.end.x - 0.4, -3.0), Vector2(lb.end.x - 0.4, 3.0), Vector2(x0, 3.0)])
		HouseOutdoor.add(doc, "deck", poly, {"storey": 1, "match": "wrap", "board": "wood"})
	if not _has(doc, "balcony"):
		var bx := ub.position.x
		HouseOutdoor.add(doc, "deck", HouseOutdoor.rect(Vector2(bx - 2.4, -0.6), Vector2(bx + 0.4, ub.end.y - 1.0)),
			{"storey": 1, "match": "balcony", "board": "wood"})


func _pool(doc: Dictionary, spec: Dictionary, ground: Callable) -> void:
	var id := ""
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o.get("match", "")) == "pool":
			id = str(o["id"])
	if id == "":
		id = HouseOutdoor.add(doc, "pool", HouseOutdoor.rect(Vector2(float(POOL_RECT[0]), float(POOL_RECT[1])),
			Vector2(float(POOL_RECT[2]), float(POOL_RECT[3]))), {"match": "pool", "apron_m": 1.6})
	if id == "" or not ground.is_valid():
		return
	# its rim just over the ground it lies in
	var c := Vector2((float(POOL_RECT[0]) + float(POOL_RECT[2])) * 0.5, (float(POOL_RECT[1]) + float(POOL_RECT[3])) * 0.5)
	var g := float(ground.call(c))
	if is_nan(g):
		return
	var sink := float(HouseSite.resolve(spec.get(HouseSite.KEY)).get("sink_m", 0.0)) if HouseSite.has_hillside(spec) else 0.0
	HouseOutdoor.set_keys(doc, id, {"top_m": snappedf(g + sink + 0.05, 0.01)})


# --- the look and the roof -----------------------------------------------------------------

func _look(spec: Dictionary) -> void:
	spec["wall_mode"] = 6                 # board and batten
	spec["wall_color"] = SIDING
	spec["trim"] = 0
	spec["chimney"] = true
	spec["chimney_at"] = [-6.5, -3.2]
	spec["chimney_h_m"] = 1.2
	spec["roof_pitch_deg"] = PITCH_LONG
	spec["overhang_m"] = EAVE


## One main piece the length of the house with its ridge toward the uphill wall, the roof
## carried down over the window box, and a clerestory high on the long slope: made with the
## designer's own roof tools (HouseRoofEdit.add_lean).
func _roof(doc: Dictionary) -> Array:
	var fp := HouseDoc.footprint(doc)
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in fp:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	var w_long := hi.y - RIDGE_Z
	var w_short := RIDGE_Z - lo.y
	# both eaves at one height: the short slope is the steeper one
	var pitch_short := rad_to_deg(atan(tan(deg_to_rad(PITCH_LONG)) * w_long / w_short))
	var pieces: Array = RoofPieces.normalize([{"id": "rp1", "kind": "main", "a": [lo.x, RIDGE_Z], "b": [hi.x, RIDGE_Z],
		"w": [w_long, w_short], "pitch": [PITCH_LONG, pitch_short], "ends": ["gable", "gable"],
		"clip": [0.35, 0.35], "eave_m": EAVE}])
	var top := HouseDoc.wall_top_m(doc)
	# the window box of the upper storey: what stands out past the lower storey's front wall
	var ufp := HouseDoc.storey_footprint(doc, 1)
	var bx0 := INF
	var bx1 := -INF
	var bz := hi.y
	for q in ufp:
		if q.y > hi.y + 0.4:
			bx0 = minf(bx0, q.x)
			bx1 = maxf(bx1, q.x)
			bz = maxf(bz, q.y)
	if bx1 > bx0:
		var shed := HouseRoofEdit.add_lean(pieces, Rect2(bx0 - 0.3, hi.y - 0.1, (bx1 - bx0) + 0.6, (bz - hi.y) + 0.2),
			"shed", {"wall_top": top, "pitch": PITCH_LONG})
		if bool(shed["ok"]):
			pieces = shed["pieces"]
	var cl := HouseRoofEdit.add_lean(pieces, Rect2(3.6, RIDGE_Z + 0.15, 6.8, 2.0), "clerestory",
		{"wall_top": top, "lift_m": 0.9})
	if bool(cl["ok"]):
		pieces = cl["pieces"]
	return pieces
