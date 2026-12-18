extends RefCounted

## Reference match pass (F-057): brings the player's placed house closer to its reference
## pictures. It patches ONE prop record (PROP_ID) and nothing else: the plan, the roof
## pieces, the look and the outdoor objects. Position, turn and footprint of the house
## body stay as they are; the garage end is filled in so the garage is part of the house.
##
##   dry run (sandbox):  tools\harness.ps1 -World w6b166b14e3d3 -RunScript res://tools/fixes/house_match_reference.gd -Label house_match_dry -Timeout 900
##   keep it:            the same with -Persist (only with the game closed)
##
## What it does, each step safe to run again (a second run leaves the same record):
##   - the attached garage object becomes a room of the house: two new outer walls close
##     the garage end, the old shared wall stays as the wall (and door) into the garage, a
##     garage door with the carriage look goes in the new front wall;
##   - one main roof piece the whole length of the house, the back wing as a cross gable;
##   - the front porch gets a gable roof with its truss showing on dark timber posts;
##   - a dark timber trellis on posts with knee braces over the garage door;
##   - a stone chimney through the front slope beside the porch gable;
##   - dark board-and-batten siding with white trim;
##   - a three-part box bay with small panes between the porch and the garage, small panes
##     in the porch windows.
## `patched(rec)` is the pure part (record in, record out); `apply` writes it.

const PROP_ID := "prop_1796632519_737605"
const SIDING := "(0.17, 0.115, 0.085, 1.0)"   # dark brown
const GARAGE_DOOR_W := 4.8768       # 16 ft
const GARAGE_DOOR_H := 2.1336       # 7 ft
const PITCH := 18.0


func run(main: Node, _harness: Node) -> Dictionary:
	var res: Dictionary = await apply(main, true)
	print("house_match_reference: %s (%s)" % ["PASS" if bool(res.get("ok", false)) else "FAIL", str(res.get("note", ""))])
	return res


## Patches the record in the running world. `save` writes the world (the harness keeps
## it only with -Persist).
func apply(main: Node, save: bool) -> Dictionary:
	var live: Variant = PlacedPropService.get_prop_record(main, PROP_ID)
	if not live is Dictionary or (live as Dictionary).is_empty():
		return {"ok": false, "note": "the house is not in this world"}
	var rec: Dictionary = (live as Dictionary).duplicate(true)
	var out := patched(rec)
	if out.is_empty():
		return {"ok": false, "note": "the house has no floor plan to patch"}
	var same := JSON.stringify(out) == JSON.stringify(rec)
	if not same:
		PlacedPropService.update_prop_record(main, PROP_ID, {"building_spec": (out["building_spec"] as Dictionary).duplicate(true)}, true)
		var doc: Dictionary = (out["building_spec"] as Dictionary)["plan"]
		HouseSpaces.sync(main, PROP_ID, doc)
	var tree := main.get_tree()
	for _i in 6:
		await tree.process_frame
	if save:
		WorldSession.save_now(main)
	return {"ok": true, "note": "already matched, nothing changed" if same else "house patched", "changed": not same}


## The record with the match applied. {} when it has no plan.
func patched(rec_in: Dictionary) -> Dictionary:
	var rec := rec_in.duplicate(true)
	if not rec.get("building_spec") is Dictionary:
		return {}
	var spec: Dictionary = rec["building_spec"]
	if not HouseSync.has_plan(spec):
		return {}
	var doc: Dictionary = (spec["plan"] as Dictionary).duplicate(true)
	var plan: Dictionary = (doc["storeys"] as Array)[0]
	_garage_inside(doc, plan)        # nothing to do once the garage object is gone
	_windows(plan)
	_porch(doc)
	_pergola(doc, spec)
	_look(spec)
	_roof(spec, doc)
	rec["building_spec"] = HouseSync.apply_plan(spec, doc)
	return rec


# --- the garage -----------------------------------------------------------------------

## The attached garage object goes; its ground becomes a room of the house behind two new
## outer walls, with the garage door in the front one.
func _garage_inside(doc: Dictionary, plan: Dictionary) -> void:
	var gar: Dictionary = {}
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o.get("kind", "")) == "garage" and bool(o.get("attached", false)):
			gar = o
	if gar.is_empty():
		return
	# the back of the garage, from its own outline
	var lo_z := INF
	for q in HouseOutdoor.poly_of(gar):
		lo_z = minf(lo_z, q.y)
	# wall centre lines: the house's own front wall line and the wing's end wall line
	var zc := -INF
	var xc := -INF
	for nid: String in (plan["nodes"] as Dictionary):
		var p := HousePlan.pos(plan, nid)
		zc = maxf(zc, p.y)
		xc = maxf(xc, p.x)
	# the corner where the old shared wall meets the front wall
	var corner_front := Vector2(-INF, zc)
	var corner_back := Vector2(xc, INF)
	for nid: String in (plan["nodes"] as Dictionary):
		var p := HousePlan.pos(plan, nid)
		if absf(p.y - zc) < 0.05 and p.x > corner_front.x:
			corner_front = p
	# the wing's end wall node nearest the garage's back
	var best := INF
	for nid: String in (plan["nodes"] as Dictionary):
		var p := HousePlan.pos(plan, nid)
		if absf(p.x - xc) < 0.05 and absf(p.y - lo_z) < best:
			best = absf(p.y - lo_z)
			corner_back = p
	var outer := Vector2(xc, zc)
	# the old shared wall and the wall behind the garage are inside now; the wing's end wall is outside
	for wid: String in (plan["walls"] as Dictionary):
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var mid := (a + b) * 0.5
		if absf(a.x - corner_front.x) < 0.05 and absf(b.x - corner_front.x) < 0.05 and mid.y > corner_back.y and mid.y < zc:
			w.erase("ext")            # the wall between the house and the garage
		if absf(a.x - xc) < 0.05 and absf(b.x - xc) < 0.05 and mid.y < corner_back.y:
			w["ext"] = true           # the wing's end wall faces the weather
			w["t"] = HousePlan.EXT_T
	HousePlan.add_wall(plan, corner_front, outer, {"t": HousePlan.EXT_T, "ext": true})
	HousePlan.add_wall(plan, outer, corner_back, {"t": HousePlan.EXT_T, "ext": true})
	# the garage door in the new front wall
	var front_wall := _wall_between(plan, corner_front, outer)
	if front_wall != "":
		var ln := HousePlan.wall_len(plan, front_wall)
		var oid := HousePlan.add_opening(plan, front_wall, ln * 0.5, minf(GARAGE_DOOR_W, ln - 0.9),
			{"type": "door", "style": "garage", "h": GARAGE_DOOR_H, "swing": ""})
		if oid != "":
			(plan["openings"][oid] as Dictionary)["garage_look"] = "carriage"
	HousePlanEdit.name_room(plan, (corner_front + Vector2(xc, corner_back.y)) * 0.5, "Garage", "garage")
	# the object itself goes; the door that led into it stays as the door into the garage
	var arr: Array = doc.get("outdoor", [])
	for i in range(arr.size() - 1, -1, -1):
		if str((arr[i] as Dictionary).get("id", "")) == str(gar["id"]):
			arr.remove_at(i)


func _wall_between(plan: Dictionary, p: Vector2, q: Vector2) -> String:
	for wid: String in (plan["walls"] as Dictionary):
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if (a.distance_to(p) < 0.05 and b.distance_to(q) < 0.05) or (a.distance_to(q) < 0.05 and b.distance_to(p) < 0.05):
			return wid
	return ""


## The garage door opening of the plan: {} when there is none, else {id, opening, centre}.
func _garage_door(plan: Dictionary) -> Dictionary:
	for oid: String in (plan["openings"] as Dictionary):
		var o: Dictionary = plan["openings"][oid]
		if str(o.get("type", "")) == "door" and str(o.get("style", "")) == "garage":
			return {"id": oid, "opening": o, "centre": HousePlan.opening_pos(plan, oid)}
	return {}


# --- windows ---------------------------------------------------------------------------

## The front wall, by where its openings stand: between the porch and the garage one
## three-part box bay; under the porch, small panes.
func _windows(plan: Dictionary) -> void:
	var zc := -INF
	for nid: String in (plan["nodes"] as Dictionary):
		zc = maxf(zc, HousePlan.pos(plan, nid).y)
	var gd := _garage_door(plan)
	var porch_x1 := 3.6
	for wid: String in (plan["walls"] as Dictionary):
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		if absf(a.y - zc) > 0.05 or absf(b.y - zc) > 0.05 or not bool(w.get("ext", false)):
			continue
		var lo := minf(a.x, b.x)
		var hi := maxf(a.x, b.x)
		var ids: Array = HousePlan.openings_on(plan, wid)
		if not gd.is_empty() and str((gd["opening"] as Dictionary)["wall"]) == wid:
			continue
		if lo > porch_x1 - 0.3 and hi < porch_x1 + 3.2:
			# the stretch between the porch and the garage: one bay
			var bay := ""
			for oid: Variant in ids:
				var o: Dictionary = plan["openings"][str(oid)]
				if str(o["type"]) == "window" and bay == "":
					bay = str(oid)
			if bay != "":
				var o2: Dictionary = plan["openings"][bay]
				if str(o2.get("style", "")) != "triple":
					var ln := HousePlan.wall_len(plan, wid)
					HousePlanEdit.set_opening(plan, bay, {"style": "triple", "w": minf(2.1, ln - 0.5), "at": ln * 0.5,
						"h": 1.3, "sill": 0.9})
				HousePlanEdit.set_opening(plan, bay, {"grid": "cross", "bay_m": 0.35})
		elif lo > -2.6 and hi < porch_x1 + 0.1:
			# under the porch: small panes
			for oid: Variant in ids:
				var o: Dictionary = plan["openings"][str(oid)]
				if str(o["type"]) == "window":
					HousePlanEdit.set_opening(plan, str(oid), {"grid": "colonial"})


# --- the porch and the trellis -----------------------------------------------------------

## The front porch (the roofed one on the street side): a gable with its truss showing,
## on dark timber corner posts under a heavy beam.
func _porch(doc: Dictionary) -> void:
	var best: Dictionary = {}
	var best_z := -INF
	for o: Dictionary in HouseOutdoor.list(doc):
		if str(o.get("kind", "")) != "porch" or not bool(o.get("roof", true)):
			continue
		var c := Vector2.ZERO
		var poly := HouseOutdoor.poly_of(o)
		for q in poly:
			c += q
		c /= float(maxi(poly.size(), 1))
		if c.y > best_z:
			best_z = c.y
			best = o
	if best.is_empty():
		return
	best["roof_shape"] = "gable"
	best["truss"] = true
	best["pitch_deg"] = 26.0
	best["frame"] = "dark"
	best["post_m"] = 0.18
	best["header_m"] = 0.28
	best["posts"] = false            # the corner posts only


## A dark timber trellis over the garage door: posts with knee braces, a beam, rafters
## with tails. Made once (found again by its `over` key).
func _pergola(doc: Dictionary, spec: Dictionary) -> void:
	var plan: Dictionary = (doc["storeys"] as Array)[0]
	var gd := _garage_door(plan)
	if gd.is_empty():
		return
	var o: Dictionary = {}
	for e: Dictionary in HouseOutdoor.list(doc):
		if str(e.get("kind", "")) == "pergola" and str(e.get("over", "")) == "garage_door":
			o = e
	var fp := HouseDoc.footprint(doc)
	var front := -INF
	for q in fp:
		front = maxf(front, q.y)
	var c: Vector2 = gd["centre"]
	var half := float((gd["opening"] as Dictionary)["w"]) * 0.5 + 0.45
	var poly := PackedVector2Array([Vector2(c.x - half, front), Vector2(c.x + half, front),
		Vector2(c.x + half, front + 0.95), Vector2(c.x - half, front + 0.95)])
	if o.is_empty():
		var id := HouseOutdoor.add(doc, "pergola", poly, {"over": "garage_door"})
		if id == "":
			return
		o = HouseOutdoor.find(doc, id)
	var fs := HouseOutdoor.floor_step(spec)
	o["h_m"] = snappedf(fs + float((gd["opening"] as Dictionary)["h"]) + 0.78, 0.001)
	o["post_gap_m"] = 12.0           # a post at each end, none in front of the door
	o["shade"] = "rafters"
	o["rafter_m"] = 0.45
	o["braces"] = true
	o["frame"] = "dark"
	o["post_m"] = 0.16
	o["posts"] = true
	o["attached"] = true


# --- the look and the roof -----------------------------------------------------------------

func _look(spec: Dictionary) -> void:
	spec["wall_mode"] = 6                 # board and batten
	spec["wall_color"] = SIDING
	spec["trim"] = 0                      # white
	spec["corner_trim"] = false
	spec["chimney"] = true
	spec["chimney_material"] = "stone"
	spec["chimney_at"] = [3.9, 1.3]
	spec["chimney_w_m"] = 1.1
	spec["chimney_d_m"] = 0.8
	spec["chimney_h_m"] = 1.5
	spec["roof_pitch_deg"] = PITCH


## One main piece the whole length of the house and the back wing as a cross gable that
## runs into it. Hand-set pieces (not "auto"), so the designer keeps them.
func _roof(spec: Dictionary, doc: Dictionary) -> void:
	var fp := HouseDoc.footprint(doc)
	if fp.size() < 4:
		return
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in fp:
		lo = Vector2(minf(lo.x, q.x), minf(lo.y, q.y))
		hi = Vector2(maxf(hi.x, q.x), maxf(hi.y, q.y))
	# the main body: the deepest stretch of the outline that reaches the front; the wing is
	# what stands out behind it at the garage end
	var body_back := -INF          # the back wall line of the main body (the most common back z)
	var wing_lo_x := INF
	var back_len: Dictionary = {}
	var n := fp.size()
	for i in n:
		var a := fp[i]
		var b := fp[(i + 1) % n]
		if absf(a.y - b.y) < 0.05 and a.y < (lo.y + hi.y) * 0.5:
			var key := snappedf(a.y, 0.1)
			back_len[key] = float(back_len.get(key, 0.0)) + absf(a.x - b.x)
		if absf(a.y - lo.y) < 0.05 or absf(b.y - lo.y) < 0.05:
			wing_lo_x = minf(wing_lo_x, minf(a.x, b.x))
	var longest := 0.0
	var key_best := 0.0
	for k: Variant in back_len:
		if float(back_len[k]) > longest and float(k) > lo.y + 0.5:
			longest = float(back_len[k])
			key_best = float(k)
			body_back = float(k)
	# the real wall line of that stretch (the key is rounded): its longest edge
	var edge_best := 0.0
	for i in n:
		var a := fp[i]
		var b := fp[(i + 1) % n]
		if absf(a.y - b.y) < 0.05 and is_equal_approx(snappedf(a.y, 0.1), key_best) and absf(a.x - b.x) > edge_best and longest > 0.0:
			edge_best = absf(a.x - b.x)
			body_back = a.y
	if body_back == -INF:
		body_back = lo.y
	var eave := float(spec.get("overhang_m", 0.55))
	var mid_z := (body_back + hi.y) * 0.5
	var half := (hi.y - body_back) * 0.5
	var pieces: Array = [{"id": "rp1", "kind": "main", "a": [hi.x, mid_z], "b": [lo.x, mid_z],
		"w": [half, half], "pitch": [PITCH, PITCH], "ends": ["gable", "gable"], "clip": [0.35, 0.35],
		"eave_m": eave}]
	if lo.y < body_back - 0.5 and wing_lo_x < hi.x:
		var wx := (wing_lo_x + hi.x) * 0.5
		var whalf := (hi.x - wing_lo_x) * 0.5
		pieces.append({"id": "rp2", "kind": "wing", "a": [wx, mid_z], "b": [wx, lo.y],
			"w": [whalf, whalf], "pitch": [PITCH, PITCH], "ends": ["join", "gable"], "clip": [0.35, 0.35],
			"eave_m": eave})
	spec["roof_pieces"] = pieces
