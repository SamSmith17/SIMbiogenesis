class_name HouseBackupParts
extends RefCounted
## A house's backup power gear and where it stands (F-061 P3a): the meter and the
## generator inlet on the outside of an outer wall, a transfer switch beside the panel,
## and the pad, generator and cord out in the yard. Pure geometry in the house's plan
## frame (x, z metres, house-local); heights come from a `ground_fn(p: Vector2) -> float`
## giving the ground's height over the house's lower floor (NAN = not known).
##
## The pad and generator are saved in `doc.service`, not as fixtures: they are not on a
## wall. They stay house-local, so they move with the house and share its undo. Who has
## power is the house's timeline's (HousePowerModel, F-061 P4) while its service is `on`.

const KEY := "service"
const VERSION := 1

const MOUNTS := ["portable", "standby"]
## "automatic": a standby generator's automatic transfer switch; "backup_panel": a home
## battery whose inverter carries the circuits marked `backup` (F-061 P7).
const TRANSFERS := ["none", "interlock", "manual", "automatic", "backup_panel"]
## An automatic switch's delays, seconds: notice the utility is gone, warm the engine, wait
## for the utility to stay back, run on to cool down. Typical figures [E]: check the unit's manual.
const AUTO_DELAYS := {"detect_s": 10.0, "warmup_s": 15.0, "retransfer_s": 300.0, "cooldown_s": 300.0}
## A home battery: 10 kWh usable over a 10 % floor, a 5 kW inverter (10 kW for a few
## seconds' start surge), 30 W idle, 3 kW charging [E].
const BATTERY := {"kwh": 10.0, "floor": 0.1, "inverter_w": 5000.0, "surge_w": 10000.0, "idle_w": 30.0, "charge_w": 3000.0}
## The footprint of a generator, metres: x across, z front to back, y height. A 7 kW
## portable is about 27 x 22 x 22 in, a 14 to 22 kW standby about 48 x 25 x 29 in [E].
const GEN_SIZE := {"portable": Vector3(0.69, 0.56, 0.56), "standby": Vector3(1.22, 0.74, 0.64)}
## Pads, metres: [x, z, thickness] [E].
const PAD_SIZE := {"portable": [1.2, 0.9, 0.1], "standby": [1.4, 0.9, 0.08]}
## Heights over the ground outside: a meter's middle, an inlet's middle [E].
const OUTSIDE_H := {"meter": 1.5, "gen_inlet": 0.9}
const CORD_DEFAULT_M := 9.1        ## 30 ft: a 20 ft cord cannot reach past the 20 ft rule
const CORD_CHOICES_M := [6.1, 7.6, 9.1, 12.2, 15.2]   ## 20, 25, 30, 40, 50 ft
const CORD_SLACK := 1.15           ## a cord needs this much more than the straight span [E]
const INLET_BESIDE_M := 0.6        ## how far along the wall the inlet stands from the meter
const SWITCH_BESIDE_M := 0.6       ## and a transfer switch from the panel
const GEN_IN_AMPS := 30.0


static func defaults() -> Dictionary:
	return {"v": VERSION, "on": false,
		"transfer": {"kind": "none", "scope": "whole", "amps": GEN_IN_AMPS, "detect_s": AUTO_DELAYS["detect_s"],
			"warmup_s": AUTO_DELAYS["warmup_s"], "retransfer_s": AUTO_DELAYS["retransfer_s"], "cooldown_s": AUTO_DELAYS["cooldown_s"]},
		"battery": BATTERY.duplicate(true),
		"alternate": "generator",
		"generator": {"mount": "portable", "run_w": 7000.0, "surge_w": 8750.0, "fuel": "gasoline",
			"tank_l": 25.0, "start": "pull", "placed": false, "pos": [0.0, 0.0], "yaw_deg": 0.0,
			"cord_m": CORD_DEFAULT_M, "on_pad": true},
		"pad": {"placed": false, "pos": [0.0, 0.0], "yaw_deg": 0.0, "size_m": (PAD_SIZE["portable"] as Array).duplicate()},
		# the house's heat (F-061 P5): what fuel the furnace burns, the furnace, how the house cools
		"gas": "natural_gas",
		"furnace": {"input_btuh": 60000.0, "efficiency": 0.8, "run_w": 600.0, "surge_x": 3.0, "motor": "psc"},
		"thermal": HouseThermal.DEFAULT.duplicate(true)}

const GASES := ["natural_gas", "propane", "none"]
## A furnace's blower (W running) by motor: a PSC 400-900 W, an ECM 90-300 W [E].
const BLOWERS := {"psc": 600.0, "ecm": 200.0}


## The house's service, filled out with defaults and cleaned (a copy).
static func of(doc: Dictionary) -> Dictionary:
	var raw: Variant = doc.get(KEY)
	var out := defaults()
	if not (raw is Dictionary):
		return out
	var r: Dictionary = raw
	out["on"] = bool(r.get("on", false))
	out["alternate"] = str(r.get("alternate", "generator"))
	if GASES.has(str(r.get("gas", ""))):
		out["gas"] = str(r["gas"])
	for k: String in ["transfer", "generator", "pad", "furnace", "thermal", "battery"]:
		var sub: Variant = r.get(k)
		if sub is Dictionary:
			(out[k] as Dictionary).merge((sub as Dictionary).duplicate(true), true)
	var tr: Dictionary = out["transfer"]
	if not TRANSFERS.has(str(tr["kind"])):
		tr["kind"] = "none"
	# a battery backup panel is fed by the battery, everything else by the generator
	out["alternate"] = "battery" if str(tr["kind"]) == "backup_panel" else "generator"
	for k: String in AUTO_DELAYS:
		tr[k] = clampf(float(tr.get(k, AUTO_DELAYS[k])), 0.0, 3600.0)
	var bt: Dictionary = out["battery"]
	bt["kwh"] = clampf(float(bt["kwh"]), 0.5, 200.0)
	bt["floor"] = clampf(float(bt["floor"]), 0.0, 0.5)
	bt["inverter_w"] = clampf(float(bt["inverter_w"]), 500.0, 50000.0)
	bt["surge_w"] = maxf(float(bt["surge_w"]), float(bt["inverter_w"]))
	bt["idle_w"] = clampf(float(bt["idle_w"]), 0.0, 500.0)
	bt["charge_w"] = clampf(float(bt["charge_w"]), 0.0, 20000.0)
	var g: Dictionary = out["generator"]
	if not MOUNTS.has(str(g["mount"])):
		g["mount"] = "portable"
	g["cord_m"] = clampf(float(g["cord_m"]), 1.0, 60.0)
	g["pos"] = _xz(g.get("pos"))
	var p: Dictionary = out["pad"]
	p["pos"] = _xz(p.get("pos"))
	out["thermal"] = HouseThermal.resolve(out["thermal"])
	var fu: Dictionary = out["furnace"]
	fu["input_btuh"] = clampf(float(fu["input_btuh"]), 20000.0, 200000.0)
	fu["efficiency"] = clampf(float(fu["efficiency"]), 0.5, 0.99)
	fu["run_w"] = clampf(float(fu["run_w"]), 50.0, 1500.0)
	fu["surge_x"] = clampf(float(fu["surge_x"]), 1.0, 5.0)
	var sz: Variant = p.get("size_m")
	if not (sz is Array) or (sz as Array).size() < 3:
		p["size_m"] = (PAD_SIZE[str(g["mount"])] as Array).duplicate()
	return out


static func write(doc: Dictionary, svc: Dictionary) -> void:
	doc[KEY] = svc.duplicate(true)


static func _xz(v: Variant) -> Array:
	if v is Array and (v as Array).size() >= 2:
		return [float((v as Array)[0]), float((v as Array)[1])]
	if v is Vector2:
		return [(v as Vector2).x, (v as Vector2).y]
	return [0.0, 0.0]


static func v2(a: Variant) -> Vector2:
	var x := _xz(a)
	return Vector2(float(x[0]), float(x[1]))


## Whether anything of the backup gear is in the house: a meter, an inlet, a transfer
## switch, or a placed generator.
static func has_any(doc: Dictionary) -> bool:
	for k: String in ["meter", "gen_inlet", "transfer_switch", "home_battery"]:
		if not HouseFixtures.of_kind(doc, k).is_empty():
			return true
	return bool((of(doc)["generator"] as Dictionary)["placed"])


# --- the generator and its pad ------------------------------------------------------------------

## The generator's centre: on its pad (when it stands on one) or its own place.
static func gen_pos(svc: Dictionary) -> Vector2:
	var g: Dictionary = svc["generator"]
	var p: Dictionary = svc["pad"]
	if bool(g.get("on_pad", true)) and bool(p.get("placed", false)):
		return v2(p["pos"])
	return v2(g["pos"])


static func gen_yaw(svc: Dictionary) -> float:
	var g: Dictionary = svc["generator"]
	var p: Dictionary = svc["pad"]
	if bool(g.get("on_pad", true)) and bool(p.get("placed", false)):
		return float(p.get("yaw_deg", 0.0))
	return float(g.get("yaw_deg", 0.0))


static func gen_size(svc: Dictionary) -> Vector3:
	return GEN_SIZE[str((svc["generator"] as Dictionary).get("mount", "portable"))]


## A rectangle turned by `yaw_deg` about its middle `c`, CCW.
static func rect(c: Vector2, w: float, d: float, yaw_deg: float) -> PackedVector2Array:
	var a := deg_to_rad(yaw_deg)
	var ux := Vector2(cos(a), sin(a)) * (w * 0.5)
	var uz := Vector2(-sin(a), cos(a)) * (d * 0.5)
	return PackedVector2Array([c - ux - uz, c + ux - uz, c + ux + uz, c - ux + uz])


static func gen_poly(svc: Dictionary) -> PackedVector2Array:
	var s := gen_size(svc)
	return rect(gen_pos(svc), s.x, s.z, gen_yaw(svc))


static func pad_poly(svc: Dictionary) -> PackedVector2Array:
	var p: Dictionary = svc["pad"]
	var sz: Array = p["size_m"]
	return rect(v2(p["pos"]), float(sz[0]), float(sz[1]), float(p.get("yaw_deg", 0.0)))


## Puts the generator (and a pad under it) at `p`. A standby unit gets its own pad size.
static func place_generator(doc: Dictionary, p: Vector2, yaw_deg: float = NAN) -> void:
	var svc := of(doc)
	var g: Dictionary = svc["generator"]
	var pad: Dictionary = svc["pad"]
	g["placed"] = true
	g["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	pad["placed"] = true
	pad["pos"] = [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]
	if not is_nan(yaw_deg):
		g["yaw_deg"] = yaw_deg
		pad["yaw_deg"] = yaw_deg
	pad["size_m"] = (PAD_SIZE[str(g["mount"])] as Array).duplicate()
	write(doc, svc)


## A copy of `svc` with the generator (and its pad) at `p`.
static func with_generator(svc: Dictionary, p: Vector2, yaw_deg: float) -> Dictionary:
	var out := svc.duplicate(true)
	var g: Dictionary = out["generator"]
	var pad: Dictionary = out["pad"]
	g["placed"] = true
	g["pos"] = [p.x, p.y]
	g["yaw_deg"] = yaw_deg
	pad["placed"] = true
	pad["pos"] = [p.x, p.y]
	pad["yaw_deg"] = yaw_deg
	return out


static func remove_generator(doc: Dictionary) -> void:
	var svc := of(doc)
	(svc["generator"] as Dictionary)["placed"] = false
	(svc["pad"] as Dictionary)["placed"] = false
	write(doc, svc)


static func set_mount(doc: Dictionary, mount: String) -> void:
	if not MOUNTS.has(mount):
		return
	var svc := of(doc)
	(svc["generator"] as Dictionary)["mount"] = mount
	(svc["pad"] as Dictionary)["size_m"] = (PAD_SIZE[mount] as Array).duplicate()
	if mount == "standby":
		(svc["generator"] as Dictionary)["start"] = "auto"
	write(doc, svc)


## Sets one of the battery's figures (kwh, inverter_w, floor, idle_w, charge_w) or an automatic
## switch's delay (detect_s, warmup_s, retransfer_s, cooldown_s); `of` keeps them in range.
static func set_setting(doc: Dictionary, key: String, v: float) -> void:
	var svc := of(doc)
	if BATTERY.has(key):
		(svc["battery"] as Dictionary)[key] = v
		if key == "inverter_w":
			(svc["battery"] as Dictionary)["surge_w"] = v * 2.0
	elif AUTO_DELAYS.has(key):
		(svc["transfer"] as Dictionary)[key] = v
	else:
		return
	write(doc, svc)
	svc = of(doc)
	write(doc, svc)


static func set_cord(doc: Dictionary, metres: float) -> void:
	var svc := of(doc)
	(svc["generator"] as Dictionary)["cord_m"] = clampf(metres, 1.0, 60.0)
	write(doc, svc)


## The slope of a plane fitted through `pts` at heights `hs` (rise over run, 0.02 = 2 %).
## NAN when a height is not known.
static func slope(pts: PackedVector2Array, hs: Array) -> float:
	var n := pts.size()
	if n < 3 or hs.size() < n:
		return NAN
	var c := Vector2.ZERO
	var hm := 0.0
	for i in n:
		if is_nan(float(hs[i])):
			return NAN
		c += pts[i]
		hm += float(hs[i])
	c /= float(n)
	hm /= float(n)
	var sxx := 0.0
	var sxz := 0.0
	var szz := 0.0
	var sxh := 0.0
	var szh := 0.0
	for i in n:
		var d := pts[i] - c
		var dh := float(hs[i]) - hm
		sxx += d.x * d.x
		sxz += d.x * d.y
		szz += d.y * d.y
		sxh += d.x * dh
		szh += d.y * dh
	var det := sxx * szz - sxz * sxz
	if absf(det) < 1e-12:
		return NAN
	var gx := (sxh * szz - szh * sxz) / det
	var gz := (szh * sxx - sxh * sxz) / det
	return Vector2(gx, gz).length()


static func heights(pts: PackedVector2Array, ground_fn: Callable) -> Array:
	var out: Array = []
	for q in pts:
		out.append(float(ground_fn.call(q)) if ground_fn.is_valid() else NAN)
	return out


## The pad's slope over the ground under its corners.
static func pad_slope(svc: Dictionary, ground_fn: Callable) -> float:
	var poly := pad_poly(svc)
	return slope(poly, heights(poly, ground_fn))


# --- the walls ----------------------------------------------------------------------------------

## Which face of a wall is the outside: "l" / "r", or "" for a wall inside the house.
static func outside_side(plan: Dictionary, wid: String) -> String:
	if not HousePlan.outer_walls(plan).has(wid):
		return ""
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var dir := (b - a).normalized()
	var nrm := Vector2(-dir.y, dir.x)
	var mid := (a + b) * 0.5
	var poly := HousePlan.outer_poly(plan)
	var probe := mid + nrm * (float(w["t"]) * 0.5 + 0.2)
	return "r" if Geometry2D.is_point_in_polygon(probe, poly) else "l"


## A wall fixture's outward normal (into the room, or out of the house for an outside one).
static func fixture_normal(doc: Dictionary, si: int, fx: Dictionary) -> Vector2:
	var ps := HouseFixtures.pose(doc, si, fx)
	if ps.is_empty():
		return Vector2.ZERO
	var n: Vector3 = ps["n"]
	return Vector2(n.x, n.z)


## The nearest spot on the outside face of an outer wall of storey `si` to `near`, clear
## of doors and windows: {wall, at, side, p (on the face), d}. {} when the house has no
## outer wall.
static func outside_spot(doc: Dictionary, near: Vector2, si: int = 0, avoid: Array = []) -> Dictionary:
	var plan := HouseDoc.storey(doc, si)
	if plan.is_empty():
		return {}
	var best: Dictionary = {}
	var best_d := INF
	for wid: String in HousePlan.outer_walls(plan):
		var w: Dictionary = plan["walls"][wid]
		var a := HousePlan.pos(plan, str(w["a"]))
		var b := HousePlan.pos(plan, str(w["b"]))
		var wl := a.distance_to(b)
		if wl < 0.6:
			continue
		var dir := (b - a) / wl
		var side := outside_side(plan, wid)
		var nrm := Vector2(-dir.y, dir.x) * (1.0 if side == "l" else -1.0)
		var at0 := clampf((near - a).dot(dir), 0.3, wl - 0.3)
		for k in 24:                    # the nearest clear spot, stepping out both ways
			var step := float((k + 1) / 2) * 0.25 * (1.0 if k % 2 == 0 else -1.0)
			var at := at0 + step
			if at < 0.3 or at > wl - 0.3 or _in_opening(plan, wid, at, 0.25):
				continue
			var taken := false
			for q_v: Variant in avoid:
				if (q_v as Vector2).distance_to(a + dir * at + nrm * float(w["t"]) * 0.5) < 0.35:
					taken = true
			if taken:
				continue
			var p := a + dir * at + nrm * float(w["t"]) * 0.5
			var d := p.distance_to(near)
			if d < best_d:
				best_d = d
				best = {"wall": wid, "at": snappedf(at, 0.01), "side": side, "p": p, "d": d}
			break
	return best


static func _in_opening(plan: Dictionary, wid: String, at: float, pad: float) -> bool:
	for oid: String in HousePlan.openings_on(plan, wid):
		var o: Dictionary = plan["openings"][oid]
		if absf(float(o["at"]) - at) < float(o["w"]) * 0.5 + pad:
			return true
	return false


## Every door, window and opening of the house on its outside: [{id, kind, a, b (the
## span on the outside face), storey}].
static func openings(doc: Dictionary) -> Array:
	var out: Array = []
	for si in HouseDoc.count(doc):
		var plan := HouseDoc.storey(doc, si)
		if plan.is_empty():
			continue
		var outer: Array = HousePlan.outer_walls(plan)
		for oid: String in (plan.get("openings", {}) as Dictionary):
			var o: Dictionary = plan["openings"][oid]
			var wid := str(o.get("wall", ""))
			if not outer.has(wid) or not (plan["walls"] as Dictionary).has(wid):
				continue
			var w: Dictionary = plan["walls"][wid]
			var a := HousePlan.pos(plan, str(w["a"]))
			var b := HousePlan.pos(plan, str(w["b"]))
			var dir := (b - a).normalized()
			var side := outside_side(plan, wid)
			var nrm := Vector2(-dir.y, dir.x) * (1.0 if side == "l" else -1.0)
			var face := nrm * float(w["t"]) * 0.5
			var c := a + dir * float(o["at"])
			var hw := float(o.get("w", 0.9)) * 0.5
			out.append({"id": oid, "kind": str(o.get("type", "door")), "a": c - dir * hw + face,
				"b": c + dir * hw + face, "storey": si})
	return out


## The shortest distance from a polygon to a segment (0 where they touch or overlap).
static func poly_seg_dist(poly: PackedVector2Array, a: Vector2, b: Vector2) -> float:
	if poly.size() < 3:
		return INF
	if Geometry2D.is_point_in_polygon(a, poly) or Geometry2D.is_point_in_polygon(b, poly):
		return 0.0
	var best := INF
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		if Geometry2D.segment_intersects_segment(p, q, a, b) != null:
			return 0.0
		var cp := Geometry2D.get_closest_points_between_segments(p, q, a, b)
		best = minf(best, (cp[0] as Vector2).distance_to(cp[1]))
	return best


static func poly_point_dist(poly: PackedVector2Array, p: Vector2) -> float:
	return poly_seg_dist(poly, p, p + Vector2(1e-4, 0.0))


# --- outside wall fixtures -----------------------------------------------------------------------

## A meter's or inlet's height over the ground outside it ("y" over the floor less the
## ground there). NAN when the ground is not known.
static func height_over_ground(doc: Dictionary, fx: Dictionary, ground_fn: Callable) -> float:
	var si := _storey_of(doc, str(fx.get("id", "")))
	var ps := HouseFixtures.pose(doc, si, fx)
	if ps.is_empty() or not ground_fn.is_valid():
		return NAN
	var pos: Vector3 = ps["pos"]
	var n: Vector3 = ps["n"]
	var g := float(ground_fn.call(Vector2(pos.x + n.x * 0.3, pos.z + n.z * 0.3)))
	if is_nan(g):
		return NAN
	return pos.y - g


## Sets an outside fixture's height from the ground outside it (`OUTSIDE_H`, or
## `h_ground` on the fixture). Leaves it when the ground is not known.
static func seat(doc: Dictionary, fid: String, ground_fn: Callable) -> bool:
	var e := HouseFixtures.find(doc, fid)
	if e.is_empty() or not ground_fn.is_valid():
		return false
	var fx: Dictionary = e["fx"]
	var kind := str(fx.get("kind", ""))
	if not OUTSIDE_H.has(kind):
		return false
	var si := int(e["storey"])
	var ps := HouseFixtures.pose(doc, si, fx)
	if ps.is_empty():
		return false
	var pos: Vector3 = ps["pos"]
	var n: Vector3 = ps["n"]
	var g := float(ground_fn.call(Vector2(pos.x + n.x * 0.3, pos.z + n.z * 0.3)))
	if is_nan(g):
		return false
	var want := float(fx.get("h_ground", OUTSIDE_H[kind]))
	fx["y"] = snappedf(g - HouseDoc.storey_y(doc, si) + want, 0.01)
	fx["h_ground"] = want
	return true


## Stores the ground under the pad (corners and middle, over the lower floor) on the pad's
## record, so the pad, generator and cord can be drawn with no terrain to ask (the
## designer's studio). False with no generator or no ground.
static func seat_ground(doc: Dictionary, ground_fn: Callable) -> bool:
	var svc := of(doc)
	if not bool((svc["generator"] as Dictionary)["placed"]) or not ground_fn.is_valid():
		return false
	var poly := pad_poly(svc)
	var hs := heights(poly, ground_fn)
	var mid := float(ground_fn.call(gen_pos(svc)))
	for h: Variant in hs:
		if is_nan(float(h)):
			return false
	if is_nan(mid):
		return false
	var pad: Dictionary = svc["pad"]
	pad["ground"] = {"corners": hs, "mid": mid, "at": [gen_pos(svc).x, gen_pos(svc).y]}
	write(doc, svc)
	return true


## The ground as last stored (seat_ground and the inlet's own height): flat at the pad's
## middle near it, running straight to the ground under the inlet. A Callable(Vector2)
## -> float over the lower floor; 0.0 when nothing is stored.
static func stored_ground_fn(doc: Dictionary) -> Callable:
	var svc := of(doc)
	var gr: Dictionary = (svc["pad"] as Dictionary).get("ground", {}) as Dictionary
	var g0 := float(gr.get("mid", 0.0))
	var p0 := v2(gr.get("at", [0.0, 0.0])) if gr.has("at") else gen_pos(svc)
	var inl := inlet_at(doc)
	if inl.is_empty():
		return func(_q: Vector2) -> float: return g0
	var fx: Dictionary = HouseFixtures.find(doc, str(inl["id"]))["fx"]
	var g1 := float(inl["y"]) - float(fx.get("h_ground", OUTSIDE_H["gen_inlet"]))
	var p1: Vector2 = inl["p"]
	var len2 := maxf(p0.distance_squared_to(p1), 1e-6)
	return func(q: Vector2) -> float:
		var t := clampf((q - p0).dot(p1 - p0) / len2, 0.0, 1.0)
		return lerpf(g0, g1, t)


static func _storey_of(doc: Dictionary, fid: String) -> int:
	var e := HouseFixtures.find(doc, fid)
	return int(e.get("storey", 0))


## The inlet's point on its wall face (plan) and its height over the floor; {} with none.
static func inlet_at(doc: Dictionary) -> Dictionary:
	var es := HouseFixtures.of_kind(doc, "gen_inlet")
	if es.is_empty():
		return {}
	var e: Dictionary = es[0]
	var fx: Dictionary = e["fx"]
	var ps := HouseFixtures.pose(doc, int(e["storey"]), fx)
	if ps.is_empty():
		return {}
	var pos: Vector3 = ps["pos"]
	var n: Vector3 = ps["n"]
	return {"id": str(fx["id"]), "p": Vector2(pos.x, pos.z), "y": pos.y, "n": Vector2(n.x, n.z)}


# --- tags ------------------------------------------------------------------------------------------

const TAG_NEAR_M := 8.0            ## a tag shows only this near the camera
const TAG_CONE_DEG := 14.0         ## and within this angle of where the camera looks


## What each piece of backup gear says when looked at: [{id, text, pos, n}] in the plan
## frame (pos a little out from the face it hangs on; n that face's normal, ZERO for the
## generator, which is seen from any side).
static func tags(doc: Dictionary) -> Array:
	var out: Array = []
	var svc := of(doc)
	var amps := int(roundf(float((svc["transfer"] as Dictionary)["amps"])))
	for kind: String in ["meter", "gen_inlet", "transfer_switch", "home_battery"]:
		for e: Dictionary in HouseFixtures.of_kind(doc, kind):
			var fx: Dictionary = e["fx"]
			var ps := HouseFixtures.pose(doc, int(e["storey"]), fx)
			if ps.is_empty():
				continue
			var text := ""
			match kind:
				"meter":
					text = "Electric meter"
				"gen_inlet":
					text = "Generator inlet, %d A, 240 V" % amps
				"transfer_switch":
					text = ("Automatic transfer switch, %d A" if str((svc["transfer"] as Dictionary)["kind"]) == "automatic" \
						else "Transfer switch, %d A") % amps
				"home_battery":
					var bt: Dictionary = svc["battery"]
					text = "Home battery, %.1f kWh, %.1f kW" % [float(bt["kwh"]), float(bt["inverter_w"]) / 1000.0]
			var kd: Dictionary = HouseFixtures.KINDS[kind]
			var n: Vector3 = ps["n"]
			var up: Vector3 = ps["up"]
			out.append({"id": str(fx["id"]), "kind": kind, "text": text, "n": n,
				"pos": (ps["pos"] as Vector3) + n * 0.06 + up * (float(kd["h"]) * 0.5 + 0.1)})
	var g: Dictionary = svc["generator"]
	if bool(g["placed"]):
		var c := gen_pos(svc)
		var top := float(stored_ground_fn(doc).call(c)) + gen_size(svc).y + 0.3
		var kw := float(g["run_w"]) / 1000.0
		var text := ""
		if str(g["mount"]) == "standby":
			text = "Standby generator, %.1f kW" % kw
		else:
			text = "Portable generator, %.1f kW, %d ft cord" % [kw, int(roundf(float(g["cord_m"]) / 0.3048))]
		out.append({"id": "generator", "kind": "generator", "text": text, "n": Vector3.ZERO,
			"pos": Vector3(c.x, top, c.y)})
	return out


## What the crosshair can work in the world (F-061 P4b), in the plan frame:
## [{id "generator" | "transfer", box (Transform3D at the box's middle, axes its half sizes
##  are along), size (Vector3), lamp (Vector3, where the state light sits)}].
static func pick_boxes(doc: Dictionary) -> Array:
	var out: Array = []
	var svc := of(doc)
	var g: Dictionary = svc["generator"]
	if bool(g["placed"]):
		var gfn := stored_ground_fn(doc)
		var c := gen_pos(svc)
		var top := float(gfn.call(c)) + float((svc["pad"]["size_m"] as Array)[2])
		var a := deg_to_rad(gen_yaw(svc))
		var basis := Basis(Vector3(cos(a), 0.0, sin(a)), Vector3.UP, Vector3(-sin(a), 0.0, cos(a)))
		var sz := gen_size(svc)
		out.append({"id": "generator", "box": Transform3D(basis, Vector3(c.x, top + sz.y * 0.5, c.y)), "size": sz,
			"lamp": Vector3(c.x, top + sz.y + 0.03, c.y)})
	for e: Dictionary in HouseFixtures.of_kind(doc, "transfer_switch"):
		var fx: Dictionary = e["fx"]
		var ps := HouseFixtures.pose(doc, int(e["storey"]), fx)
		if ps.is_empty():
			continue
		var kd: Dictionary = HouseFixtures.KINDS["transfer_switch"]
		var n: Vector3 = ps["n"]
		var up: Vector3 = ps["up"]
		var x := up.cross(n).normalized()
		var sz2 := Vector3(float(kd["w"]), float(kd["h"]), 0.14)
		var mid := (ps["pos"] as Vector3) + n * 0.05
		out.append({"id": "transfer", "box": Transform3D(Basis(x, up, n), mid), "size": sz2,
			"lamp": mid + n * 0.06 + up * (sz2.y * 0.5 - 0.035) + x * (sz2.x * 0.5 - 0.035)})
	return out


## Whether a tag at `pos` facing `n` is looked at from `cam` looking along `fwd`: near
## enough, inside the cone, and on the side of the face it hangs on.
static func tag_looked_at(cam: Vector3, fwd: Vector3, pos: Vector3, n: Vector3) -> bool:
	var to := pos - cam
	var d := to.length()
	if d > TAG_NEAR_M or d < 0.05:
		return false
	if n != Vector3.ZERO and n.dot(-to) <= 0.0:
		return false
	return fwd.normalized().dot(to / d) >= cos(deg_to_rad(TAG_CONE_DEG))


# --- the cord -------------------------------------------------------------------------------------

## Whether a cord of `cord_m` reaches across `span_m` with the slack it needs.
static func cord_reaches(cord_m: float, span_m: float) -> bool:
	return span_m * CORD_SLACK <= cord_m + 1e-6


## The cord from the generator to the inlet: {ok (both exist), span (m), need, have,
## reaches, short (m missing), from, to (plan points), points (Vector3s in the plan
## frame, lying on the ground and rising to the inlet)}.
static func cord(doc: Dictionary, ground_fn: Callable = Callable()) -> Dictionary:
	var svc := of(doc)
	var g: Dictionary = svc["generator"]
	var inl := inlet_at(doc)
	if not bool(g["placed"]) or inl.is_empty():
		return {"ok": false}
	var to: Vector2 = inl["p"]
	var poly := gen_poly(svc)
	var c := gen_pos(svc)
	var from := c
	var best := INF
	for i in poly.size():               # the outlet: the generator's edge nearest the inlet
		var q := Geometry2D.get_closest_point_to_segment(to, poly[i], poly[(i + 1) % poly.size()])
		if q.distance_to(to) < best:
			best = q.distance_to(to)
			from = q
	var span := from.distance_to(to)
	var have := float(g["cord_m"])
	var need := span * CORD_SLACK
	var reaches := cord_reaches(have, span)
	var pts: Array = []
	var gs := GEN_SIZE[str(g["mount"])] as Vector3
	var n_seg := maxi(4, int(span / 0.4))
	# the slack lies as a gentle bow beside the straight line, the length the cord really is
	var bow := 0.0
	if reaches and span > 0.01:
		bow = 2.0 / PI * sqrt(maxf(span * (have - span), 0.0)) * 0.5
	var d := (to - from).normalized() if span > 1e-4 else Vector2.RIGHT
	var side := Vector2(-d.y, d.x)
	var g_at_gen := float(ground_fn.call(from)) if ground_fn.is_valid() else 0.0
	if is_nan(g_at_gen):
		g_at_gen = 0.0
	pts.append(Vector3(from.x, g_at_gen + gs.y * 0.6, from.y))
	for i in range(0, n_seg + 1):
		var t := float(i) / float(n_seg)
		var q := from.lerp(to, t) + side * bow * sin(PI * t)
		var gy := float(ground_fn.call(q)) if ground_fn.is_valid() else 0.0
		if is_nan(gy):
			gy = g_at_gen
		pts.append(Vector3(q.x, gy + 0.02, q.y))
	var inlet_y := float(inl["y"])
	var n_in: Vector2 = inl["n"]
	pts.append(Vector3(to.x + n_in.x * 0.05, inlet_y, to.y + n_in.y * 0.05))
	return {"ok": true, "span": span, "need": need, "have": have, "reaches": reaches,
		"short": maxf(need - have, 0.0), "from": from, "to": to, "points": pts}


static func path_length(pts: Array) -> float:
	var l := 0.0
	for i in range(1, pts.size()):
		l += (pts[i] as Vector3).distance_to(pts[i - 1] as Vector3)
	return l


# --- the transfer equipment -----------------------------------------------------------------------

## Sets how the generator reaches the panel. "interlock" adds a back-fed 2-pole breaker
## (role "gen_in") to the first panel, at the top when the top spaces are free.
## "manual" puts a transfer switch beside the panel. "none" takes the gen_in breaker out.
## -> {ok, why}.
static func set_transfer(doc: Dictionary, kind: String) -> Dictionary:
	if not TRANSFERS.has(kind):
		return {"ok": false, "why": "Unknown transfer equipment."}
	var svc := of(doc)
	(svc["transfer"] as Dictionary)["kind"] = kind
	write(doc, svc)
	var panels := HouseFixtures.of_kind(doc, "panel")
	if panels.is_empty():
		return {"ok": kind == "none", "why": "" if kind == "none" else "Put a panel in first."}
	var pe: Dictionary = panels[0]
	var pfx: Dictionary = pe["fx"]
	var lc := LoadCenter.of(pfx)
	var has_gen := false
	var keep: Array = []
	for b: Dictionary in lc.get("breakers", []):
		if str(b.get("role", "")) == "gen_in":
			has_gen = true
			if kind != "interlock":
				continue
		keep.append(b)
	lc["breakers"] = keep
	var why := ""
	if kind == "interlock" and not has_gen and not LoadCenter.read_only(lc):
		var row := LoadCenter.place_at(lc, "", 1, 2, GEN_IN_AMPS, "Generator")
		if row.is_empty():
			row = LoadCenter.place_at(lc, "", 2, 2, GEN_IN_AMPS, "Generator")
		if row.is_empty():
			row = LoadCenter.assign_free(lc, "", 2, GEN_IN_AMPS, "Generator")
			if not row.is_empty():
				why = "The generator breaker went lower down: an interlock kit needs it next to the main."
		if row.is_empty():
			why = "The panel has no two free spaces for the generator breaker."
		else:
			row["role"] = "gen_in"
	if not LoadCenter.read_only(lc):
		pfx["load_center"] = lc
	if (kind == "manual" or kind == "automatic") and HouseFixtures.of_kind(doc, "transfer_switch").is_empty():
		var r := add_beside_panel(doc, "transfer_switch")
		if not bool(r["ok"]):
			why = str(r["why"])
	if kind == "backup_panel":
		if HouseFixtures.of_kind(doc, "home_battery").is_empty():
			var rb := add_beside_panel(doc, "home_battery")
			if not bool(rb["ok"]):
				why = str(rb["why"])
		if not LoadCenter.read_only(lc) and _mark_backup(lc):
			pfx["load_center"] = lc
			if why == "":
				why = "The furnace, fridge and freezer circuits are on the battery: change it in the panel directory."
		elif not _any_backup(lc) and why == "":
			why = "No circuit is on the battery yet: tick \"On backup\" in the panel directory."
	return {"ok": why == "" or why.begins_with("The furnace, fridge"), "why": why}


## Words in a breaker's label that a battery backs up when nothing is chosen yet.
const BACKUP_WORDS := ["furnace", "fridge", "refrigerator", "freezer", "heat", "boiler", "well"]


## Marks the breakers whose names say furnace / fridge / freezer as `backup` when none is
## marked. -> whether it marked any.
static func _mark_backup(lc: Dictionary) -> bool:
	if _any_backup(lc):
		return false
	var any := false
	for b: Dictionary in lc.get("breakers", []):
		var lbl := str(b.get("label", "")).to_lower()
		for wd: String in BACKUP_WORDS:
			if lbl.contains(wd):
				b["backup"] = true
				any = true
				break
	return any


static func _any_backup(lc: Dictionary) -> bool:
	for b: Dictionary in lc.get("breakers", []):
		if bool(b.get("backup", false)):
			return true
	return false


## Puts a wall fixture beside the first panel, on the same wall face.
static func add_beside_panel(doc: Dictionary, kind: String) -> Dictionary:
	var panels := HouseFixtures.of_kind(doc, "panel")
	if panels.is_empty():
		return {"ok": false, "id": "", "why": "Put a panel in first."}
	var pe: Dictionary = panels[0]
	var si := int(pe["storey"])
	var pfx: Dictionary = pe["fx"]
	var plan := HouseDoc.storey(doc, si)
	var wid := str(pfx.get("wall", ""))
	if wid == "" or not (plan["walls"] as Dictionary).has(wid):
		return {"ok": false, "id": "", "why": "The panel is not on a wall."}
	var w: Dictionary = plan["walls"][wid]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var dir := (b - a).normalized()
	var nrm := Vector2(-dir.y, dir.x) * (1.0 if str(pfx.get("side", "l")) == "l" else -1.0)
	var pw := float((HouseFixtures.KINDS["panel"] as Dictionary)["w"])
	for s: float in [1.0, -1.0, 1.6, -1.6]:
		var at := float(pfx.get("at", 0.0)) + s * (pw * 0.5 + SWITCH_BESIDE_M * 0.5)
		var p := a + dir * at + nrm * 0.1
		var r := HouseFixtures.add(doc, si, kind, p, {"y": float(pfx.get("y", 1.4))})
		if bool(r["ok"]):
			return r
	return {"ok": false, "id": "", "why": "There is no room on the panel's wall."}


# --- place for me ---------------------------------------------------------------------------------

## Meter on the outer wall nearest the panel's outside, the inlet beside it, and the
## generator on a pad at the nearest level spot that passes the rules
## (`HouseBackupCheck`). `ground_fn` gives the ground (may be invalid). `ctx` is
## HouseBackupCheck's. -> {ok, notes, meter, inlet}.
static func place_for_me(doc: Dictionary, ground_fn: Callable, ctx: Dictionary = {}) -> Dictionary:
	var notes: Array = []
	var panels := HouseFixtures.of_kind(doc, "panel")
	var near := Vector2.ZERO
	if not panels.is_empty():
		near = HouseFixtures.plan_point(doc, int(panels[0]["storey"]), panels[0]["fx"])
	else:
		notes.append("There is no panel yet: the meter went on the nearest outside wall.")
	var taken: Array = []
	for k: String in ["meter", "gen_inlet"]:
		for e: Dictionary in HouseFixtures.of_kind(doc, k):
			taken.append(HouseFixtures.plan_point(doc, int(e["storey"]), e["fx"]))
	var mid := ""
	var meters := HouseFixtures.of_kind(doc, "meter")
	if meters.is_empty():
		var s := outside_spot(doc, near, 0, taken)
		if s.is_empty():
			return {"ok": false, "notes": ["The house has no outside wall to put a meter on."], "meter": "", "inlet": ""}
		var r := _add_on(doc, "meter", s)
		if not bool(r["ok"]):
			return {"ok": false, "notes": [str(r["why"])], "meter": "", "inlet": ""}
		mid = str(r["id"])
		taken.append(s["p"])
	else:
		mid = str((meters[0]["fx"] as Dictionary)["id"])
	seat(doc, mid, ground_fn)
	var iid := ""
	var inlets := HouseFixtures.of_kind(doc, "gen_inlet")
	if inlets.is_empty():
		var me := HouseFixtures.find(doc, mid)
		var mp := HouseFixtures.plan_point(doc, int(me["storey"]), me["fx"])
		var s2 := outside_spot(doc, mp + Vector2(INLET_BESIDE_M, 0.0), 0, taken)
		if not s2.is_empty():
			var r2 := _add_on(doc, "gen_inlet", s2)
			if bool(r2["ok"]):
				iid = str(r2["id"])
	else:
		iid = str((inlets[0]["fx"] as Dictionary)["id"])
	if iid == "":
		notes.append("No spot was found for the inlet.")
	else:
		seat(doc, iid, ground_fn)
	var svc := of(doc)
	if str((svc["transfer"] as Dictionary)["kind"]) == "none":
		var tr := set_transfer(doc, "interlock")
		if str(tr["why"]) != "":
			notes.append(str(tr["why"]))
	if iid != "":
		var spot := best_gen_spot(doc, ground_fn, ctx)
		if spot.is_empty():
			notes.append("No level spot in reach of the cord passes the rules: put the generator down yourself.")
		else:
			place_generator(doc, spot["p"], float(spot["yaw"]))
	return {"ok": true, "notes": notes, "meter": mid, "inlet": iid}


static func _add_on(doc: Dictionary, kind: String, s: Dictionary) -> Dictionary:
	var plan := HouseDoc.storey(doc, 0)
	var w: Dictionary = plan["walls"][str(s["wall"])]
	var a := HousePlan.pos(plan, str(w["a"]))
	var b := HousePlan.pos(plan, str(w["b"]))
	var dir := (b - a).normalized()
	var nrm := Vector2(-dir.y, dir.x) * (1.0 if str(s["side"]) == "l" else -1.0)
	var p := a + dir * float(s["at"]) + nrm * (float(w["t"]) * 0.5 + 0.1)
	return HouseFixtures.add(doc, 0, kind, p)


## The best place for the generator: candidates round the inlet within the cord's reach,
## each tried on a copy; the first with no "bad" or "warn" issue, nearest the inlet; else
## the one with the fewest. {p, yaw} or {}.
static func best_gen_spot(doc: Dictionary, ground_fn: Callable, ctx: Dictionary = {}) -> Dictionary:
	var inl := inlet_at(doc)
	if inl.is_empty():
		return {}
	var svc := of(doc)
	var mount := str((svc["generator"] as Dictionary)["mount"])
	var reach := float((svc["generator"] as Dictionary)["cord_m"]) / CORD_SLACK
	var p0: Vector2 = inl["p"]
	var n: Vector2 = inl["n"]
	var r_min := 1.0 if mount == "standby" else HouseBackupCheck.PORTABLE_OPENING_M + 0.15
	var best: Dictionary = {}
	var best_score := INF
	var r := r_min
	while r <= reach + 0.01:
		for k in 24:
			var ang := TAU * float(k) / 24.0
			var dir := Vector2(cos(ang), sin(ang))
			if dir.dot(n) < 0.05:
				continue                   # into or along the house
			var p := p0 + dir * r
			var yaw := rad_to_deg(atan2(n.y, n.x)) - 90.0
			var trial := with_generator(svc, p, yaw)
			var issues := HouseBackupCheck.run(doc, {"ground_fn": ground_fn, "svc": trial,
				"obstacles": ctx.get("obstacles", [])})
			var score := 0.0
			for i: Dictionary in issues:
				var lv := str(i["level"])
				if str(i["rule"]) in ["cord", "openings", "inside", "roof", "garage_door", "pad_level"]:
					score += 1000.0 if lv == "bad" else (100.0 if lv == "warn" else 0.0)
			score += p.distance_to(p0) * 0.5 - dir.dot(n) * 0.2
			if score < best_score:
				best_score = score
				best = {"p": p, "yaw": yaw, "score": score}
		r += 0.5
	return best
