extends RefCounted

## Reference match pass 3 (F-057): the hillside house AFTER the player's own edits. It keeps
## their floor plan, wings, decks and pool, and only locks in what the pictures show:
##   - the roof: their two fitted ridges and the lean-to over the window box stay; the east
##     wing gets its own lower ridge (its front strip and the wing behind it had no roof and
##     drew flat), the stray strip piece goes;
##   - the clerestory: the front slope carried on up past the ridge, a band of windows under
##     its high edge looking uphill (HouseRoofEdit.add_lean dragged across the ridge);
##   - the chimney where the middle block meets the east wing;
##   - the deck's stair on its short uphill end;
##   - the solar array: 43 modules of 360 W as they lie on the real roof: two full rows, a
##     third row in two groups, three on the clerestory's roof, three apart on the east wing.
##
##   dry run (sandbox):  tools\harness.ps1 -World w6b24f99c4545 -RunScript res://tools/fixes/house_hillside_pass2.gd -Label house_pass2_dry -Timeout 900
##   keep it:            the same with -Persist (only with the game closed)
## Safe to run again: a second run leaves the same record.

const PROP_ID := "prop_1797585446_344624"
const SOLAR_COUNT := 43
const SOLAR_WATTS := 360.0
const CHIMNEY_AT := [7.9, -2.2]
const CLERESTORY := [1.7, -1.6, 5.0, 2.6]      # x, z, width, depth (house-local): across the ridge
const COLS := 14                                # modules in a full row
const ROW_LOW_Z := 5.75                         # the lowest row's low edge
const COL_EAST_X := 7.0                         # the east edge of the module columns
## The groups: [first column from the west, columns, first row from the eave, rows].
const GROUPS := [[0, 14, 0, 2], [3, 3, 2, 1], [7, 6, 2, 1], [10, 3, 3, 1]]
const EAST_GROUP := [8.0, 0.6, 3]               # x of its west edge, z of its top edge, modules


func run(main: Node, _harness: Node) -> Dictionary:
	var res: Dictionary = await apply(main, true)
	print("house_hillside_pass2: %s (%s)" % ["PASS" if bool(res.get("ok", false)) else "FAIL", str(res.get("note", ""))])
	return res


func ground_fn(_main: Node, _rec: Dictionary) -> Callable:
	return Callable()


func apply(main: Node, save: bool) -> Dictionary:
	var live: Variant = PlacedPropService.get_prop_record(main, PROP_ID)
	if not live is Dictionary or (live as Dictionary).is_empty():
		return {"ok": false, "note": "the house is not in this world"}
	var rec: Dictionary = (live as Dictionary).duplicate(true)
	var out := patched(rec, Callable())
	if out.is_empty():
		return {"ok": false, "note": "the house has no floor plan to patch"}
	var same := JSON.stringify(out) == JSON.stringify(rec)
	var tree := main.get_tree()
	if not same:
		PlacedPropService.update_prop_record(main, PROP_ID, {"building_spec": (out["building_spec"] as Dictionary).duplicate(true)}, true)
		HouseSpaces.sync(main, PROP_ID, (out["building_spec"] as Dictionary)["plan"])
	for _i in 6:
		await tree.process_frame
	var solar := await _solar(main, out)
	if save:
		WorldSession.save_now(main)
	return {"ok": true, "note": ("already matched" if same else "house patched") + ", " + solar, "changed": not same}


## The record with the pass applied. {} when it has no plan.
func patched(rec_in: Dictionary, _ground: Callable) -> Dictionary:
	var rec := rec_in.duplicate(true)
	if not rec.get("building_spec") is Dictionary:
		return {}
	var spec: Dictionary = rec["building_spec"]
	if not HouseSync.has_plan(spec) or HouseDoc.count(spec["plan"]) < 2:
		return {}
	var doc: Dictionary = spec["plan"]
	spec["chimney"] = true
	spec["chimney_at"] = CHIMNEY_AT.duplicate()
	spec["roof_pieces"] = _roof(spec, doc)
	_stair(doc)
	return rec


# --- the roof ------------------------------------------------------------------------------

func _piece(pieces: Array, id: String) -> Dictionary:
	for pc: Dictionary in pieces:
		if str(pc.get("id", "")) == id:
			return pc
	return {}


func _roof(spec: Dictionary, doc: Dictionary) -> Array:
	var pitch := float(spec.get("roof_pitch_deg", 18.0))
	var eave := float(spec.get("overhang_m", 0.6))
	var keep: Array = []
	for pc: Variant in spec.get("roof_pieces", []):
		if not pc is Dictionary:
			continue
		var kd := str((pc as Dictionary).get("kind", ""))
		var id := str((pc as Dictionary).get("id", ""))
		# their fitted ridges and the lean-to they drew over the window box stay; the
		# clerestory and the east wing's pieces are made again below; a following strip
		# that is not over the window box goes
		if kd == "clerestory" or id == "rpe" or id == "rpn":
			continue
		if kd == "shed" and not bool((pc as Dictionary).get("auto", false)):
			continue
		keep.append((pc as Dictionary).duplicate(true))
	# the east wing: what of the upper storey lies east of the middle block
	var ufp := HouseDoc.storey_footprint(doc, 1)
	var mid := _piece(keep, "rp2")
	if mid.is_empty() or ufp.size() < 3:
		return RoofPieces.normalize(keep)
	var x_mid := float(mid["b"][0])
	var ex := -INF
	var ez0 := INF          # the wing's back wall as the long roof has it
	var ez1 := -INF
	var nz := INF           # the wing behind it
	var nx0 := INF
	var nx1 := -INF
	var long_pc := _piece(keep, "rp1")
	var back_z := float(long_pc["a"][1]) - float(long_pc["w"][1]) if not long_pc.is_empty() else -INF
	for q in ufp:
		if q.x > x_mid + 0.4:
			ex = maxf(ex, q.x)
			ez1 = maxf(ez1, q.y)
		if q.x > x_mid - 1.0 and q.y < back_z - 0.5:
			nz = minf(nz, q.y)
			nx0 = minf(nx0, q.x)
			nx1 = maxf(nx1, q.x)
	ez0 = back_z
	if ex > x_mid + 1.0 and ez1 > ez0 + 2.0:
		var half := (ez1 - ez0) * 0.5
		keep.append({"id": "rpe", "kind": "wing", "a": [x_mid, ez0 + half], "b": [ex, ez0 + half], "w": [half, half],
			"pitch": [pitch, pitch], "ends": ["gable", "gable"], "clip": [0.35, 0.35], "eave_m": eave, "auto": false})
	if nz < INF and nx1 > nx0 + 2.0:
		var hw := (nx1 - nx0) * 0.5
		keep.append({"id": "rpn", "kind": "wing", "a": [nx0 + hw, nz], "b": [nx0 + hw, back_z + hw + 0.4], "w": [hw, hw],
			"pitch": [pitch, pitch], "ends": ["gable", "gable"], "clip": [0.35, 0.35], "eave_m": eave, "auto": false})
	var pieces: Array = RoofPieces.normalize(keep)
	var cl := HouseRoofEdit.add_lean(pieces, Rect2(float(CLERESTORY[0]), float(CLERESTORY[1]), float(CLERESTORY[2]), float(CLERESTORY[3])),
		"clerestory", {"wall_top": HouseDoc.wall_top_m(doc), "pitch": pitch})
	if bool(cl["ok"]):
		pieces = cl["pieces"]
	return pieces


# --- the deck's stair -----------------------------------------------------------------------

## The wrap-round deck's stair goes on its short end on the uphill side.
func _stair(doc: Dictionary) -> void:
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o.get("kind", "")) != "deck" or (o.get("stairs", []) as Array).is_empty():
			continue
		var best := -1
		var best_z := INF
		for i in HouseOutdoor.edge_count(o):
			var f := HouseOutdoor.edge_frame(o, i)
			if f.is_empty() or HouseOutdoor.touches_house(doc, o, i):
				continue
			var ln := float(f["len"])
			if ln > 2.5 or ln < HouseOutdoor.STAIR_W_MIN + 0.1 or (f["out"] as Vector2).y > -0.8:
				continue
			var z := ((f["p0"] as Vector2).y + (f["p1"] as Vector2).y) * 0.5
			if z < best_z:
				best_z = z
				best = i
		if best < 0:
			continue
		var st: Dictionary = (o["stairs"] as Array)[0]
		var len := float(HouseOutdoor.edge_frame(o, best)["len"])
		HouseOutdoor.set_stair_keys(doc, str(o["id"]), str(st["id"]), {"edge": best, "at": len * 0.5, "w": 1.2})


# --- the solar array -------------------------------------------------------------------------

## The groups' outlines in the house's own frame, each sized so that exactly its modules fit
## (SolarArrayBuilder.plan_on_surface: the first module's middle is 0.29 m in from an
## outline's edge across the slope and 0.36 m down from its top edge).
func solar_groups() -> Array:
	var ps := SolarArrayBuilder.resolve_panel_spec({})
	var step_a := float(ps["panel_w_m"]) + float(ps["gap_x_m"])
	var up := float(ps["panel_h_m"]) * cos(deg_to_rad(18.0))
	var step_s := up + SolarArrayBuilder.SURFACE_ROW_GAP
	var poke_a := float(ps["panel_w_m"]) * 0.5 - (SolarArrayBuilder.SURFACE_INSET + step_a * 0.125)
	var poke_s := up * 0.5 - (SolarArrayBuilder.SURFACE_INSET + step_s * 0.125)
	var out: Array = []
	var west := COL_EAST_X - float(COLS) * step_a
	for g: Array in GROUPS:
		var x0 := west + float(g[0]) * step_a
		var x1 := x0 + float(g[1]) * step_a
		var z1 := ROW_LOW_Z - float(g[2]) * step_s
		var z0 := z1 - float(g[3]) * step_s
		out.append({"rect": [x0 - 0.2, z0 + poke_s, x1 - poke_a, z1 + 0.3], "count": int(g[1]) * int(g[3])})
	var ex0 := float(EAST_GROUP[0])
	var ez0 := float(EAST_GROUP[1])
	out.append({"rect": [ex0 - 0.2, ez0 + poke_s, ex0 + float(EAST_GROUP[2]) * step_a - poke_a, ez0 + step_s + 0.3],
		"count": int(EAST_GROUP[2])})
	return out


func _solar(main: Node, rec: Dictionary) -> String:
	var loader := main.find_child("TerrainLoader", true, false)
	if loader == null or not loader.has_method("set_solar_array_override"):
		return "no solar"
	var o := Vector2(float(rec.get("x", 0.0)), float(rec.get("z", 0.0)))
	var yaw := float(rec.get("yaw", 0.0))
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
	var parts: Array = []
	for g: Dictionary in solar_groups():
		var r: Array = g["rect"]
		var poly: Array = []
		for q: Vector2 in [Vector2(r[0], r[1]), Vector2(r[2], r[1]), Vector2(r[2], r[3]), Vector2(r[0], r[3])]:
			var w := StructureEarthworks.to_world(q, o, yaw)
			poly.append([snappedf(w.x, 0.001), snappedf(w.y, 0.001)])
		parts.append({"poly": poly, "count": int(g["count"])})
	var ov: Dictionary = loader.call("get_solar_array_override", best)
	if int(ov.get("count", 0)) != SOLAR_COUNT or not is_equal_approx(float(ov.get("watts", 0.0)), SOLAR_WATTS) \
			or JSON.stringify(ov.get("parts", [])) != JSON.stringify(parts):
		loader.call("set_solar_array_override", best, SOLAR_COUNT, SOLAR_WATTS, parts)
	else:
		loader.call("_apply_solar_arrays")
	for _i in 4:
		await main.get_tree().process_frame
	var info: Dictionary = loader.call("get_solar_array_info", best)
	return "solar %d x %.0f W, %d drawn, tilt %.0f, facing %.0f" % [int(info.get("panel_count", 0)), float(info.get("watts", 0.0)),
		int(info.get("drawn_count", 0)), float(info.get("tilt", 0.0)), float(info.get("azimuth", 0.0))]
